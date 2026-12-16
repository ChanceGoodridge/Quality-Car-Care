export type AppointmentStatus =
  | 'scheduled'
  | 'checked_in'
  | 'in_service'
  | 'completed'
  | 'canceled'
  | 'no_show';

export interface Customer {
  id: string;
  full_name: string;
  phone: string;
  phone_lookup: string;
  email: string | null;
  sms_consent: boolean;
  sms_opt_out: boolean;
  notes: string | null;
  created_at: string;
}

export interface Vehicle {
  id: string;
  customer_id: string;
  year: number;
  make: string;
  model: string;
  plate: string;
  plate_lookup: string;
  color: string | null;
}

export interface Service {
  id: string;
  name: string;
  description: string | null;
  base_price: number | null;
  active: boolean;
  sort_order: number;
}

export interface Appointment {
  id: string;
  customer_id: string;
  vehicle_id: string;
  scheduled_for: string;
  status: AppointmentStatus;
  drop_off: boolean;
  source: 'online' | 'staff';
  notes: string | null;
  confirmation_code: string;
  canceled_at: string | null;
  canceled_by: string | null;
  rescheduled_count: number;
  original_slot: string | null;
  completed_at: string | null;
  created_by: string | null;
  created_at: string;
}

export interface AppointmentHistory {
  id: string;
  appointment_id: string;
  action: string;
  details: Record<string, unknown> | null;
  actor: string;
  created_at: string;
}

export interface CancellationLog {
  id: string;
  appointment_id: string;
  customer_id: string;
  vehicle_id: string | null;
  original_slot: string;
  canceled_at: string;
  canceled_by: string;
  channel: 'online' | 'staff';
  reason_note: string | null;
}

export interface NoShowRecord {
  id: string;
  appointment_id: string;
  customer_id: string;
  vehicle_id: string | null;
  original_slot: string;
  marked_at: string;
  marked_by: string;
  follow_up_status: 'none' | 'pending' | 'contacted' | 'resolved';
  follow_up_note: string | null;
}

export interface Invoice {
  id: string;
  appointment_id: string;
  amount: number;
  entered_by: string;
  entered_at: string;
}

export interface Commission {
  id: string;
  appointment_id: string;
  commission_pct: number;
  amount: number;
  paid: boolean;
  paid_at: string | null;
}

export interface NotificationRow {
  id: string;
  appointment_id: string | null;
  notification_type: string;
  channel: 'sms' | 'internal';
  recipient_phone: string | null;
  body: string;
  status: 'preview' | 'queued' | 'sent' | 'failed' | 'opted_out';
  created_at: string;
}

export interface StaffProfile {
  id: string;
  full_name: string;
  role: 'admin' | 'advisor';
  active: boolean;
}

export interface ShopSettings {
  open_hours: Record<string, { open: boolean; start?: string; end?: string }>;
  slot_interval_minutes: number;
  advance_booking_days: number;
  default_commission_pct: number;
  timezone: string;
}

export interface AppointmentDetail extends Appointment {
  customer?: Customer;
  vehicle?: Vehicle;
  services?: Service[];
}

export const STATUS_LABELS: Record<AppointmentStatus, string> = {
  scheduled: 'Scheduled',
  checked_in: 'Checked In',
  in_service: 'In Service',
  completed: 'Completed',
  canceled: 'Canceled',
  no_show: 'No Show',
};

export const STATUS_STYLES: Record<AppointmentStatus, string> = {
  scheduled: 'bg-blue-50 text-blue-700 ring-1 ring-inset ring-blue-600/20',
  checked_in: 'bg-amber-50 text-amber-700 ring-1 ring-inset ring-amber-600/20',
  in_service: 'bg-violet-50 text-violet-700 ring-1 ring-inset ring-violet-600/20',
  completed: 'bg-emerald-50 text-emerald-700 ring-1 ring-inset ring-emerald-600/20',
  canceled: 'bg-neutral-100 text-neutral-500 ring-1 ring-inset ring-neutral-500/20',
  no_show: 'bg-red-50 text-red-700 ring-1 ring-inset ring-red-600/20',
};

export const NOTIFICATION_TYPE_LABELS: Record<string, string> = {
  booking_confirmation: 'Booking confirmation',
  reminder_48h: '48-hour reminder',
  reminder_2h: '2-hour reminder',
  cancellation_confirmation: 'Cancellation confirmation',
  reschedule_staff_alert: 'Reschedule staff alert',
  test: 'Test',
};
