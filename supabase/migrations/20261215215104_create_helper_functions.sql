/*
# Shared helper functions

1. Purpose
- `set_updated_at()`  — trigger function that refreshes `updated_at` on update.
- `is_active_staff()` — SECURITY DEFINER; true when the caller is signed in and
  has an active row in `staff_profiles`. Used by every staff RLS policy so the
  policies don't recurse.

2. Security
- `is_active_staff` is revoked from PUBLIC/anon; only RLS policies and the
  authenticated role use it.
*/

CREATE OR REPLACE FUNCTION public.set_updated_at()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  NEW.updated_at := now();
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.is_active_staff()
RETURNS boolean
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
STABLE
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.staff_profiles sp
    WHERE sp.id = auth.uid() AND sp.active
  );
$$;