import { useCallback, useEffect, useMemo, useState } from 'react';
import {
  ArrowLeft, ArrowRight, CalendarDays, Car, Check, Clock, ListChecks,
  PhoneCall, Search, Wrench,
} from 'lucide-react';
import { Alert, Logo, Spinner, StatusBadge } from '@/components/ui';
import { StepHeader } from '@/pages/BookingPage';
import {
  cancelAppointment, fetchAvailableSlots, lookupAppointment, rescheduleAppointment,
} from '@/lib/api';
import { formatDateTime, formatPhone, vehicleLabel } from '@/lib/format';
import { STATUS_LABELS, type Appointment, type Vehicle } from '@/lib/types';

export function ManageBookingPage() {
  const [code, setCode] = useState(() => {
    const m = window.location.hash.match(/code=([A-Za-z0-9]+)/);
    return m ? m[1].toUpperCase() : '';
  });
  const [phone, setPhone] = useState('');
  const [appt, setAppt] = useState<Appointment | null>(null);
  const [customerName, setCustomerName] = useState('');
  const [customerPhone, setCustomerPhone] = useState('');
  const [vehicle, setVehicle] = useState<Vehicle | null>(null);
  const [services, setServices] = useState<string[]>([]);
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [mode, setMode] = useState<'view' | 'reschedule'>('view');
  const [notice, setNotice] = useState<string | null>(null);

  const lookup = useCallback(async () => {
    setBusy(true); setError(null);
    const res = await lookupAppointment(code);
    setBusy(false);
    if (res.error || !res.appointment) { setError(res.error ?? 'Not found.'); setAppt(null); return; }
    setAppt(res.appointment);
    setCustomerName(res.customer_name ?? '');
    setCustomerPhone(res.customer_phone ?? '');
    setVehicle(res.vehicle ?? null);
    setServices(res.services ?? []);
  }, [code]);

  useEffect(() => {
    if (code.length === 8 && phone.replace(/\D/g, '').length >= 10) {
      lookup();
    }
  }, [code, phone, lookup]);

  const withinWindow = appt ? new Date(appt.scheduled_for).getTime() - Date.now() > 24 * 3600 * 1000 : false;
  const canSelfService = appt?.status === 'scheduled' && withinWindow;

  const doCancel = async () => {
    setBusy(true); setError(null); setNotice(null);
    const res = await cancelAppointment(code, phone);
    setBusy(false);
    if (res.error) { setError(res.error); return; }
    setNotice('Your appointment was canceled. A confirmation text was sent if SMS is enabled.');
    if (res.appointment) setAppt(res.appointment);
  };

  return (
    <div className="min-h-screen bg-neutral-100">
      <header className="bg-neutral-900">
        <div className="mx-auto flex max-w-lg items-center justify-between px-4 py-4 sm:max-w-2xl">
          <Logo light />
          <a href="#/" className="rounded-lg px-3 py-1.5 text-xs font-semibold text-neutral-300 ring-1 ring-neutral-700 transition hover:bg-neutral-800 hover:text-white">
            Book now
          </a>
        </div>
      </header>

      <main className="mx-auto max-w-lg space-y-4 px-4 pb-24 pt-6 sm:max-w-2xl">
        <StepHeader icon={<Wrench className="h-5 w-5" />} title="Manage your booking" text="Enter your confirmation code and the phone number you booked with." />

        <div className="card grid gap-3 p-6 sm:grid-cols-2">
          <div>
            <label className="field-label" htmlFor="mcode">Confirmation code</label>
            <input id="mcode" className="field-input font-mono uppercase tracking-widest" maxLength={8} placeholder="A1B2C3D4" value={code} onChange={(e) => setCode(e.target.value.toUpperCase())} />
          </div>
          <div>
            <label className="field-label" htmlFor="mphone">Phone number</label>
            <input id="mphone" className="field-input" type="tel" placeholder="(555) 555-0100" value={phone} onChange={(e) => setPhone(e.target.value)} />
          </div>
          <button className="btn-dark sm:col-span-2" disabled={busy || code.length < 8 || phone.replace(/\D/g, '').length < 10} onClick={lookup}>
            {busy ? <Spinner /> : <>Find booking <Search className="h-4 w-4" /></>}
          </button>
        </div>

        {error && <Alert kind="error">{error}</Alert>}
        {notice && <Alert kind="success">{notice}</Alert>}

        {appt && (
          <div className="card space-y-4 p-6">
            <div className="flex items-center justify-between gap-3">
              <div>
                <p className="text-xs font-medium uppercase tracking-wide text-neutral-500">{formatDateTime(appt.scheduled_for)}</p>
                <h2 className="mt-0.5 text-lg font-bold text-neutral-900">{customerName}</h2>
                <p className="text-sm text-neutral-500">{formatPhone(customerPhone)}</p>
              </div>
              <StatusBadge status={appt.status} label={STATUS_LABELS[appt.status]} />
            </div>

            <dl className="space-y-1.5 text-sm">
              <div className="flex justify-between gap-4"><dt className="text-neutral-500">Vehicle</dt><dd className="font-medium text-neutral-900">{vehicleLabel(vehicle)}</dd></div>
              <div className="flex justify-between gap-4"><dt className="text-neutral-500">Services</dt><dd className="text-right font-medium text-neutral-900">{services.join(', ')}</dd></div>
              <div className="flex justify-between gap-4"><dt className="text-neutral-500">Drop off?</dt><dd className="font-medium text-neutral-900">{appt.drop_off ? 'Drop off' : "I'll wait"}</dd></div>
              {appt.original_slot && (
                <div className="flex justify-between gap-4"><dt className="text-neutral-500">Originally booked</dt><dd className="font-medium text-neutral-900">{formatDateTime(appt.original_slot)}</dd></div>
              )}
            </dl>

            {appt.status === 'scheduled' && !withinWindow && (
              <Alert kind="info">
                This appointment is less than 24 hours away. To reschedule or cancel, please call the shop — online changes aren't possible this close to your time.
              </Alert>
            )}

            {canSelfService && mode === 'view' && (
              <div className="grid gap-3 sm:grid-cols-2">
                <button className="btn-secondary" onClick={() => setMode('reschedule')}>
                  <CalendarDays className="h-4 w-4" /> Reschedule
                </button>
                <button className="btn-primary" disabled={busy} onClick={doCancel}>
                  <PhoneCall className="h-4 w-4" /> Cancel appointment
                </button>
              </div>
            )}

            {mode === 'reschedule' && appt.status === 'scheduled' && (
              <ReschedulePanel
                code={code}
                phone={phone}
                exclude={appt.id}
                onDone={(updated) => { setAppt(updated); setMode('view'); setNotice('Your appointment was moved. We saved the original time in your history.'); }}
                onCancel={() => setMode('view')}
              />
            )}
          </div>
        )}
      </main>
    </div>
  );
}

function ReschedulePanel({
  code, phone, onDone, onCancel,
}: {
  code: string;
  phone: string;
  exclude: string;
  onDone: (a: Appointment) => void;
  onCancel: () => void;
}) {
  const [dayOffset, setDayOffset] = useState(0);
  const [slots, setSlots] = useState<string[]>([]);
  const [selected, setSelected] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const days = useMemo(() => {
    const out: { date: Date; key: string }[] = [];
    const now = new Date();
    for (let i = 0; i < 14; i++) {
      const d = new Date(now);
      d.setDate(now.getDate() + i);
      out.push({ date: d, key: d.toLocaleDateString('en-CA') });
    }
    return out;
  }, []);

  useEffect(() => {
    let cancelled = false;
    setSlots([]);
    setSelected(null);
    fetchAvailableSlots(days[dayOffset].key)
      .then((s) => { if (!cancelled) setSlots(s ?? []); })
      .catch(() => { if (!cancelled) setSlots([]); });
    return () => { cancelled = true; };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [dayOffset]);

  const day = days[dayOffset];

  const move = async () => {
    if (!selected) return;
    setBusy(true); setError(null);
    const res = await rescheduleAppointment(code, phone, selected);
    setBusy(false);
    if (res.error) { setError(res.error); return; }
    if (res.appointment) onDone(res.appointment);
  };

  return (
    <div className="space-y-3 rounded-xl border border-neutral-200 p-4">
      <p className="text-sm font-semibold text-neutral-900">Pick a new time</p>
      <div className="flex items-center justify-between">
        <p className="text-sm text-neutral-600">{day.date.toLocaleDateString('en-US', { weekday: 'short', month: 'short', day: 'numeric' })}</p>
        <div className="flex gap-2">
          <button className="btn-secondary !px-3 !py-1.5" disabled={dayOffset === 0} onClick={() => setDayOffset(dayOffset - 1)} aria-label="Previous day"><ArrowLeft className="h-4 w-4" /></button>
          <button className="btn-secondary !px-3 !py-1.5" disabled={dayOffset === days.length - 1} onClick={() => setDayOffset(dayOffset + 1)} aria-label="Next day"><ArrowRight className="h-4 w-4" /></button>
        </div>
      </div>
      {slots.length === 0 ? (
        <p className="py-4 text-center text-sm text-neutral-500">No open times this day.</p>
      ) : (
        <div className="grid grid-cols-3 gap-2 sm:grid-cols-4">
          {slots.map((s) => {
            const label = s.split(' ')[1]?.slice(0, 5);
            const hour = parseInt(label?.slice(0, 2) ?? '0', 10);
            const min = label?.slice(3, 5);
            const ampm = hour >= 12 ? 'PM' : 'AM';
            const h12 = ((hour + 11) % 12) + 1;
            const active = selected === s;
            return (
              <button key={s} onClick={() => setSelected(s)}
                className={`rounded-xl border px-2 py-2.5 text-sm font-semibold tabular-nums transition ${active ? 'border-red-600 bg-red-600 text-white' : 'border-neutral-200 bg-white text-neutral-800 hover:border-neutral-400'}`}>
                {h12}:{min} {ampm}
              </button>
            );
          })}
        </div>
      )}
      {error && <Alert kind="error">{error}</Alert>}
      <div className="flex gap-3">
        <button className="btn-secondary flex-1" onClick={onCancel}>Back</button>
        <button className="btn-primary flex-1" disabled={!selected || busy} onClick={move}>
          {busy ? <Spinner /> : <><Check className="h-4 w-4" /> Confirm new time</>}
        </button>
      </div>
    </div>
  );
}
