/** Formatting helpers. The shop timezone setting is "shop local"; the
 * database stores slot instants and the UI renders them with the same
 * timeZone option so they read as wall-clock times customers expect. */

const SHOP_TZ = 'America/New_York';

export function formatTime(instant: string): string {
  return new Date(instant).toLocaleTimeString('en-US', {
    hour: 'numeric',
    minute: '2-digit',
    timeZone: SHOP_TZ,
  });
}

export function formatDate(instant: string): string {
  return new Date(instant).toLocaleDateString('en-US', {
    weekday: 'short',
    month: 'short',
    day: 'numeric',
    timeZone: SHOP_TZ,
  });
}

export function formatDateTime(instant: string): string {
  return `${formatDate(instant)}, ${formatTime(instant)}`;
}

export function formatDateLong(instant: string): string {
  return new Date(instant).toLocaleDateString('en-US', {
    weekday: 'long',
    month: 'long',
    day: 'numeric',
    year: 'numeric',
    timeZone: SHOP_TZ,
  });
}

export function formatMoney(amount: number | string | null | undefined): string {
  const n = typeof amount === 'string' ? parseFloat(amount) : (amount ?? 0);
  return (n ?? 0).toLocaleString('en-US', { style: 'currency', currency: 'USD' });
}

export function formatPhone(phone: string | null | undefined): string {
  if (!phone) return '';
  const d = phone.replace(/\D/g, '');
  if (d.length === 10) return `(${d.slice(0, 3)}) ${d.slice(3, 6)}-${d.slice(6)}`;
  return phone;
}

/** yyyy-mm-dd for a calendar day, in the shop timezone. */
export function shopDateString(d: Date): string {
  return d.toLocaleDateString('en-CA', { timeZone: SHOP_TZ });
}

export function vehicleLabel(v: { year: number; make: string; model: string; plate: string } | null | undefined): string {
  if (!v) return '';
  return `${v.year} ${v.make} ${v.model} — ${v.plate.toUpperCase()}`;
}
