import { supabase } from './supabase';
import type {
  Appointment,
  AppointmentDetail,
  AppointmentHistory,
  CancellationLog,
  Commission,
  Customer,
  Invoice,
  NoShowRecord,
  NotificationRow,
  Service,
  ShopSettings,
  StaffProfile,
  Vehicle,
} from './types';

type Json = Record<string, unknown>;

function unwrap<T>(data: T | null, error: { message: string } | null): T {
  if (error) throw new Error(error.message);
  return data as T;
}

/** Unwrap a one-row JSONB RPC result: the function returns an object that may
 * carry { error } or { appointment } etc. */
function rpcValue<T = Json>(result: unknown): { ok: true; data: T } | { ok: false; error: string } {
  if (result && typeof result === 'object' && 'error' in result) {
    return { ok: false, error: String((result as Json).error) };
  }
  return { ok: true, data: result as T };
}

// ============ Public (booking page) ============

export async function fetchServices(): Promise<Service[]> {
  const { data, error } = await supabase
    .from('services')
    .select('*')
    .eq('active', true)
    .order('sort_order');
  return unwrap(data, error);
}

export async function fetchShopSettings(): Promise<ShopSettings | null> {
  const { data, error } = await supabase
    .from('shop_settings')
    .select('*')
    .eq('id', 1)
    .maybeSingle();
  return unwrap(data, error);
}

export async function fetchAvailableSlots(date: string): Promise<string[]> {
  const { data, error } = await supabase.rpc('get_available_slots', { p_date: date });
  return unwrap(data as string[], error) ?? [];
}
export async function fetchBookingDayStatus(date: string): Promise<{
  can_book: boolean;
  count: number;
  capacity: number;
}> {
  const { data, error } = await supabase.rpc('get_booking_day_status', {
    p_date: date,
  });

  return unwrap(data, error) as {
    can_book: boolean;
    count: number;
    capacity: number;
  };
}

export async function requestVerification(phone: string): Promise<{ sent?: boolean; dev_code?: string; token?: string; error?: string }> {
  const { data, error } = await supabase.rpc('request_customer_verification', { p_phone: phone });
  if (error) return { error: error.message };
  return (data ?? {}) as { sent?: boolean; dev_code?: string; token?: string; error?: string };
}

export async function verifyCode(
  phone: string,
  code: string,
  name: string | null
): Promise<{ token?: string; customer?: Customer; vehicles?: Vehicle[]; needs_name?: boolean; error?: string }> {
  const { data, error } = await supabase.rpc('verify_customer_code', {
    p_phone: phone,
    p_code: code,
    p_name: name,
  });
  if (error) return { error: error.message };
  return (data ?? {}) as { token?: string; customer?: Customer; vehicles?: Vehicle[]; needs_name?: boolean; error?: string };
}

export async function addVehicle(
  token: string,
  v: { year: number; make: string; model: string; plate: string; color?: string }
): Promise<{ vehicle?: Vehicle; error?: string }> {
  const { data, error } = await supabase.rpc('customer_add_vehicle', {
    p_token: token,
    p_year: v.year,
    p_make: v.make,
    p_model: v.model,
    p_plate: v.plate,
    p_color: v.color ?? null,
  });
  if (error) return { error: error.message };
  return (data ?? {}) as { vehicle?: Vehicle; error?: string };
}

export async function bookAppointment(input: {
  token: string;
  vehicleId: string;
  serviceIds: string[];
  slot: string; // "YYYY-MM-DD HH:MM:SS" shop wall clock
  dropOff: boolean;
  notes?: string;
}): Promise<{ appointment?: Appointment; error?: string }> {
  const { data, error } = await supabase.rpc('customer_book', {
    p_token: input.token,
    p_vehicle_id: input.vehicleId,
    p_service_ids: input.serviceIds,
    p_slot: input.slot,
    p_drop_off: input.dropOff,
    p_notes: input.notes ?? null,
  });
  if (error) return { error: error.message };
  return (data ?? {}) as { appointment?: Appointment; error?: string };
}

export async function lookupAppointment(code: string): Promise<{
  appointment?: Appointment;
  customer_name?: string;
  customer_phone?: string;
  vehicle?: Vehicle;
  services?: string[];
  error?: string;
}> {
  const { data, error } = await supabase.rpc('customer_get_appointment', {
    p_confirmation_code: code,
  });
  if (error) return { error: error.message };
  return (data ?? {}) as {
    appointment?: Appointment;
    customer_name?: string;
    customer_phone?: string;
    vehicle?: Vehicle;
    services?: string[];
    error?: string;
  };
}

export async function cancelAppointment(
  code: string,
  phone: string
): Promise<{ appointment?: Appointment; error?: string }> {
  const { data, error } = await supabase.rpc('customer_cancel_appointment', {
    p_confirmation_code: code,
    p_access_code: phone,
  });
  if (error) return { error: error.message };
  return (data ?? {}) as { appointment?: Appointment; error?: string };
}

export async function rescheduleAppointment(
  code: string,
  phone: string,
  newSlot: string
): Promise<{ appointment?: Appointment; error?: string }> {
  const { data, error } = await supabase.rpc('customer_reschedule_appointment', {
    p_confirmation_code: code,
    p_access_code: phone,
    p_new_slot: newSlot,
  });
  if (error) return { error: error.message };
  return (data ?? {}) as { appointment?: Appointment; error?: string };
}

// ============ Staff ============

export async function staffBook(input: {
  name: string;
  phone: string;
  year: number;
  make: string;
  model: string;
  plate: string;
  serviceIds: string[];
  slot: string;
  dropOff: boolean;
  notes?: string;
}): Promise<{ appointment?: Appointment; error?: string }> {
  const { data, error } = await supabase.rpc('staff_book', {
    p_customer_name: input.name,
    p_phone: input.phone,
    p_year: input.year,
    p_make: input.make,
    p_model: input.model,
    p_plate: input.plate,
    p_service_ids: input.serviceIds,
    p_slot: input.slot,
    p_drop_off: input.dropOff,
    p_notes: input.notes ?? null,
  });
  if (error) return { error: error.message };
  return (data ?? {}) as { appointment?: Appointment; error?: string };
}

export type StaffAppointmentRow = Appointment & {
  customers: Pick<Customer, 'id' | 'full_name' | 'phone'> | null;
  vehicles: Vehicle | null;
  appointment_services: { service_id: string; services: { id: string; name: string } | null }[];
};

export async function fetchAppointmentsInRange(fromISO: string, toISO: string): Promise<StaffAppointmentRow[]> {
  const { data, error } = await supabase
    .from('appointments')
    .select('*, customers(id, full_name, phone), vehicles(*), appointment_services(service_id, services(id, name))')
    .gte('scheduled_for', fromISO)
    .lt('scheduled_for', toISO)
    .order('scheduled_for');
  return unwrap(data as StaffAppointmentRow[], error) ?? [];
}

export async function fetchAppointmentHistory(appointmentId: string): Promise<AppointmentHistory[]> {
  const { data, error } = await supabase
    .from('appointment_history')
    .select('*')
    .eq('appointment_id', appointmentId)
    .order('created_at', { ascending: true });
  return unwrap(data, error);
}

export async function updateAppointmentStatus(id: string, status: string): Promise<void> {
  const { error } = await supabase
    .from('appointments')
    .update({
      status,
      ...(status === 'completed' ? { completed_at: new Date().toISOString() } : {}),
    })
    .eq('id', id);
  if (error) throw new Error(error.message);
  // history entry
  await supabase.from('appointment_history').insert({
    appointment_id: id,
    action: 'status_changed',
    details: { status },
    actor: (await supabase.auth.getUser()).data.user?.email ?? 'staff',
  });
}

export async function staffCancel(appointmentId: string, reason: string | null): Promise<{ error?: string }> {
  const { data, error } = await supabase.rpc('staff_cancel_appointment', {
    p_appointment_id: appointmentId,
    p_reason: reason,
  });
  if (error) return { error: error.message };
  return ((data ?? {}) as { error?: string }) ?? {};
}

export async function staffMarkNoShow(appointmentId: string): Promise<{ error?: string }> {
  const { data, error } = await supabase.rpc('staff_mark_no_show', { p_appointment_id: appointmentId });
  if (error) return { error: error.message };
  return ((data ?? {}) as { error?: string }) ?? {};
}

export async function staffSetInvoice(appointmentId: string, amount: number): Promise<{ error?: string }> {
  const { data, error } = await supabase.rpc('staff_set_invoice', {
    p_appointment_id: appointmentId,
    p_amount: amount,
  });
  if (error) return { error: error.message };
  return ((data ?? {}) as { error?: string }) ?? {};
}

export async function staffSetCommissionPaid(appointmentId: string, paid: boolean): Promise<{ error?: string }> {
  const { data, error } = await supabase.rpc('staff_set_commission_paid', {
    p_appointment_id: appointmentId,
    p_paid: paid,
  });
  if (error) return { error: error.message };
  return ((data ?? {}) as { error?: string }) ?? {};
}

export async function searchCustomers(query: string): Promise<(Customer & { vehicles: Vehicle[] })[]> {
  const q = query.trim();
  if (q.length < 2) return [];
  const digits = q.replace(/\D/g, '');
  let orFilter = `full_name.ilike.%${q}%`;
  if (digits.length >= 3) orFilter += `,phone_lookup.ilike.%${digits}%`;
  orFilter += `,vehicles.plate_lookup.ilike.%${q.replace(/\s/g, '')}%`;

  const { data, error } = await supabase
    .from('customers')
    .select('*, vehicles(*)')
    .or(orFilter)
    .limit(20);
  return unwrap(data as (Customer & { vehicles: Vehicle[] })[], error) ?? [];
}

export async function fetchCustomerAppointments(customerId: string): Promise<StaffAppointmentRow[]> {
  const { data, error } = await supabase
    .from('appointments')
    .select('*, customers(id, full_name, phone), vehicles(*), appointment_services(service_id, services(id, name))')
    .eq('customer_id', customerId)
    .order('scheduled_for', { ascending: false });
  return unwrap(data as StaffAppointmentRow[], error) ?? [];
}

export async function fetchCancellations(): Promise<(CancellationLog & {
  customers: Pick<Customer, 'full_name' | 'phone'> | null;
  vehicles: Vehicle | null;
  appointments: Pick<Appointment, 'confirmation_code'> | null;
})[]> {
  const { data, error } = await supabase
    .from('cancellation_logs')
    .select('*, customers(full_name, phone), vehicles(*), appointments(confirmation_code)')
    .order('canceled_at', { ascending: false })
    .limit(200);
  return unwrap(data, error) ?? [];
}

export async function fetchNoShows(): Promise<(NoShowRecord & {
  customers: Pick<Customer, 'full_name' | 'phone'> | null;
  vehicles: Vehicle | null;
})[]> {
  const { data, error } = await supabase
    .from('no_show_records')
    .select('*, customers(full_name, phone), vehicles(*)')
    .order('original_slot', { ascending: false })
    .limit(200);
  return unwrap(data, error) ?? [];
}

export async function updateNoShowFollowUp(
  id: string,
  followUpStatus: string,
  followUpNote: string | null
): Promise<void> {
  const { error } = await supabase
    .from('no_show_records')
    .update({ follow_up_status: followUpStatus, follow_up_note: followUpNote })
    .eq('id', id);
  if (error) throw new Error(error.message);
}

export interface AttributionRow {
  appointment: Appointment;
  customer_name: string | null;
  vehicle: Vehicle | null;
  services: string[];
  invoice: Invoice | null;
  commission: Commission | null;
}

export async function fetchAttributionRows(): Promise<AttributionRow[]> {
  const { data, error } = await supabase
    .from('appointments')
    .select(`*,
      customers(full_name, phone),
      vehicles(*),
      appointment_services(service_id, services(id, name)),
      invoices(*),
      commissions(*)`)
    .order('created_at', { ascending: false })
    .limit(500);
  const rows = (unwrap(
    data as unknown as (Appointment & {
      customers: Pick<Customer, 'full_name' | 'phone'> | null;
      vehicles: Vehicle | null;
      appointment_services: { service_id: string; services: { id: string; name: string } | null }[];
      invoices: Invoice[] | null;
      commissions: Commission[] | null;
    })[] | null,
    error
  ) ?? []) as (Appointment & {
    customers: Pick<Customer, 'full_name' | 'phone'> | null;
    vehicles: Vehicle | null;
    appointment_services: { service_id: string; services: { id: string; name: string } | null }[];
    invoices: Invoice[] | null;
    commissions: Commission[] | null;
  })[];
  return rows.map((r) => ({
    appointment: r,
    customer_name: r.customers?.full_name ?? null,
    vehicle: r.vehicles ?? null,
    services: (r.appointment_services ?? []).map((s) => s.services?.name).filter(Boolean) as string[],
    invoice: r.invoices?.[0] ?? null,
    commission: r.commissions?.[0] ?? null,
  }));
}

export async function fetchNotifications(): Promise<NotificationRow[]> {
  const { data, error } = await supabase
    .from('notifications')
    .select('*')
    .order('created_at', { ascending: false })
    .limit(100);
  return unwrap(data, error) ?? [];
}

export async function fetchBlockedTimes(): Promise<
  { id: string; starts_at: string; ends_at: string; reason: string }[]
> {
  const { data, error } = await supabase
    .from('blocked_times')
    .select('*')
    .gte('ends_at', new Date().toISOString())
    .order('starts_at');
  return unwrap(data, error) ?? [];
}

export async function addBlockedTime(startsAt: string, endsAt: string, reason: string): Promise<{ error?: string }> {
  const { error } = await supabase
    .from('blocked_times')
    .insert({ starts_at: startsAt, ends_at: endsAt, reason, created_by: (await supabase.auth.getUser()).data.user?.email ?? 'staff' });
  if (error) return { error: error.message };
  return {};
}

export async function deleteBlockedTime(id: string): Promise<void> {
  const { error } = await supabase.from('blocked_times').delete().eq('id', id);
  if (error) throw new Error(error.message);
}

export async function fetchHolidays(): Promise<{ id: string; holiday_date: string; label: string }[]> {
  const { data, error } = await supabase
    .from('shop_holidays')
    .select('*')
    .gte('holiday_date', new Date().toISOString().slice(0, 10))
    .order('holiday_date');
  return unwrap(data, error) ?? [];
}

export async function addHoliday(date: string, label: string): Promise<{ error?: string }> {
  const { error } = await supabase.from('shop_holidays').insert({ holiday_date: date, label });
  if (error) return { error: error.message };
  return {};
}

export async function deleteHoliday(id: string): Promise<void> {
  const { error } = await supabase.from('shop_holidays').delete().eq('id', id);
  if (error) throw new Error(error.message);
}

export async function saveShopSettings(patch: Partial<ShopSettings>): Promise<void> {
  const { error } = await supabase.from('shop_settings').update(patch).eq('id', 1);
  if (error) throw new Error(error.message);
}

export async function fetchStaffProfiles(): Promise<StaffProfile[]> {
  const { data, error } = await supabase
    .from('staff_profiles')
    .select('*')
    .order('created_at');
  return unwrap(data, error) ?? [];
}

export async function updateStaffProfile(id: string, patch: Partial<StaffProfile>): Promise<void> {
  const { error } = await supabase.from('staff_profiles').update(patch).eq('id', id);
  if (error) throw new Error(error.message);
}

// ============ Auth ============

export async function signIn(email: string, password: string): Promise<{ error?: string }> {
  const { error } = await supabase.auth.signInWithPassword({ email, password });
  if (error) {
    if (error.message.includes('Invalid login')) return { error: 'Invalid email or password.' };
    return { error: error.message };
  }
  return {};
}

export async function signUpStaff(email: string, password: string, fullName: string): Promise<{ error?: string }> {
  const { error } = await supabase.auth.signUp({
    email,
    password,
    options: { data: { full_name: fullName } },
  });
  if (error) return { error: error.message };
  return {};
}

export async function signOut(): Promise<void> {
  await supabase.auth.signOut();
}
