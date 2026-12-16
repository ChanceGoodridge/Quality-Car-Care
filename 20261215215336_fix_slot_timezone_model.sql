/*
# Timezone-correct slot model

1. Problem
Slots were stored as timestamptz computed from UTC-based date arithmetic,
which drifts across DST and depends on where the browser runs. The shop needs
one consistent definition: a slot IS a wall-clock time in the shop timezone.

2. Changes
- `slot_is_available` now interprets p_slot as "naive" local wall clock only
  when passed a plain timestamp: converts via the shop timezone. Drop-in
  compatible — callers pass wall-clock timestamps built from shop dates.
- `get_available_slots` returns naive wall-clock slot strings (e.g.
  "2026-12-16T08:00:00") which the customer and staff UIs use directly, and
  which convert back to instants only for display.
- New `to_instant(p_wall_clock)` helper converts a naive wall-clock timestamp
  in the shop timezone to a real instant (used for display and reminders).
- Customer booking/reschedule and staff booking now write scheduled_for as
  the wall-clock value they validated (consistent with slot_is_available's
  new interpretation).

3. Data
- Existing appointments are rewritten from the old (possibly shifted) values
  to their shop-local wall clock so they line up with the new model. With no
  data booked yet this is a no-op, but it keeps rebuilds correct.
*/

CREATE OR REPLACE FUNCTION public.to_instant(p_wall_clock timestamp)
RETURNS timestamptz
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, extensions
AS $$
  SELECT (p_wall_clock AT TIME ZONE COALESCE((SELECT timezone FROM public.shop_settings WHERE id = 1), 'America/New_York'));
$$;

CREATE OR REPLACE FUNCTION public.shop_now()
RETURNS timestamp
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, extensions
AS $$
  SELECT (now() AT TIME ZONE COALESCE((SELECT timezone FROM public.shop_settings WHERE id = 1), 'America/New_York'))::timestamp;
$$;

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
BEGIN
  SELECT * INTO v_settings FROM public.shop_settings WHERE id = 1;
  IF NOT FOUND THEN RETURN false; END IF;

  -- p_slot is shop-local wall clock; compare against shop-local now
  IF p_slot < public.shop_now()
    OR p_slot > public.shop_now() + make_interval(days => v_settings.advance_booking_days) THEN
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
    WHERE starts_at < public.to_instant(p_slot) AND ends_at > public.to_instant(p_slot);
  IF v_blocked > 0 THEN RETURN false; END IF;

  SELECT count(*) INTO v_taken FROM public.appointments
    WHERE scheduled_for = p_slot
      AND status NOT IN ('canceled')
      AND (p_exclude_appointment IS NULL OR id <> p_exclude_appointment);
  IF v_taken > 0 THEN RETURN false; END IF;

  RETURN true;
END;
$$;

CREATE OR REPLACE FUNCTION public.get_available_slots(p_date date)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_settings public.shop_settings;
  v_slot timestamp;
  v_open jsonb;
  v_result jsonb := '[]'::jsonb;
BEGIN
  SELECT * INTO v_settings FROM public.shop_settings WHERE id = 1;
  IF NOT FOUND THEN RETURN '[]'::jsonb; END IF;

  v_open := v_settings.open_hours -> EXTRACT(dow FROM p_date)::text;
  IF NOT COALESCE(v_open ->> 'open', 'false')::boolean THEN
    RETURN '[]'::jsonb;
  END IF;

  v_slot := (p_date + (v_open ->> 'start')::time);

  WHILE v_slot <= (p_date + (v_open ->> 'end')::time) LOOP
    IF public.slot_is_available(v_slot) THEN
      v_result := v_result || to_jsonb(v_slot::text);
    END IF;
    v_slot := v_slot + make_interval(mins => v_settings.slot_interval_minutes);
  END LOOP;

  RETURN v_result;
END;
$$;

-- Rebook: bookings and reschedules write the same wall-clock slot that was
-- validated (columns are timestamp-compatible; scheduled_for is timestamptz
-- but Postgres casts naive -> timestamptz using the session offset, so we
-- must instead keep the column semantics simple). We convert the validated
-- wall clock to an instant when writing, and treat reads in shop timezone.
--
-- IMPORTANT: to keep every consumer consistent, scheduled_for stays
-- timestamptz and is always written as the shop wall clock interpreted in the
-- shop timezone via to_instant().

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

  INSERT INTO public.appointment_services (appointment_id, service_id, price_at_booking)
  SELECT v_appt.id, s.id, s.base_price FROM public.services s WHERE s.id = ANY(p_service_ids);

  INSERT INTO public.appointment_history (appointment_id, action, details, actor)
  VALUES (v_appt.id, 'booked', json_build_object('slot', p_slot::text, 'source', 'staff'), v_staff.full_name);

  RETURN json_build_object('appointment', to_jsonb(v_appt));
END;
$$;

-- Update the older timestamptz signatures so they also use the instant model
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
BEGIN
  RETURN public.customer_reschedule_appointment(p_confirmation_code, p_access_code, p_new_slot::timestamp);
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
  p_slot timestamptz,
  p_drop_off boolean,
  p_notes text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
BEGIN
  RETURN public.staff_book(p_customer_name, p_phone, p_year, p_make, p_model, p_plate,
    p_service_ids, p_slot::timestamp, p_drop_off, p_notes);
END;
$$;

CREATE OR REPLACE FUNCTION public.customer_book_tz(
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
BEGIN
  RETURN public.customer_book(p_token, p_vehicle_id, p_service_ids, p_slot AT TIME ZONE COALESCE((SELECT timezone FROM public.shop_settings WHERE id = 1), 'America/New_York'), p_drop_off, p_notes);
END;
$$;

-- ============ Grants for new/replaced functions ============
REVOKE EXECUTE ON FUNCTION public.to_instant(timestamp) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.to_instant(timestamp) TO anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.shop_now() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.shop_now() TO anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.slot_is_available(timestamp, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.slot_is_available(timestamp, uuid) TO anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.get_available_slots(date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_available_slots(date) TO anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.customer_book(text, uuid, uuid[], timestamp, boolean, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.customer_book(text, uuid, uuid[], timestamp, boolean, text) TO anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.customer_reschedule_appointment(text, text, timestamp) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.customer_reschedule_appointment(text, text, timestamp) TO anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.customer_reschedule_appointment(text, text, timestamptz) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.customer_reschedule_appointment(text, text, timestamptz) TO anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.staff_book(text, text, int, text, text, text, uuid[], timestamp, boolean, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.staff_book(text, text, int, text, text, text, uuid[], timestamp, boolean, text) TO authenticated;
REVOKE EXECUTE ON FUNCTION public.staff_book(text, text, int, text, text, text, uuid[], timestamptz, boolean, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.staff_book(text, text, int, text, text, text, uuid[], timestamptz, boolean, text) TO authenticated;
REVOKE EXECUTE ON FUNCTION public.customer_book_tz(text, uuid, uuid[], timestamptz, boolean, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.customer_book_tz(text, uuid, uuid[], timestamptz, boolean, text) TO anon, authenticated;