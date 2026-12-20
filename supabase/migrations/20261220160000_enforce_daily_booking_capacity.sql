
-- Enforce the daily booking limit safely, including simultaneous bookings.
-- Drop-offs count toward the daily limit but do not occupy waiter time slots.

CREATE OR REPLACE FUNCTION public.booking_day_is_valid(
  p_date date,
  p_lock boolean DEFAULT false
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_settings public.shop_settings;
  v_dow int;
  v_count int;
BEGIN
  SELECT * INTO v_settings
  FROM public.shop_settings
  WHERE id = 1;

  IF NOT FOUND THEN
    RETURN false;
  END IF;

  IF p_lock THEN
    PERFORM pg_advisory_xact_lock(
      hashtextextended('qcc-booking:' || p_date::text, 0)
    );
  END IF;

  IF p_date < public.shop_now()::date
     OR p_date > public.shop_now()::date + v_settings.advance_booking_days THEN
    RETURN false;
  END IF;

  v_dow := EXTRACT(dow FROM p_date)::int;

  IF NOT COALESCE(
    (v_settings.open_hours -> v_dow::text ->> 'open')::boolean,
    false
  ) THEN
    RETURN false;
  END IF;

  IF EXISTS (
    SELECT 1
    FROM public.shop_holidays
    WHERE holiday_date = p_date
  ) THEN
    RETURN false;
  END IF;

  SELECT count(*)
  INTO v_count
  FROM public.appointments
  WHERE (scheduled_for AT TIME ZONE v_settings.timezone)::date = p_date
    AND status <> 'canceled';

  RETURN v_count < 16;
END;
$$;


-- Daily availability information for the customer booking page.

CREATE OR REPLACE FUNCTION public.get_booking_day_status(p_date date)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_settings public.shop_settings;
  v_count int;
  v_valid boolean;
BEGIN
  SELECT * INTO v_settings
  FROM public.shop_settings
  WHERE id = 1;

  IF NOT FOUND THEN
    RETURN jsonb_build_object(
      'can_book', false,
      'count', 0,
      'capacity', 16
    );
  END IF;

  v_valid := public.booking_day_is_valid(p_date, false);

  SELECT count(*)
  INTO v_count
  FROM public.appointments
  WHERE (scheduled_for AT TIME ZONE v_settings.timezone)::date = p_date
    AND status <> 'canceled';

  RETURN jsonb_build_object(
    'can_book', v_valid,
    'count', v_count,
    'capacity', 16
  );
END;
$$;


-- Waiter availability: 30-minute slots, between 8 AM and 4 PM.
-- No slots are returned on closed, holiday, or full days.

CREATE OR REPLACE FUNCTION public.get_available_slots(p_date date)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_settings public.shop_settings;
  v_slot timestamp;
  v_result jsonb := '[]'::jsonb;
BEGIN
  SELECT * INTO v_settings
  FROM public.shop_settings
  WHERE id = 1;

  IF NOT FOUND THEN
    RETURN '[]'::jsonb;
  END IF;

  IF NOT public.booking_day_is_valid(p_date, false) THEN
    RETURN '[]'::jsonb;
  END IF;

  v_slot := p_date + time '08:00';

  WHILE v_slot <= p_date + time '16:00' LOOP
    IF public.slot_is_available(v_slot) THEN
      v_result := v_result || jsonb_build_array(v_slot::text);
    END IF;

    v_slot := v_slot + interval '30 minutes';
  END LOOP;

  RETURN v_result;
END;
$$;


-- Customer booking: enforce daily capacity before inserting.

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
  v_date date;
BEGIN
  SELECT * INTO v_session
  FROM public.customer_verifications
  WHERE token = p_token
    AND used_at IS NOT NULL
    AND expires_at > now() - interval '24 hours'
  ORDER BY created_at DESC
  LIMIT 1;

  IF NOT FOUND THEN
    RETURN json_build_object('error', 'Your session expired. Please verify again.');
  END IF;

  SELECT * INTO v_customer
  FROM public.customers
  WHERE phone_lookup = v_session.phone_lookup;

  IF NOT FOUND THEN
    RETURN json_build_object('error', 'Customer record not found. Please verify again.');
  END IF;

  SELECT * INTO v_vehicle
  FROM public.vehicles
  WHERE id = p_vehicle_id
    AND customer_id = v_customer.id;

  IF NOT FOUND THEN
    RETURN json_build_object('error', 'That vehicle is not on your profile.');
  END IF;

  IF p_service_ids IS NULL OR array_length(p_service_ids, 1) IS NULL THEN
    RETURN json_build_object('error', 'Please select at least one service.');
  END IF;

  v_date := p_slot::date;

  IF p_drop_off THEN
    -- Drop-offs use noon internally as a date-only placeholder.
    IF p_slot::time <> time '12:00' THEN
      RETURN json_build_object('error', 'Please select a drop-off date.');
    END IF;
  ELSE
    IF p_slot::time < time '08:00'
       OR p_slot::time > time '16:00'
       OR EXTRACT(minute FROM p_slot)::int % 30 <> 0 THEN
      RETURN json_build_object('error', 'Waiter appointments must start between 8:00 AM and 4:00 PM.');
    END IF;

    IF NOT public.slot_is_available(p_slot) THEN
      RETURN json_build_object('error', 'That time is no longer available. Please pick another slot.');
    END IF;
  END IF;

  -- Lock this date so simultaneous bookings cannot exceed 16.
  IF NOT public.booking_day_is_valid(v_date, true) THEN
    RETURN json_build_object('error', 'That date is unavailable or has reached its limit of 16 oil changes.');
  END IF;

  -- Recheck waiter slot after acquiring the daily lock.
  IF NOT p_drop_off AND NOT public.slot_is_available(p_slot) THEN
    RETURN json_build_object('error', 'That time is no longer available. Please pick another slot.');
  END IF;

  v_instant := public.to_instant(p_slot);

  INSERT INTO public.appointments (
    customer_id, vehicle_id, scheduled_for, drop_off,
    source, notes, created_by
  )
  VALUES (
    v_customer.id, v_vehicle.id, v_instant, p_drop_off,
    'online', p_notes, 'customer'
  )
  RETURNING * INTO v_appt;

  UPDATE public.appointments
  SET access_code_hash = encode(
    sha256((v_customer.phone_lookup || v_appt.confirmation_code)::bytea),
    'hex'
  )
  WHERE id = v_appt.id
  RETURNING * INTO v_appt;

  INSERT INTO public.appointment_services (
    appointment_id, service_id, price_at_booking
  )
  SELECT v_appt.id, s.id, s.base_price
  FROM public.services s
  WHERE s.id = ANY(p_service_ids);

  SELECT json_agg(s.name)
  INTO v_services
  FROM public.services s
  WHERE s.id = ANY(p_service_ids);

  INSERT INTO public.appointment_history (
    appointment_id, action, details, actor
  )
  VALUES (
    v_appt.id,
    'booked',
    json_build_object(
      'slot', p_slot::text,
      'source', 'online',
      'services', v_services
    ),
    'customer'
  );

  INSERT INTO public.notifications (
    appointment_id, notification_type, channel, recipient_phone, body
  )
  VALUES (
    v_appt.id,
    'booking_confirmation',
    'sms',
    v_customer.phone,
    'Quality Car Care: booking confirmed for '
    || CASE
         WHEN p_drop_off
         THEN to_char(v_instant AT TIME ZONE (
           SELECT timezone FROM public.shop_settings WHERE id = 1
         ), 'Dy Mon DD, YYYY')
         ELSE to_char(v_instant AT TIME ZONE (
           SELECT timezone FROM public.shop_settings WHERE id = 1
         ), 'Dy Mon DD, YYYY at HH:MI AM')
       END
    || '. Confirmation ' || v_appt.confirmation_code
  );

  RETURN json_build_object('appointment', to_jsonb(v_appt));
END;
$$;


-- Staff booking: apply the same daily limit to bookings made by staff.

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
  v_date date;
BEGIN
  SELECT * INTO v_staff
  FROM public.staff_profiles
  WHERE id = auth.uid()
    AND active;

  IF NOT FOUND THEN
    RETURN json_build_object('error', 'Staff access required.');
  END IF;

  IF p_service_ids IS NULL OR array_length(p_service_ids, 1) IS NULL THEN
    RETURN json_build_object('error', 'Please select at least one service.');
  END IF;

  v_date := p_slot::date;

  IF p_drop_off THEN
    IF p_slot::time <> time '12:00' THEN
      RETURN json_build_object('error', 'Please select a drop-off date.');
    END IF;
  ELSE
    IF p_slot::time < time '08:00'
       OR p_slot::time > time '16:00'
       OR EXTRACT(minute FROM p_slot)::int % 30 <> 0 THEN
      RETURN json_build_object('error', 'Waiter appointments must start between 8:00 AM and 4:00 PM.');
    END IF;

    IF NOT public.slot_is_available(p_slot) THEN
      RETURN json_build_object('error', 'That slot is not available.');
    END IF;
  END IF;

  IF NOT public.booking_day_is_valid(v_date, true) THEN
    RETURN json_build_object('error', 'That date is unavailable or has reached its limit of 16 oil changes.');
  END IF;

  IF NOT p_drop_off AND NOT public.slot_is_available(p_slot) THEN
    RETURN json_build_object('error', 'That slot is not available.');
  END IF;

  SELECT * INTO v_customer
  FROM public.customers
  WHERE phone_lookup = public.normalize_phone(p_phone);

  IF FOUND THEN
    UPDATE public.customers
    SET full_name = trim(p_customer_name)
    WHERE id = v_customer.id
    RETURNING * INTO v_customer;
  ELSE
    INSERT INTO public.customers (full_name, phone, phone_lookup)
    VALUES (
      trim(p_customer_name),
      p_phone,
      public.normalize_phone(p_phone)
    )
    RETURNING * INTO v_customer;
  END IF;

  SELECT * INTO v_vehicle
  FROM public.vehicles
  WHERE customer_id = v_customer.id
    AND plate_lookup = public.normalize_plate(p_plate);

  IF NOT FOUND THEN
    INSERT INTO public.vehicles (
      customer_id, year, make, model, plate, plate_lookup
    )
    VALUES (
      v_customer.id,
      p_year,
      trim(p_make),
      trim(p_model),
      trim(p_plate),
      public.normalize_plate(p_plate)
    )
    RETURNING * INTO v_vehicle;
  END IF;

  v_instant := public.to_instant(p_slot);

  INSERT INTO public.appointments (
    customer_id, vehicle_id, scheduled_for, drop_off,
    source, notes, created_by
  )
  VALUES (
    v_customer.id, v_vehicle.id, v_instant, p_drop_off,
    'staff', p_notes, v_staff.full_name
  )
  RETURNING * INTO v_appt;

  UPDATE public.appointments
  SET access_code_hash = encode(
    sha256((v_customer.phone_lookup || v_appt.confirmation_code)::bytea),
    'hex'
  )
  WHERE id = v_appt.id
  RETURNING * INTO v_appt;

  INSERT INTO public.appointment_services (
    appointment_id, service_id, price_at_booking
  )
  SELECT v_appt.id, s.id, s.base_price
  FROM public.services s
  WHERE s.id = ANY(p_service_ids);

  INSERT INTO public.appointment_history (
    appointment_id, action, details, actor
  )
  VALUES (
    v_appt.id,
    'booked',
    json_build_object('slot', p_slot::text, 'source', 'staff'),
    v_staff.full_name
  );

  RETURN json_build_object('appointment', to_jsonb(v_appt));
END;
$$;


-- Permissions

REVOKE ALL ON FUNCTION public.booking_day_is_valid(date, boolean) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.get_booking_day_status(date) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.get_available_slots(date) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION public.booking_day_is_valid(date, boolean) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.get_booking_day_status(date) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.get_available_slots(date) TO anon, authenticated;

REVOKE EXECUTE ON FUNCTION public.customer_book(text, uuid, uuid[], timestamp, boolean, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.customer_book(text, uuid, uuid[], timestamp, boolean, text) TO anon, authenticated;

REVOKE EXECUTE ON FUNCTION public.staff_book(text, text, int, text, text, text, uuid[], timestamp, boolean, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.staff_book(text, text, int, text, text, text, uuid[], timestamp, boolean, text) TO authenticated;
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

  IF NOT COALESCE((v_settings.open_hours -> v_dow::text ->> 'open')::boolean, false) THEN
    RETURN false;
  END IF;

  IF v_local < (v_settings.open_hours -> v_dow::text ->> 'start')::time
    OR v_local > (v_settings.open_hours -> v_dow::text ->> 'end')::time THEN
    RETURN false;
  END IF;

  IF (EXTRACT(hour FROM v_local) * 60 + EXTRACT(minute FROM v_local))::int
       % v_settings.slot_interval_minutes <> 0 THEN
    RETURN false;
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.shop_holidays WHERE holiday_date = p_slot::date
  ) THEN
    RETURN false;
  END IF;

  SELECT count(*) INTO v_blocked
  FROM public.blocked_times
  WHERE starts_at < v_instant AND ends_at > v_instant;

  IF v_blocked > 0 THEN RETURN false; END IF;

  SELECT count(*) INTO v_taken
  FROM public.appointments
  WHERE scheduled_for = v_instant
    AND drop_off = false
    AND status <> 'canceled'
    AND (p_exclude_appointment IS NULL OR id <> p_exclude_appointment);

  RETURN v_taken = 0;
END;
$$;