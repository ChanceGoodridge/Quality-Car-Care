/*
# Row Level Security policies and grants

1. Security model
- Customer privacy: NO table policy ever exposes customer records based on
  name/phone/plate. `customers`, `vehicles`, `appointments`, and every log table
  are completely closed to `anon`. Customer self-service happens exclusively
  through SECURITY DEFINER functions (next migration) that verify phone +
  6-digit code server-side.
- Staff access: signed-in users with an active `staff_profiles` row get full
  read/write on operational data, enforced with `public.is_active_staff()`.
- Public data: only the service menu, shop hours, and holidays are readable
  without signing in (the booking page needs these to render).

2. What this migration does
- Enables RLS on all tables (already enabled at creation, kept idempotent).
- Creates separate SELECT / INSERT / UPDATE / DELETE policies per table.
- Grants only the privileges the app actually uses, to the roles that need
  them. `service_role` (edge functions) gets full grants for notification
  processing.
*/

-- ==================== Public data ====================
DROP POLICY IF EXISTS "services_public_read" ON public.services;
CREATE POLICY "services_public_read" ON public.services
  FOR SELECT TO anon, authenticated USING (true);

DROP POLICY IF EXISTS "shop_settings_public_read" ON public.shop_settings;
CREATE POLICY "shop_settings_public_read" ON public.shop_settings
  FOR SELECT TO anon, authenticated USING (true);

DROP POLICY IF EXISTS "shop_holidays_public_read" ON public.shop_holidays;
CREATE POLICY "shop_holidays_public_read" ON public.shop_holidays
  FOR SELECT TO anon, authenticated USING (true);

-- ==================== Staff-gated data ====================
DROP POLICY IF EXISTS "staff_read_customers" ON public.customers;
CREATE POLICY "staff_read_customers" ON public.customers
  FOR SELECT TO authenticated USING (public.is_active_staff());
DROP POLICY IF EXISTS "staff_insert_customers" ON public.customers;
CREATE POLICY "staff_insert_customers" ON public.customers
  FOR INSERT TO authenticated WITH CHECK (public.is_active_staff());
DROP POLICY IF EXISTS "staff_update_customers" ON public.customers;
CREATE POLICY "staff_update_customers" ON public.customers
  FOR UPDATE TO authenticated USING (public.is_active_staff())
  WITH CHECK (public.is_active_staff());

DROP POLICY IF EXISTS "staff_read_vehicles" ON public.vehicles;
CREATE POLICY "staff_read_vehicles" ON public.vehicles
  FOR SELECT TO authenticated USING (public.is_active_staff());
DROP POLICY IF EXISTS "staff_insert_vehicles" ON public.vehicles;
CREATE POLICY "staff_insert_vehicles" ON public.vehicles
  FOR INSERT TO authenticated WITH CHECK (public.is_active_staff());
DROP POLICY IF EXISTS "staff_update_vehicles" ON public.vehicles;
CREATE POLICY "staff_update_vehicles" ON public.vehicles
  FOR UPDATE TO authenticated USING (public.is_active_staff())
  WITH CHECK (public.is_active_staff());

DROP POLICY IF EXISTS "staff_read_appointments" ON public.appointments;
CREATE POLICY "staff_read_appointments" ON public.appointments
  FOR SELECT TO authenticated USING (public.is_active_staff());
DROP POLICY IF EXISTS "staff_insert_appointments" ON public.appointments;
CREATE POLICY "staff_insert_appointments" ON public.appointments
  FOR INSERT TO authenticated WITH CHECK (public.is_active_staff());
DROP POLICY IF EXISTS "staff_update_appointments" ON public.appointments;
CREATE POLICY "staff_update_appointments" ON public.appointments
  FOR UPDATE TO authenticated USING (public.is_active_staff())
  WITH CHECK (public.is_active_staff());

DROP POLICY IF EXISTS "staff_read_appt_services" ON public.appointment_services;
CREATE POLICY "staff_read_appt_services" ON public.appointment_services
  FOR SELECT TO authenticated USING (public.is_active_staff());
DROP POLICY IF EXISTS "staff_insert_appt_services" ON public.appointment_services;
CREATE POLICY "staff_insert_appt_services" ON public.appointment_services
  FOR INSERT TO authenticated WITH CHECK (public.is_active_staff());
DROP POLICY IF EXISTS "staff_delete_appt_services" ON public.appointment_services;
CREATE POLICY "staff_delete_appt_services" ON public.appointment_services
  FOR DELETE TO authenticated USING (public.is_active_staff());

DROP POLICY IF EXISTS "staff_read_history" ON public.appointment_history;
CREATE POLICY "staff_read_history" ON public.appointment_history
  FOR SELECT TO authenticated USING (public.is_active_staff());
DROP POLICY IF EXISTS "staff_insert_history" ON public.appointment_history;
CREATE POLICY "staff_insert_history" ON public.appointment_history
  FOR INSERT TO authenticated WITH CHECK (public.is_active_staff());

DROP POLICY IF EXISTS "staff_read_cancellations" ON public.cancellation_logs;
CREATE POLICY "staff_read_cancellations" ON public.cancellation_logs
  FOR SELECT TO authenticated USING (public.is_active_staff());

DROP POLICY IF EXISTS "staff_read_no_shows" ON public.no_show_records;
CREATE POLICY "staff_read_no_shows" ON public.no_show_records
  FOR SELECT TO authenticated USING (public.is_active_staff());
DROP POLICY IF EXISTS "staff_update_no_shows" ON public.no_show_records;
CREATE POLICY "staff_update_no_shows" ON public.no_show_records
  FOR UPDATE TO authenticated USING (public.is_active_staff())
  WITH CHECK (public.is_active_staff());

DROP POLICY IF EXISTS "staff_read_invoices" ON public.invoices;
CREATE POLICY "staff_read_invoices" ON public.invoices
  FOR SELECT TO authenticated USING (public.is_active_staff());
DROP POLICY IF EXISTS "staff_insert_invoices" ON public.invoices;
CREATE POLICY "staff_insert_invoices" ON public.invoices
  FOR INSERT TO authenticated WITH CHECK (public.is_active_staff());
DROP POLICY IF EXISTS "staff_update_invoices" ON public.invoices;
CREATE POLICY "staff_update_invoices" ON public.invoices
  FOR UPDATE TO authenticated USING (public.is_active_staff())
  WITH CHECK (public.is_active_staff());

DROP POLICY IF EXISTS "staff_read_commissions" ON public.commissions;
CREATE POLICY "staff_read_commissions" ON public.commissions
  FOR SELECT TO authenticated USING (public.is_active_staff());
DROP POLICY IF EXISTS "staff_insert_commissions" ON public.commissions;
CREATE POLICY "staff_insert_commissions" ON public.commissions
  FOR INSERT TO authenticated WITH CHECK (public.is_active_staff());
DROP POLICY IF EXISTS "staff_update_commissions" ON public.commissions
;
CREATE POLICY "staff_update_commissions" ON public.commissions
  FOR UPDATE TO authenticated USING (public.is_active_staff())
  WITH CHECK (public.is_active_staff());

DROP POLICY IF EXISTS "staff_read_staff_profiles" ON public.staff_profiles;
CREATE POLICY "staff_read_staff_profiles" ON public.staff_profiles
  FOR SELECT TO authenticated USING (public.is_active_staff());
DROP POLICY IF EXISTS "staff_update_staff_profiles" ON public.staff_profiles;
CREATE POLICY "staff_update_staff_profiles" ON public.staff_profiles
  FOR UPDATE TO authenticated USING (public.is_active_staff())
  WITH CHECK (public.is_active_staff());

DROP POLICY IF EXISTS "staff_read_blocked" ON public.blocked_times;
CREATE POLICY "staff_read_blocked" ON public.blocked_times
  FOR SELECT TO authenticated USING (public.is_active_staff());
DROP POLICY IF EXISTS "staff_insert_blocked" ON public.blocked_times;
CREATE POLICY "staff_insert_blocked" ON public.blocked_times
  FOR INSERT TO authenticated WITH CHECK (public.is_active_staff());
DROP POLICY IF EXISTS "staff_delete_blocked" ON public.blocked_times
;
CREATE POLICY "staff_delete_blocked" ON public.blocked_times
  FOR DELETE TO authenticated USING (public.is_active_staff());

DROP POLICY IF EXISTS "staff_read_notifications" ON public.notifications;
CREATE POLICY "staff_read_notifications" ON public.notifications
  FOR SELECT TO authenticated USING (public.is_active_staff());
DROP POLICY IF EXISTS "staff_insert_notifications" ON public.notifications;
CREATE POLICY "staff_insert_notifications" ON public.notifications
  FOR INSERT TO authenticated WITH CHECK (public.is_active_staff());

-- ==================== Grants ====================
GRANT SELECT ON public.services, public.shop_settings, public.shop_holidays TO anon, authenticated;

GRANT SELECT, INSERT, UPDATE ON public.customers, public.vehicles, public.appointments,
  public.no_show_records, public.invoices, public.commissions, public.blocked_times,
  public.notifications, public.appointment_history TO authenticated;
GRANT DELETE ON public.appointment_services, public.blocked_times TO authenticated;
GRANT SELECT ON public.cancellation_logs, public.staff_profiles TO authenticated;

GRANT ALL ON ALL TABLES IN SCHEMA public TO service_role;