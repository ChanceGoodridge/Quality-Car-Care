-- Quality Car Care booking schedule settings
-- Shop timezone: Central
-- Waiter appointments: 30-minute intervals
-- Daily capacity: 16 total appointments

UPDATE public.shop_settings
SET
  timezone = 'America/Chicago',
  slot_interval_minutes = 30,
  advance_booking_days = 30
WHERE id = 1;


-- Return the booking capacity for a shop-local date.
-- Both waiter and drop-off appointments count toward the same limit.

CREATE OR REPLACE FUNCTION public.get_booking_day_status(p_date date)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_settings public.shop_settings;
  v_count integer;
  v_open jsonb;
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

  -- Only allow dates within the 30-day booking window.
  IF p_date < public.shop_now()::date
     OR p_date > (public.shop_now()::date + v_settings.advance_booking_days) THEN
    RETURN jsonb_build_object(
      'can_book', false,
      'count', 0,
      'capacity', 16
    );
  END IF;

  -- Check whether the shop is open on this weekday.
  v_open := v_settings.open_hours -> EXTRACT(dow FROM p_date)::text;

  IF NOT COALESCE((v_open ->> 'open')::boolean, false) THEN
    RETURN jsonb_build_object(
      'can_book', false,
      'count', 0,
      'capacity', 16
    );
  END IF;

  -- Check holidays.
  IF EXISTS (
    SELECT 1
    FROM public.shop_holidays
    WHERE holiday_date = p_date
  ) THEN
    RETURN jsonb_build_object(
      'can_book', false,
      'count', 0,
      'capacity', 16
    );
  END IF;

  -- Count all non-canceled appointments on this shop-local date.
  SELECT count(*)
  INTO v_count
  FROM public.appointments
  WHERE (scheduled_for AT TIME ZONE v_settings.timezone)::date = p_date
    AND status <> 'canceled';

  RETURN jsonb_build_object(
    'can_book', v_count < 16,
    'count', v_count,
    'capacity', 16
  );
END;
$$;

REVOKE EXECUTE ON FUNCTION public.get_booking_day_status(date) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_booking_day_status(date) TO anon, authenticated;