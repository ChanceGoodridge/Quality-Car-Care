/*
# Seed data and staff provisioning trigger

1. Purpose
- Seeds the shop's single settings row and the five bookable services.
- Adds a trigger that provisions a `staff_profiles` row for every new auth
  user. The FIRST staff member to sign up is automatically active (bootstrap
  admin); every later signup is inactive until an admin activates them from
  the dashboard. This prevents random signups from gaining staff access.

2. Data
- `shop_settings` row 1: Mon–Fri 7:30–17:30 (Fri until 16:30), closed
  Sat/Sun, 15-minute slots, 30-day advance window, 10% default commission.
- `services`: Oil Change, Tire Rotation, Tire Repair, TPMS Check, Check
  Engine Light Diagnostics.

3. Security
- `handle_new_auth_user` is SECURITY DEFINER so it can insert into
  `staff_profiles` for the new user.
*/

INSERT INTO public.shop_settings (id) VALUES (1) ON CONFLICT (id) DO NOTHING;

INSERT INTO public.services (name, description, base_price, sort_order) VALUES
  ('Oil Change', 'Full synthetic oil and filter change', 49.99, 1),
  ('Tire Rotation', 'Rotate all four tires for even wear', 19.99, 2),
  ('Tire Repair', 'Patch and plug repair of a flat tire', 29.99, 3),
  ('TPMS Check', 'Tire pressure monitoring system check and reset', 0, 4),
  ('Check Engine Light Diagnostics', 'Full scan and diagnosis of check engine light', 89.99, 5)
ON CONFLICT DO NOTHING;

-- ============ Staff provisioning ============
CREATE OR REPLACE FUNCTION public.handle_new_auth_user()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_count int;
  v_name text;
BEGIN
  SELECT count(*) INTO v_count FROM public.staff_profiles;
  v_name := COALESCE(
    NEW.raw_user_meta_data ->> 'full_name',
    split_part(NEW.email, '@', 1)
  );
  INSERT INTO public.staff_profiles (id, full_name, role, active)
  VALUES (
    NEW.id,
    v_name,
    CASE WHEN v_count = 0 THEN 'admin' ELSE 'advisor' END,
    v_count = 0
  )
  ON CONFLICT (id) DO NOTHING;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
CREATE TRIGGER on_auth_user_created
  AFTER INSERT ON auth.users
  FOR EACH ROW EXECUTE FUNCTION public.handle_new_auth_user();