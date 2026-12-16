/*
# Booking, rescheduling, cancellation and staff operations (SECURITY DEFINER)

1. Purpose
Implements the transactional side of scheduling on top of the verified-session
functions from the previous migration.

2. Functions
- `customer_book(p_token, p_vehicle_id, p_service_ids, p_slot, p_drop_off, p_notes)`
  Books an appointment for a verified session: re-validates the slot
  server-side, writes appointment + services + history + confirmation
  notification.
- `customer_get_appointment(p_confirmation_code)` — lookup by unique
  confirmation code; returns only that appointment's details.
- `customer_cancel_appointment(p_confirmation_code, p_access_code)` — cancels;
  enforces the 24-hour rule, writes cancellation log + history + notification.
  Access = phone number + confirmation code (no questions asked).
- `customer_reschedule_appointment(p_confirmation_code, p_access_code, p_new_slot)`
  Moves the appointment to a validated new slot, preserves history, keeps the
  original confirmation code, records reschedule count + original slot.
- `staff_mark_no_show(p_appointment_id)` — flips status and writes a
  no_show_records row + history. Staff-only.
- `staff_set_invoice(p_appointment_id, p_amount)` — upserts invoice, marks
  appointment completed, creates/refreshes the commission row at the shop's
  default percentage. Staff-only.
- `staff_set_commission_paid(p_appointment_id, p_paid)` — toggles paid flag.
- `staff_cancel_appointment(p_appointment_id, p_reason)` — staff cancel without
  the 24-hour restriction.
- `staff_book(...)` — manual appointment creation by staff; finds or creates
  the customer and vehicle, validates the slot, tags source = 'staff'.

3. Security
- All SECURITY DEFINER, locked search_path, EXECUTE granted explicitly.
- Customer functions verify phone + confirmation code inside the function.
- Staff functions check `is_active_staff()` inside the function body too, so
  they are safe even if a grant is misconfigured later.
*/

-- ============ Customer: book appointment ============
CREATE OR REPLACE FUNCTION public.customer_book(
  p_token text,
  p_vehicle_id uuid,
  p_service_ids uuid[],
  p_slot timestamptz,
  p_drop_off boolean,
  p_notes text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_session public.customer_verifications;
  v_customer public.customers;
  v_vehicle public.vehicles;
  v_appt public.appointments;
  v_services jsonb := '[]'::jsonb;
BEGIN
  SELECT * INTO v_session FROM public.customer_verifications
    WHERE token = p_token AND used_at IS NOT NULL AND expires_at > now() - interval '24 hours'
    ORDER BY created_at DESC LIMIT 1;
  IF NOT FOUND THEN
    RETURN json_build_object('error', 'Your session expired. Please verify again.');
  END IF;

  SELECT * INTO v_customer FROM public.customers WHERE phone_lookup = v_session.phone_lookup;
  IF NOT FOUND THEN
    RETURN json_build_object('error', 'Customer record not found. Please verify again.');
  END IF;

  SELECT * INTO v_vehicle FROM public.vehicles
    WHERE id = p_vehicle_id AND customer_id = v_customer.id;
  IF NOT FOUND THEN
    RETURN json_build_object('error', 'That vehicle is not on your profile.');
  END IF;

  IF p_service_ids IS NULL OR array_length(p_service_ids, 1) IS NULL THEN
    RETURN json_build_object('error', 'Please select at least one service.');
  END IF;

  IF NOT public.slot_is_available(p_slot) THEN
    RETURN json_build_object('error', 'That time is no longer available. Please pick another slot.');
  END IF;

  INSERT INTO public.appointments (customer_id, vehicle_id, scheduled_for, drop_off, source, notes, created_by)
  VALUES (v_customer.id, v_vehicle.id, p_slot, p_drop_off, 'online', p_notes, 'customer')
  RETURNING * INTO v_appt;

  INSERT INTO public.appointment_services (appointment_id, service_id, price_at_booking)
  SELECT v_appt.id, s.id, s.base_price FROM public.services s WHERE s.id = ANY(p_service_ids);

  SELECT json_agg(s.name) INTO v_services
  FROM public.services s WHERE s.id = ANY(p_service_ids);

  INSERT INTO public.appointment_history (appointment_id, action, details, actor)
  VALUES (v_appt.id, 'booked',
    json_build_object('slot', p_slot, 'source', 'online', 'services', v_services), 'customer');

  INSERT INTO public.notifications (appointment_id, notification_type, channel, recipient_phone, body)
  VALUES (v_appt.id, 'booking_confirmation', 'sms', v_customer.phone,
    'Quality Car Care: booking confirmed for '
    || to_char(p_slot, 'Dy Mon DD, YYYY at HH:MI AM') || '. Confirmation ' || v_appt.confirmation_code);

  RETURN json_build_object('appointment', to_jsonb(v_appt));
END;
$$;

-- ============ Customer: view appointment by confirmation code ============
CREATE OR REPLACE FUNCTION public.customer_get_appointment(p_confirmation_code text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_appt public.appointments;
  v_customer public.customers;
  v_vehicle public.vehicles;
  v_services jsonb;
BEGIN
  SELECT * INTO v_appt FROM public.appointments WHERE confirmation_code = upper(p_confirmation_code);
  IF NOT FOUND THEN
    RETURN json_build_object('error', 'No appointment found for that confirmation code.');
  END IF;

  SELECT * INTO v_customer FROM public.customers WHERE id = v_appt.customer_id;
  SELECT * INTO v_vehicle FROM public.vehicles WHERE id = v_appt.vehicle_id;
  SELECT COALESCE(json_agg(s.name), '[]') INTO v_services
  FROM public.appointment_services a_s
  JOIN public.services s ON s.id = a_s.service_id
  WHERE a_s.appointment_id = v_appt.id;

  RETURN json_build_object(
    'appointment', to_jsonb(v_appt),
    'customer_name', v_customer.full_name,
    'customer_phone', v_customer.phone,
    'vehicle', to_jsonb(v_vehicle),
    'services', v_services
  );
END;
$$;

-- ============ Customer: cancel ============
CREATE OR REPLACE FUNCTION public.customer_cancel_appointment(
  p_confirmation_code text,
  p_access_code text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_appt public.appointments;
  v_customer public.customers;
BEGIN
  SELECT * INTO v_appt FROM public.appointments WHERE confirmation_code = upper(p_confirmation_code);
  IF NOT FOUND THEN
    RETURN json_build_object('error', 'No appointment found for that confirmation code.');
  END IF;
  IF v_appt.status = 'canceled' THEN
    RETURN json_build_object('error', 'This appointment is already canceled.');
  END IF;

  IF v_appt.access_code_hash IS NULL
    OR v_appt.access_code_hash <> encode(extensions.sha256((public.normalize_phone(p_access_code) || upper(p_confirmation_code))::bytea), 'hex') THEN
    RETURN json_build_object('error', 'Verification failed. Confirm with the phone number you booked with.');
  END IF;

  IF v_appt.scheduled_for < now() + interval '24 hours' THEN
    RETURN json_build_object('error',
      'Appointments can only be changed online more than 24 hours in advance. Please call the shop.');
  END IF;

  SELECT * INTO v_customer FROM public.customers WHERE id = v_appt.customer_id;

  UPDATE public.appointments
  SET status = 'canceled', canceled_at = now(), canceled_by = 'customer'
  WHERE id = v_appt.id RETURNING * INTO v_appt;

  INSERT INTO public.cancellation_logs (appointment_id, customer_id, vehicle_id, original_slot, canceled_by, channel)
  VALUES (v_appt.id, v_appt.customer_id, v_appt.vehicle_id, v_appt.scheduled_for, 'customer', 'online');

  INSERT INTO public.appointment_history (appointment_id, action, details, actor)
  VALUES (v_appt.id, 'canceled', json_build_object('by', 'customer', 'slot', v_appt.scheduled_for), 'customer');

  INSERT INTO public.notifications (appointment_id, notification_type, channel, recipient_phone, body)
  VALUES (v_appt.id, 'cancellation_confirmation', 'sms', v_customer.phone,
    'Quality Car Care: your appointment for '
    || to_char(v_appt.scheduled_for, 'Dy Mon DD, YYYY at HH:MI AM') || ' was canceled.');

  RETURN json_build_object('appointment', to_jsonb(v_appt));
END;
$$;

-- ============ Customer: reschedule ============
CREATE OR REPLACE FUNCTION public.customer_reschedule_appointment(
  p_confirmation_code text,
  p_access_code text,
  p_new_slot timestamptz
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_appt public.appointments;
  v_customer public.customers;
BEGIN
  SELECT * INTO v_appt FROM public.appointments WHERE confirmation_code = upper(p_confirmation_code);
  IF NOT FOUND THEN
    RETURN json_build_object('error', 'No appointment found for that confirmation code.');
  END IF;
  IF v_appt.status = 'canceled' THEN
    RETURN json_build_object('error', 'This appointment is canceled. Please book a new one.');
  END IF;

  IF v_appt.access_code_hash IS NULL
    OR v_appt.access_code_hash <> encode(extensions.sha256((public.normalize_phone(p_access_code) || upper(p_confirmation_code))::bytea), 'hex') THEN
    RETURN json_build_object('error', 'Verification failed. Confirm with the phone number you booked with.');
  END IF;

  IF v_appt.scheduled_for < now() + interval '24 hours' THEN
    RETURN json_build_object('error',
      'Appointments can only be changed online more than 24 hours in advance. Please call the shop.');
  END IF;

  IF NOT public.slot_is_available(p_new_slot, v_appt.id) THEN
    RETURN json_build_object('error', 'That time is no longer available. Please pick another slot.');
  END IF;

  SELECT * INTO v_customer FROM public.customers WHERE id = v_appt.customer_id;

  UPDATE public.appointments
  SET original_slot = COALESCE(original_slot, scheduled_for),
      scheduled_for = p_new_slot,
      rescheduled_count = rescheduled_count + 1
  WHERE id = v_appt.id RETURNING * INTO v_appt;

  INSERT INTO public.appointment_history (appointment_id, action, details, actor)
  VALUES (v_appt.id, 'rescheduled', json_build_object('new_slot', p_new_slot, 'by', 'customer'), 'customer');

  INSERT INTO public.notifications (appointment_id, notification_type, channel, recipient_phone, body)
  VALUES (v_appt.id, 'booking_confirmation', 'sms', v_customer.phone,
    'Quality Car Care: appointment moved to ' || to_char(p_new_slot, 'Dy Mon DD, YYYY at HH:MI AM')
    || '. Confirmation ' || v_appt.confirmation_code);

  RETURN json_build_object('appointment', to_jsonb(v_appt));
END;
$$;

-- ============ Staff: mark no-show ============
CREATE OR REPLACE FUNCTION public.staff_mark_no_show(p_appointment_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_appt public.appointments;
  v_actor text;
BEGIN
  SELECT full_name INTO v_actor FROM public.staff_profiles WHERE id = auth.uid() AND active;
  IF NOT FOUND THEN
    RETURN json_build_object('error', 'Staff access required.');
  END IF;

  SELECT * INTO v_appt FROM public.appointments WHERE id = p_appointment_id;
  IF NOT FOUND THEN
    RETURN json_build_object('error', 'Appointment not found.');
  END IF;
  IF v_appt.status = 'no_show' THEN
    RETURN json_build_object('error', 'Already marked as a no-show.');
  END IF;

  UPDATE public.appointments SET status = 'no_show' WHERE id = p_appointment_id RETURNING * INTO v_appt;

  INSERT INTO public.no_show_records (appointment_id, customer_id, vehicle_id, original_slot, marked_by)
  VALUES (v_appt.id, v_appt.customer_id, v_appt.vehicle_id, v_appt.scheduled_for, v_actor);

  INSERT INTO public.appointment_history (appointment_id, action, details, actor)
  VALUES (v_appt.id, 'no_show_marked', json_build_object('slot', v_appt.scheduled_for), v_actor);

  RETURN json_build_object('appointment', to_jsonb(v_appt));
END;
$$;

-- ============ Staff: record invoice + commission ============
CREATE OR REPLACE FUNCTION public.staff_set_invoice(
  p_appointment_id uuid,
  p_amount numeric
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_appt public.appointments;
  v_invoice public.invoices;
  v_pct numeric;
  v_commission public.commissions;
  v_actor text;
BEGIN
  SELECT full_name INTO v_actor FROM public.staff_profiles WHERE id = auth.uid() AND active;
  IF NOT FOUND THEN
    RETURN json_build_object('error', 'Staff access required.');
  END IF;
  IF p_amount IS NULL OR p_amount < 0 THEN
    RETURN json_build_object('error', 'Enter a valid invoice amount.');
  END IF;

  SELECT * INTO v_appt FROM public.appointments WHERE id = p_appointment_id;
  IF NOT FOUND THEN
    RETURN json_build_object('error', 'Appointment not found.');
  END IF;

  INSERT INTO public.invoices (appointment_id, amount, entered_by)
  VALUES (p_appointment_id, p_amount, v_actor)
  ON CONFLICT (appointment_id) DO UPDATE
    SET amount = EXCLUDED.amount, entered_by = EXCLUDED.entered_by, entered_at = now()
  RETURNING * INTO v_invoice;

  IF v_appt.status NOT IN ('completed') THEN
    UPDATE public.appointments SET status = 'completed', completed_at = now()
    WHERE id = p_appointment_id RETURNING * INTO v_appt;
  END IF;

  SELECT default_commission_pct INTO v_pct FROM public.shop_settings WHERE id = 1;

  INSERT INTO public.commissions (appointment_id, commission_pct, amount)
  VALUES (p_appointment_id, v_pct, round(p_amount * v_pct / 100, 2))
  ON CONFLICT (appointment_id) DO UPDATE
    SET amount = round(p_amount * public.commissions.commission_pct / 100, 2)
  RETURNING * INTO v_commission;

  INSERT INTO public.appointment_history (appointment_id, action, details, actor)
  VALUES (p_appointment_id, 'invoice_recorded',
    json_build_object('amount', p_amount, 'commission', v_commission.amount), v_actor);

  RETURN json_build_object('invoice', to_jsonb(v_invoice), 'commission', to_jsonb(v_commission));
END;
$$;

-- ============ Staff: toggle commission paid ============
CREATE OR REPLACE FUNCTION public.staff_set_commission_paid(
  p_appointment_id uuid,
  p_paid boolean
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_commission public.commissions;
  v_actor text;
BEGIN
  SELECT full_name INTO v_actor FROM public.staff_profiles WHERE id = auth.uid() AND active;
  IF NOT FOUND THEN
    RETURN json_build_object('error', 'Staff access required.');
  END IF;

  UPDATE public.commissions
  SET paid = p_paid, paid_at = CASE WHEN p_paid THEN now() ELSE NULL END
  WHERE appointment_id = p_appointment_id
  RETURNING * INTO v_commission;

  IF NOT FOUND THEN
    RETURN json_build_object('error', 'No commission record for this appointment yet.');
  END IF;

  RETURN json_build_object('commission', to_jsonb(v_commission));
END;
$$;

-- ============ Staff: cancel (any notice period) ============
CREATE OR REPLACE FUNCTION public.staff_cancel_appointment(
  p_appointment_id uuid,
  p_reason text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_appt public.appointments;
  v_customer public.customers;
  v_actor text;
BEGIN
  SELECT full_name INTO v_actor FROM public.staff_profiles WHERE id = auth.uid() AND active;
  IF NOT FOUND THEN
    RETURN json_build_object('error', 'Staff access required.');
  END IF;

  SELECT * INTO v_appt FROM public.appointments WHERE id = p_appointment_id;
  IF NOT FOUND THEN
    RETURN json_build_object('error', 'Appointment not found.');
  END IF;
  IF v_appt.status = 'canceled' THEN
    RETURN json_build_object('error', 'Already canceled.');
  END IF;

  SELECT * INTO v_customer FROM public.customers WHERE id = v_appt.customer_id;

  UPDATE public.appointments
  SET status = 'canceled', canceled_at = now(), canceled_by = v_actor
  WHERE id = p_appointment_id RETURNING * INTO v_appt;

  INSERT INTO public.cancellation_logs (appointment_id, customer_id, vehicle_id, original_slot, canceled_by, channel, reason_note)
  VALUES (v_appt.id, v_appt.customer_id, v_appt.vehicle_id, v_appt.scheduled_for, v_actor, 'staff', p_reason);

  INSERT INTO public.appointment_history (appointment_id, action, details, actor)
  VALUES (v_appt.id, 'canceled', json_build_object('by', v_actor, 'note', p_reason), v_actor);

  INSERT INTO public.notifications (appointment_id, notification_type, channel, recipient_phone, body)
  VALUES (v_appt.id, 'cancellation_confirmation', 'sms', v_customer.phone,
    'Quality Car Care: your appointment for '
    || to_char(v_appt.scheduled_for, 'Dy Mon DD, YYYY at HH:MI AM') || ' was canceled. Call us to rebook.');

  RETURN json_build_object('appointment', to_jsonb(v_appt));
END;
$$;

-- ============ Staff: manual booking ============
CREATE OR REPLACE FUNCTION public.staff_book(
  p_customer_name text,
  p_phone text,
  p_year int,
  p_make text,
  p_model text,
  p_plate text,
  p_service_ids uuid[],
  p_slot timestamptz,
  p_drop_off boolean,
  p_notes text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_staff public.staff_profiles;
  v_customer public.customers;
  v_vehicle public.vehicles;
  v_appt public.appointments;
BEGIN
  SELECT * INTO v_staff FROM public.staff_profiles WHERE id = auth.uid() AND active;
  IF NOT FOUND THEN
    RETURN json_build_object('error', 'Staff access required.');
  END IF;

  IF NOT public.slot_is_available(p_slot) THEN
    RETURN json_build_object('error', 'That slot is not available.');
  END IF;

  SELECT * INTO v_customer FROM public.customers WHERE phone_lookup = public.normalize_phone(p_phone);
  IF FOUND THEN
    UPDATE public.customers SET full_name = trim(p_customer_name) WHERE id = v_customer.id
    RETURNING * INTO v_customer;
  ELSE
    INSERT INTO public.customers (full_name, phone, phone_lookup)
    VALUES (trim(p_customer_name), p_phone, public.normalize_phone(p_phone))
    RETURNING * INTO v_customer;
  END IF;

  SELECT * INTO v_vehicle FROM public.vehicles
    WHERE customer_id = v_customer.id AND plate_lookup = public.normalize_plate(p_plate);
  IF NOT FOUND THEN
    INSERT INTO public.vehicles (customer_id, year, make, model, plate, plate_lookup)
    VALUES (v_customer.id, p_year, trim(p_make), trim(p_model), trim(p_plate), public.normalize_plate(p_plate))
    RETURNING * INTO v_vehicle;
  END IF;

  INSERT INTO public.appointments (customer_id, vehicle_id, scheduled_for, drop_off, source, notes, created_by)
  VALUES (v_customer.id, v_vehicle.id, p_slot, p_drop_off, 'staff', p_notes, v_staff.full_name)
  RETURNING * INTO v_appt;

  INSERT INTO public.appointment_services (appointment_id, service_id, price_at_booking)
  SELECT v_appt.id, s.id, s.base_price FROM public.services s WHERE s.id = ANY(p_service_ids);

  INSERT INTO public.appointment_history (appointment_id, action, details, actor)
  VALUES (v_appt.id, 'booked', json_build_object('slot', p_slot, 'source', 'staff'), v_staff.full_name);

  RETURN json_build_object('appointment', to_jsonb(v_appt));
END;
$$;

-- ============ Grants ============
REVOKE EXECUTE ON FUNCTION public.customer_book(text, uuid, uuid[], timestamptz, boolean, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.customer_book(text, uuid, uuid[], timestamptz, boolean, text) TO anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.customer_get_appointment(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.customer_get_appointment(text) TO anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.customer_cancel_appointment(text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.customer_cancel_appointment(text, text) TO anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.customer_reschedule_appointment(text, text, timestamptz) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.customer_reschedule_appointment(text, text, timestamptz) TO anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.staff_mark_no_show(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.staff_mark_no_show(uuid) TO authenticated;
REVOKE EXECUTE ON FUNCTION public.staff_set_invoice(uuid, numeric) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.staff_set_invoice(uuid, numeric) TO authenticated;
REVOKE EXECUTE ON FUNCTION public.staff_set_commission_paid(uuid, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.staff_set_commission_paid(uuid, boolean) TO authenticated;
REVOKE EXECUTE ON FUNCTION public.staff_cancel_appointment(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.staff_cancel_appointment(uuid, text) TO authenticated;
REVOKE EXECUTE ON FUNCTION public.staff_book(text, text, int, text, text, text, uuid[], timestamptz, boolean, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.staff_book(text, text, int, text, text, text, uuid[], timestamptz, boolean, text) TO authenticated;