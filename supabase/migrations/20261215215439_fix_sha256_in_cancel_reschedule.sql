/*
# Fix sha256 qualification in cancel/reschedule functions

The cancel and reschedule functions referenced extensions.sha256, which does
not exist in this database (sha256 lives in pg_catalog). Replaced with the
correct unqualified call. No data changes.
*/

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
    OR v_appt.access_code_hash <> encode(sha256((public.normalize_phone(p_access_code) || upper(p_confirmation_code))::bytea), 'hex') THEN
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

CREATE OR REPLACE FUNCTION public.customer_reschedule_appointment(
  p_confirmation_code text,
  p_access_code text,
  p_new_slot timestamp
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_appt public.appointments;
  v_customer public.customers;
  v_instant timestamptz;
BEGIN
  SELECT * INTO v_appt FROM public.appointments WHERE confirmation_code = upper(p_confirmation_code);
  IF NOT FOUND THEN
    RETURN json_build_object('error', 'No appointment found for that confirmation code.');
  END IF;
  IF v_appt.status = 'canceled' THEN
    RETURN json_build_object('error', 'This appointment is canceled. Please book a new one.');
  END IF;

  IF v_appt.access_code_hash IS NULL
    OR v_appt.access_code_hash <> encode(sha256((public.normalize_phone(p_access_code) || upper(p_confirmation_code))::bytea), 'hex') THEN
    RETURN json_build_object('error', 'Verification failed. Confirm with the phone number you booked with.');
  END IF;

  IF v_appt.scheduled_for < now() + interval '24 hours' THEN
    RETURN json_build_object('error',
      'Appointments can only be changed online more than 24 hours in advance. Please call the shop.');
  END IF;

  IF NOT public.slot_is_available(p_new_slot, v_appt.id) THEN
    RETURN json_build_object('error', 'That time is no longer available. Please pick another slot.');
  END IF;

  v_instant := public.to_instant(p_new_slot);
  SELECT * INTO v_customer FROM public.customers WHERE id = v_appt.customer_id;

  UPDATE public.appointments
  SET original_slot = COALESCE(original_slot, scheduled_for),
      scheduled_for = v_instant,
      rescheduled_count = rescheduled_count + 1
  WHERE id = v_appt.id RETURNING * INTO v_appt;

  INSERT INTO public.appointment_history (appointment_id, action, details, actor)
  VALUES (v_appt.id, 'rescheduled', json_build_object('new_slot', p_new_slot::text, 'by', 'customer'), 'customer');

  INSERT INTO public.notifications (appointment_id, notification_type, channel, recipient_phone, body)
  VALUES (v_appt.id, 'booking_confirmation', 'sms', v_customer.phone,
    'Quality Car Care: appointment moved to ' || to_char(v_instant, 'Dy Mon DD, YYYY at HH:MI AM')
    || '. Confirmation ' || v_appt.confirmation_code);

  RETURN json_build_object('appointment', to_jsonb(v_appt));
END;
$$;

-- ============ Grants (refreshed) ============
REVOKE EXECUTE ON FUNCTION public.customer_cancel_appointment(text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.customer_cancel_appointment(text, text) TO anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.customer_reschedule_appointment(text, text, timestamp) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.customer_reschedule_appointment(text, text, timestamp) TO anon, authenticated;