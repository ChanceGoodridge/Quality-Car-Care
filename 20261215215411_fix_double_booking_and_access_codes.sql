/*
# Fix: double-booking check and customer access codes

1. Fixes
- `slot_is_available` compared a naive wall-clock slot against
  `scheduled_for` (a real instant) with session-timezone casting, which never
  matched. It now compares against `to_instant(p_slot)` so double-booking
  prevention works across timezones and DST.
- `customer_book` and `staff_book` never set `access_code_hash`, which the
  cancel/reschedule functions require. Both now set it right after insert as
  sha256(normalized phone + uppercase confirmation code). Existing rows get a
  one-time backfill.
- Note: sha256() lives in pg_catalog in this database (the extensions.schema
  copy is absent), so calls are unqualified with pg_catalog first in the
  search path.
*/

CREATE OR REPLACE FUNCTION public.slot_is_available(
  p_slot timestamp,
  p_exclude_appointment uuid DEFAULT NULL
)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_settings public.shop_settings;
  v_local time;
  v_dow int;
  v_blocked int;
  v_taken int;
  v_holiday int;
  v_instant timestamptz;
BEGIN
  SELECT * INTO v_settings FROM public.shop_settings WHERE id = 1;
  IF NOT FOUND THEN RETURN false; END IF;

  v_instant := public.to_instant(p_slot);

  IF v_instant < now()
    OR v_instant > now() + make_interval(days => v_settings.advance_booking_days) THEN
    RETURN false;
  END IF;

  v_dow := EXTRACT(dow FROM p_slot)::int;
  v_local := p_slot::time;

  IF NOT (COALESCE(v_settings.open_hours -> v_dow::text ->> 'open', 'false')::boolean) THEN
    RETURN false;
  END IF;

  IF v_local < (COALESCE(v_settings.open_hours -> v_dow::text ->> 'start', '00:00'))::time
    OR v_local > (COALESCE(v_settings.open_hours -> v_dow::text ->> 'end', '00:00'))::time THEN
    RETURN false;
  END IF;

  IF (EXTRACT(hour FROM v_local) * 60 + EXTRACT(minute FROM v_local))::int
       % v_settings.slot_interval_minutes <> 0 THEN
    RETURN false;
  END IF;

  SELECT count(*) INTO v_holiday FROM public.shop_holidays
    WHERE holiday_date = p_slot::date;
  IF v_holiday > 0 THEN RETURN false; END IF;

  SELECT count(*) INTO v_blocked FROM public.blocked_times
    WHERE starts_at < v_instant AND ends_at > v_instant;
  IF v_blocked > 0 THEN RETURN false; END IF;

  SELECT count(*) INTO v_taken FROM public.appointments
    WHERE scheduled_for = v_instant
      AND status NOT IN ('canceled')
      AND (p_exclude_appointment IS NULL OR id <> p_exclude_appointment);
  IF v_taken > 0 THEN RETURN false; END IF;

  RETURN true;
END;
$$;

CREATE OR REPLACE FUNCTION public.customer_book(
  p_token text,
  p_vehicle_id uuid,
  p_service_ids uuid[],
  p_slot timestamp,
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
  v_instant timestamptz;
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

  v_instant := public.to_instant(p_slot);

  INSERT INTO public.appointments (customer_id, vehicle_id, scheduled_for, drop_off, source, notes, created_by)
  VALUES (v_customer.id, v_vehicle.id, v_instant, p_drop_off, 'online', p_notes, 'customer')
  RETURNING * INTO v_appt;

  UPDATE public.appointments
  SET access_code_hash = encode(sha256((v_customer.phone_lookup || v_appt.confirmation_code)::bytea), 'hex')
  WHERE id = v_appt.id RETURNING * INTO v_appt;

  INSERT INTO public.appointment_services (appointment_id, service_id, price_at_booking)
  SELECT v_appt.id, s.id, s.base_price FROM public.services s WHERE s.id = ANY(p_service_ids);

  SELECT json_agg(s.name) INTO v_services FROM public.services s WHERE s.id = ANY(p_service_ids);

  INSERT INTO public.appointment_history (appointment_id, action, details, actor)
  VALUES (v_appt.id, 'booked',
    json_build_object('slot', p_slot::text, 'source', 'online', 'services', v_services), 'customer');

  INSERT INTO public.notifications (appointment_id, notification_type, channel, recipient_phone, body)
  VALUES (v_appt.id, 'booking_confirmation', 'sms', v_customer.phone,
    'Quality Car Care: booking confirmed for '
    || to_char(v_instant, 'Dy Mon DD, YYYY at HH:MI AM') || '. Confirmation ' || v_appt.confirmation_code);

  RETURN json_build_object('appointment', to_jsonb(v_appt));
END;
$$;

CREATE OR REPLACE FUNCTION public.staff_book(
  p_customer_name text,
  p_phone text,
  p_year int,
  p_make text,
  p_model text,
  p_plate text,
  p_service_ids uuid[],
  p_slot timestamp,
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
  v_instant timestamptz;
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

  v_instant := public.to_instant(p_slot);

  INSERT INTO public.appointments (customer_id, vehicle_id, scheduled_for, drop_off, source, notes, created_by)
  VALUES (v_customer.id, v_vehicle.id, v_instant, p_drop_off, 'staff', p_notes, v_staff.full_name)
  RETURNING * INTO v_appt;

  UPDATE public.appointments
  SET access_code_hash = encode(sha256((v_customer.phone_lookup || v_appt.confirmation_code)::bytea), 'hex')
  WHERE id = v_appt.id RETURNING * INTO v_appt;

  INSERT INTO public.appointment_services (appointment_id, service_id, price_at_booking)
  SELECT v_appt.id, s.id, s.base_price FROM public.services s WHERE s.id = ANY(p_service_ids);

  INSERT INTO public.appointment_history (appointment_id, action, details, actor)
  VALUES (v_appt.id, 'booked', json_build_object('slot', p_slot::text, 'source', 'staff'), v_staff.full_name);

  RETURN json_build_object('appointment', to_jsonb(v_appt));
END;
$$;

-- Backfill any rows booked before this fix
UPDATE public.appointments a
SET access_code_hash = encode(sha256(((SELECT phone_lookup FROM public.customers WHERE id = a.customer_id) || a.confirmation_code)::bytea), 'hex')
WHERE access_code_hash IS NULL;

-- ============ Grants ============
REVOKE EXECUTE ON FUNCTION public.slot_is_available(timestamp, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.slot_is_available(timestamp, uuid) TO anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.customer_book(text, uuid, uuid[], timestamp, boolean, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.customer_book(text, uuid, uuid[], timestamp, boolean, text) TO anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.staff_book(text, text, int, text, text, text, uuid[], timestamp, boolean, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.staff_book(text, text, int, text, text, text, uuid[], timestamp, boolean, text) TO authenticated;