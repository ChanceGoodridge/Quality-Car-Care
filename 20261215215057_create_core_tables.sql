/*
# Quality Car Care Online Scheduling — core tables

1. Purpose
Creates every table needed to run the shop's scheduling system: customers, their
vehicles, services offered, appointments, appointment history, cancellation and
no-show logs, invoice attribution, commission records, staff accounts, shop
settings (hours/holidays/blocked times/commission), and a notification log.

2. New Tables
- `customers`         — customer records. `phone_lookup` stores a normalized
                        full number (digits only) for matching. `sms_consent`
                        records reminder consent, `sms_opt_out` lets them stop
                        texts.
- `vehicles`          — vehicles per customer (year/make/model/plate), plus
                        `plate_lookup` (uppercased plate, spaces removed).
- `services`          — bookable services with display order and active flag.
- `appointments`      — one row per booked vehicle visit. `scheduled_for` is the
                        15-minute arrival slot timestamp. `status`: scheduled,
                        checked_in, in_service, completed, canceled, no_show.
                        `source`: online or staff. `access_code_hash` holds a
                        SHA-256 hash of the secret code the customer uses to
                        manage the appointment.
- `appointment_services` — join table: services per appointment with price
                        quoted at booking time.
- `appointment_history` — append-only audit trail (booked, rescheduled,
                        status_changed, canceled, no_show_marked, etc.).
- `cancellation_logs` — who/what/when for every cancellation.
- `no_show_records`   — one row per no-show with follow-up status.
- `invoices`          — final invoice amount entered manually by staff.
- `commissions`       — commission pct snapshot, amount, paid flag, paid date.
- `staff_profiles`    — staff: one row per auth user, role admin/advisor,
                        active flag.
- `shop_settings`     — single row: open hours per weekday (JSON), slot
                        interval, advance booking window, default commission %.
- `shop_holidays`     — full-day closures.
- `blocked_times`     — partial-day blocks with a reason.
- `notifications`     — notification log/outbox (SMS preview until a provider
                        is configured).

3. Notes
- Security (RLS, policies, grants) is applied in the following migrations.
- This migration is idempotent: every statement uses IF NOT EXISTS.
*/

CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- ============ Customers ============
CREATE TABLE IF NOT EXISTS public.customers (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  full_name text NOT NULL,
  phone text NOT NULL,
  phone_lookup text NOT NULL,
  email text,
  sms_consent boolean NOT NULL DEFAULT false,
  sms_opt_out boolean NOT NULL DEFAULT false,
  notes text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX IF NOT EXISTS customers_phone_lookup_key
  ON public.customers (phone_lookup);

-- ============ Vehicles ============
CREATE TABLE IF NOT EXISTS public.vehicles (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  customer_id uuid NOT NULL REFERENCES public.customers(id) ON DELETE CASCADE,
  year int NOT NULL,
  make text NOT NULL,
  model text NOT NULL,
  plate text NOT NULL,
  plate_lookup text NOT NULL,
  color text,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS vehicles_customer_idx ON public.vehicles (customer_id);
CREATE INDEX IF NOT EXISTS vehicles_plate_lookup_idx ON public.vehicles (plate_lookup);

-- ============ Services ============
CREATE TABLE IF NOT EXISTS public.services (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name text NOT NULL,
  description text,
  base_price numeric(10,2),
  active boolean NOT NULL DEFAULT true,
  sort_order int NOT NULL DEFAULT 0
);

-- ============ Appointments ============
CREATE TABLE IF NOT EXISTS public.appointments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  customer_id uuid NOT NULL REFERENCES public.customers(id),
  vehicle_id uuid NOT NULL REFERENCES public.vehicles(id),
  scheduled_for timestamptz NOT NULL,
  status text NOT NULL DEFAULT 'scheduled'
    CHECK (status IN ('scheduled','checked_in','in_service','completed','canceled','no_show')),
  drop_off boolean NOT NULL DEFAULT false,
  source text NOT NULL DEFAULT 'online' CHECK (source IN ('online','staff')),
  notes text,
  confirmation_code text NOT NULL DEFAULT upper(substr(md5(random()::text), 1, 8)),
  access_code_hash text,
  canceled_at timestamptz,
  canceled_by text,
  rescheduled_count int NOT NULL DEFAULT 0,
  original_slot timestamptz,
  completed_at timestamptz,
  created_by text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS appointments_slot_idx ON public.appointments (scheduled_for);
CREATE INDEX IF NOT EXISTS appointments_status_idx ON public.appointments (status);
CREATE INDEX IF NOT EXISTS appointments_customer_idx ON public.appointments (customer_id);
CREATE UNIQUE INDEX IF NOT EXISTS appointments_confirmation_code_key
  ON public.appointments (confirmation_code);

-- ============ Appointment services ============
CREATE TABLE IF NOT EXISTS public.appointment_services (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  appointment_id uuid NOT NULL REFERENCES public.appointments(id) ON DELETE CASCADE,
  service_id uuid NOT NULL REFERENCES public.services(id),
  price_at_booking numeric(10,2)
);

-- ============ Appointment history ============
CREATE TABLE IF NOT EXISTS public.appointment_history (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  appointment_id uuid NOT NULL REFERENCES public.appointments(id) ON DELETE CASCADE,
  action text NOT NULL,
  details jsonb,
  actor text NOT NULL DEFAULT 'system',
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS appointment_history_appt_idx
  ON public.appointment_history (appointment_id, created_at);

-- ============ Cancellation logs ============
CREATE TABLE IF NOT EXISTS public.cancellation_logs (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  appointment_id uuid NOT NULL REFERENCES public.appointments(id) ON DELETE CASCADE,
  customer_id uuid NOT NULL REFERENCES public.customers(id),
  vehicle_id uuid REFERENCES public.vehicles(id),
  original_slot timestamptz NOT NULL,
  canceled_at timestamptz NOT NULL DEFAULT now(),
  canceled_by text NOT NULL,
  channel text NOT NULL DEFAULT 'online' CHECK (channel IN ('online','staff')),
  reason_note text
);
CREATE INDEX IF NOT EXISTS cancellation_logs_customer_idx ON public.cancellation_logs (customer_id);

-- ============ No-show records ============
CREATE TABLE IF NOT EXISTS public.no_show_records (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  appointment_id uuid NOT NULL REFERENCES public.appointments(id) ON DELETE CASCADE,
  customer_id uuid NOT NULL REFERENCES public.customers(id),
  vehicle_id uuid REFERENCES public.vehicles(id),
  original_slot timestamptz NOT NULL,
  marked_at timestamptz NOT NULL DEFAULT now(),
  marked_by text NOT NULL DEFAULT 'staff',
  follow_up_status text NOT NULL DEFAULT 'none'
    CHECK (follow_up_status IN ('none','pending','contacted','resolved')),
  follow_up_note text
);
CREATE INDEX IF NOT EXISTS no_show_records_customer_idx ON public.no_show_records (customer_id);

-- ============ Invoices ============
CREATE TABLE IF NOT EXISTS public.invoices (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  appointment_id uuid NOT NULL UNIQUE REFERENCES public.appointments(id) ON DELETE CASCADE,
  amount numeric(10,2) NOT NULL,
  entered_by text NOT NULL,
  entered_at timestamptz NOT NULL DEFAULT now()
);

-- ============ Commissions ============
CREATE TABLE IF NOT EXISTS public.commissions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  appointment_id uuid NOT NULL UNIQUE REFERENCES public.appointments(id) ON DELETE CASCADE,
  commission_pct numeric(5,2) NOT NULL,
  amount numeric(10,2) NOT NULL,
  paid boolean NOT NULL DEFAULT false,
  paid_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now()
);

-- ============ Staff profiles ============
CREATE TABLE IF NOT EXISTS public.staff_profiles (
  id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  full_name text NOT NULL,
  role text NOT NULL DEFAULT 'advisor' CHECK (role IN ('admin','advisor')),
  active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now()
);

-- ============ Shop settings / closures ============
CREATE TABLE IF NOT EXISTS public.shop_settings (
  id int PRIMARY KEY DEFAULT 1 CHECK (id = 1),
  open_hours jsonb NOT NULL DEFAULT '{
    "0": {"open": false},
    "1": {"open": true, "start": "07:30", "end": "17:30"},
    "2": {"open": true, "start": "07:30", "end": "17:30"},
    "3": {"open": true, "start": "07:30", "end": "17:30"},
    "4": {"open": true, "start": "07:30", "end": "17:30"},
    "5": {"open": true, "start": "07:30", "end": "16:30"},
    "6": {"open": false}
  }'::jsonb,
  slot_interval_minutes int NOT NULL DEFAULT 15,
  advance_booking_days int NOT NULL DEFAULT 30,
  default_commission_pct numeric(5,2) NOT NULL DEFAULT 10,
  timezone text NOT NULL DEFAULT 'America/New_York'
);

-- ============ Holidays & blocked times ============
CREATE TABLE IF NOT EXISTS public.shop_holidays (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  holiday_date date NOT NULL UNIQUE,
  label text NOT NULL
);

CREATE TABLE IF NOT EXISTS public.blocked_times (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  starts_at timestamptz NOT NULL,
  ends_at timestamptz NOT NULL,
  reason text NOT NULL DEFAULT 'Blocked',
  created_by text,
  created_at timestamptz NOT NULL DEFAULT now(),
  CHECK (ends_at > starts_at)
);

-- ============ Notifications ============
CREATE TABLE IF NOT EXISTS public.notifications (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  appointment_id uuid REFERENCES public.appointments(id) ON DELETE CASCADE,
  notification_type text NOT NULL
    CHECK (notification_type IN ('booking_confirmation','reminder_48h','reminder_2h','cancellation_confirmation','reschedule_staff_alert','test')),
  channel text NOT NULL DEFAULT 'sms' CHECK (channel IN ('sms','internal')),
  recipient_phone text,
  body text NOT NULL,
  status text NOT NULL DEFAULT 'preview' CHECK (status IN ('preview','queued','sent','failed','opted_out')),
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS notifications_created_idx ON public.notifications (created_at DESC);