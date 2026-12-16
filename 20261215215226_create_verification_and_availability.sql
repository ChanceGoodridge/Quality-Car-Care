/*
# Customer verification and availability engine (SECURITY DEFINER)

1. Purpose
Server-side logic for customer verification, vehicle management, and slot
availability. All functions validate input and enforce business rules
server-side; the browser is trusted for nothing.

2. Functions in this migration
- `normalize_phone` / `normalize_plate` — immutable text helpers.
- `slot_is_available(p_slot, p_exclude)` — single source of truth for slot
  validity: opening hours, holidays, blocked times, 15-minute alignment,
  advance window, and one-vehicle-per-slot (prevents double booking).
- `get_available_slots(p_date)` — public list of open slots for a date.
- `request_customer_verification(p_phone)` — issues a 6-digit code + session
  token (rate limited, 15-min expiry). Returns the code to the UI until SMS
  delivery is configured.
- `verify_customer_code(p_phone, p_code, p_name)` — single-use code check;
  returns a session token plus the customer's own record and saved vehicles.
  New phone numbers require a name to create the customer record.
- `customer_add_vehicle(...)` — adds a vehicle for a verified session only.

3. Security
- All SECURITY DEFINER with locked search_path; customer data is only readable
  after server-side code verification.
- `customer_verifications` has no grants and no policies — reachable only
  through these functions.
- EXECUTE revoked from PUBLIC and granted explicitly.
*/

CREATE TABLE IF NOT EXISTS public.customer_verifications (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  phone_lookup text NOT NULL,
  code text NOT NULL,
  token text,
  expires_at timestamptz NOT NULL,
  used_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS customer_verifications_phone_idx
  ON public.customer_verifications (phone_lookup, created_at DESC);

ALTER TABLE public.customer_verifications ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.customer_verifications FROM anon, authenticated;

-- ============ Helpers ============
CREATE OR REPLACE FUNCTION public.normalize_phone(p_phone text)
RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = public, extensions
AS $$
  SELECT regexp_replace(coalesce(p_phone, ''), '[^0-9]', '', 'g');
$$;

CREATE OR REPLACE FUNCTION public.normalize_plate(p_plate text)
RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = public
AS $$
  SELECT upper(regexp_replace(coalesce(p_plate, ''), '[^A-Za-z0-9]', '', 'g'));
$$;

-- ============ Slot availability ============
CREATE OR REPLACE FUNCTION public.slot_is_available(
  p_slot timestamptz,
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

  IF p_slot < now() OR p_slot > now() + make_interval(days => v_settings.advance_booking_days) THEN
    RETURN false;
  END IF;

  v_dow := EXTRACT(dow FROM p_slot)::int;
  v_local := (p_slot AT TIME ZONE v_settings.timezone)::time;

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
    WHERE holiday_date = (p_slot AT TIME ZONE v_settings.timezone)::date;
  IF v_holiday > 0 THEN RETURN false; END IF;

  SELECT count(*) INTO v_blocked FROM public.blocked_times
    WHERE starts_at < p_slot AND ends_at > p_slot;
  IF v_blocked > 0 THEN RETURN false; END IF;

  SELECT count(*) INTO v_taken FROM public.appointments
    WHERE scheduled_for = p_slot
      AND status NOT IN ('canceled')
      AND (p_exclude_appointment IS NULL OR id <> p_exclude_appointment);
  IF v_taken > 0 THEN RETURN false; END IF;

  RETURN true;
END;
$$;

-- ============ Available slots for a day (public) ============
CREATE OR REPLACE FUNCTION public.get_available_slots(p_date date)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_settings public.shop_settings;
  v_day_start timestamptz;
  v_day_end timestamptz;
  v_slot timestamptz;
  v_open jsonb;
  v_result jsonb := '[]'::jsonb;
BEGIN
  SELECT * INTO v_settings FROM public.shop_settings WHERE id = 1;
  IF NOT FOUND THEN RETURN '[]'::jsonb; END IF;

  v_open := v_settings.open_hours -> EXTRACT(dow FROM p_date)::text;
  IF NOT COALESCE(v_open ->> 'open', 'false')::boolean THEN
    RETURN '[]'::jsonb;
  END IF;

  v_day_start := (p_date + (v_open ->> 'start')::time) AT TIME ZONE v_settings.timezone;
  v_day_end   := (p_date + (v_open ->> 'end')::time)   AT TIME ZONE v_settings.timezone;
  v_slot := v_day_start;

  WHILE v_slot <= v_day_end LOOP
    IF public.slot_is_available(v_slot) THEN
      v_result := v_result || to_jsonb(v_slot AT TIME ZONE v_settings.timezone);
    END IF;
    v_slot := v_slot + make_interval(mins => v_settings.slot_interval_minutes);
  END LOOP;

  RETURN v_result;
END;
$$;

-- ============ Step 1: request verification code ============
CREATE OR REPLACE FUNCTION public.request_customer_verification(p_phone text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_norm text := public.normalize_phone(p_phone);
  v_code text;
  v_token text;
BEGIN
  IF length(v_norm) < 10 THEN
    RETURN json_build_object('error', 'Please enter a valid phone number.');
  END IF;

  IF (SELECT count(*) FROM public.customer_verifications
      WHERE phone_lookup = v_norm AND created_at > now() - interval '15 minutes') >= 5 THEN
    RETURN json_build_object('error', 'Too many attempts. Please wait a few minutes and try again.');
  END IF;

  v_code := lpad((floor(random() * 1000000))::int::text, 6, '0');
  v_token := encode(extensions.gen_random_bytes(24), 'hex');

  INSERT INTO public.customer_verifications (phone_lookup, code, token, expires_at)
  VALUES (v_norm, v_code, v_token, now() + interval '15 minutes');

  RETURN json_build_object('sent', true, 'dev_code', v_code, 'token', v_token);
END;
$$;

-- ============ Step 2: verify code, find or create customer ============
CREATE OR REPLACE FUNCTION public.verify_customer_code(
  p_phone text,
  p_code text,
  p_name text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_norm text := public.normalize_phone(p_phone);
  v_ver public.customer_verifications;
  v_customer public.customers;
  v_vehicles jsonb := '[]'::jsonb;
BEGIN
  SELECT * INTO v_ver FROM public.customer_verifications
    WHERE phone_lookup = v_norm AND used_at IS NULL
    ORDER BY created_at DESC LIMIT 1;

  IF NOT FOUND OR v_ver.code <> p_code OR v_ver.expires_at < now() THEN
    RETURN json_build_object('error', 'That code is not valid. Please request a new one.');
  END IF;

  UPDATE public.customer_verifications SET used_at = now() WHERE id = v_ver.id;

  SELECT * INTO v_customer FROM public.customers WHERE phone_lookup = v_norm;
  IF NOT FOUND THEN
    IF p_name IS NULL OR length(trim(p_name)) < 2 THEN
      RETURN json_build_object('needs_name', true);
    END IF;
    INSERT INTO public.customers (full_name, phone, phone_lookup)
    VALUES (trim(p_name), p_phone, v_norm)
    RETURNING * INTO v_customer;
  ELSIF p_name IS NOT NULL AND length(trim(p_name)) >= 2 AND trim(p_name) <> v_customer.full_name THEN
    UPDATE public.customers SET full_name = trim(p_name) WHERE id = v_customer.id
    RETURNING * INTO v_customer;
  END IF;

  SELECT COALESCE(json_agg(to_jsonb(v)), '[]') INTO v_vehicles
  FROM public.vehicles v WHERE v.customer_id = v_customer.id;

  RETURN json_build_object('token', v_ver.token, 'customer', to_jsonb(v_customer), 'vehicles', v_vehicles);
END;
$$;

-- ============ Customer: add vehicle (session-scoped) ============
CREATE OR REPLACE FUNCTION public.customer_add_vehicle(
  p_token text,
  p_year int,
  p_make text,
  p_model text,
  p_plate text,
  p_color text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_session public.customer_verifications;
  v_vehicle public.vehicles;
BEGIN
  SELECT * INTO v_session FROM public.customer_verifications
    WHERE token = p_token AND used_at IS NOT NULL AND expires_at > now() - interval '24 hours'
    ORDER BY created_at DESC LIMIT 1;
  IF NOT FOUND THEN
    RETURN json_build_object('error', 'Your session expired. Please verify again.');
  END IF;

  IF p_year < 1900 OR p_year > (EXTRACT(year FROM now())::int + 2) THEN
    RETURN json_build_object('error', 'Please enter a valid vehicle year.');
  END IF;
  IF NULLIF(trim(p_make), '') IS NULL OR NULLIF(trim(p_model), '') IS NULL
    OR NULLIF(trim(p_plate), '') IS NULL THEN
    RETURN json_build_object('error', 'Make, model and license plate are required.');
  END IF;

  INSERT INTO public.vehicles (customer_id, year, make, model, plate, plate_lookup, color)
  VALUES ((SELECT c.id FROM public.customers c WHERE c.phone_lookup = v_session.phone_lookup),
          p_year, trim(p_make), trim(p_model), trim(p_plate),
          public.normalize_plate(p_plate), p_color)
  RETURNING * INTO v_vehicle;

  RETURN json_build_object('vehicle', to_jsonb(v_vehicle));
END;
$$;

-- ============ Grants ============
REVOKE EXECUTE ON FUNCTION public.request_customer_verification(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.request_customer_verification(text) TO anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.verify_customer_code(text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.verify_customer_code(text, text, text) TO anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.customer_add_vehicle(text, int, text, text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.customer_add_vehicle(text, int, text, text, text, text) TO anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.get_available_slots(date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_available_slots(date) TO anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.slot_is_available(timestamptz, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.slot_is_available(timestamptz, uuid) TO anon, authenticated;