import { useEffect, useMemo, useState } from 'react';
import {
  ArrowLeft, ArrowRight, BadgeCheck, CalendarDays, Car, Check,
  ListChecks, ShieldCheck, Wrench,
} from 'lucide-react';import { Alert, Logo, Spinner } from '@/components/ui';
import {
  addVehicle, bookAppointment, fetchAvailableSlots, fetchBookingDayStatus,
  fetchServices, requestVerification, verifyCode,
} from '@/lib/api';
import { formatDateTime, formatMoney, formatPhone, vehicleLabel } from '@/lib/format';
import type { Appointment, Service, Vehicle } from '@/lib/types';

type Step = 'welcome' | 'verify' | 'name' | 'vehicles' | 'services' | 'slot' | 'done';

interface BookingDraft {
  token: string;
  phone: string;
  name: string;
  vehicleId: string | null;
  serviceIds: string[];
  slot: string | null;
  dropOff: boolean;
}

export function BookingPage() {
  const [step, setStep] = useState<Step>('welcome');
  const [services, setServices] = useState<Service[]>([]);
  const [error, setError] = useState<string | null>(null);
  const [draft, setDraft] = useState<BookingDraft>({
    token: '', phone: '', name: '', vehicleId: null, serviceIds: [], slot: null, dropOff: false,
  });
  const [vehicles, setVehicles] = useState<Vehicle[]>([]);
  const [confirmation, setConfirmation] = useState<Appointment | null>(null);

  useEffect(() => {
    fetchServices().then(setServices).catch((e) => setError(e.message));
  }, []);

  return (
    <div className="min-h-screen bg-neutral-100">
      <header className="bg-neutral-900">
        <div className="mx-auto flex max-w-lg items-center justify-between px-4 py-4 sm:max-w-2xl">
          <Logo light />
          <a href="#staff" className="rounded-lg px-3 py-1.5 text-xs font-semibold text-neutral-300 ring-1 ring-neutral-700 transition hover:bg-neutral-800 hover:text-white">
            Staff Login
          </a>
        </div>
      </header>

      <main className="mx-auto max-w-lg px-4 pb-24 pt-6 sm:max-w-2xl">
        {error && <div className="mb-4"><Alert kind="error">{error}</Alert></div>}

        {step === 'welcome' && (
          <Welcome
            onStart={() => setStep('verify')}
            onManage={() => { window.location.hash = '#manage'; }}
          />
        )}
        {step === 'verify' && (
          <VerifyStep
            onVerified={(token, phone, name, vehs) => {
              setDraft((d) => ({ ...d, token, phone, name }));
              setVehicles(vehs ?? []);
              setStep(vehs && vehs.length > 0 ? 'vehicles' : 'vehicles');
            }}
            onBack={() => setStep('welcome')}
          />
        )}
        {step === 'vehicles' && (
          <VehicleStep
            vehicles={vehicles}
            token={draft.token}
            selectedId={draft.vehicleId}
            onSelect={(id) => setDraft((d) => ({ ...d, vehicleId: id }))}
            onAdded={(v) => {
              setVehicles((vs) => [...vs, v]);
              setDraft((d) => ({ ...d, vehicleId: v.id }));
            }}
            onNext={() => setStep('services')}
            onBack={() => setStep('verify')}
          />
        )}
        {step === 'services' && (
          <ServiceStep
            services={services}
            selected={draft.serviceIds}
            onToggle={(id) => setDraft((d) => ({
              ...d,
              serviceIds: d.serviceIds.includes(id) ? d.serviceIds.filter((s) => s !== id) : [...d.serviceIds, id],
            }))}
            onNext={() => setStep('slot')}
            onBack={() => setStep('vehicles')}
          />
        )}
        {step === 'slot' && (
          <SlotStep
            serviceIds={draft.serviceIds}
            services={services}
            dropOff={draft.dropOff}
            onDropOffChange={(v) => setDraft((d) => ({ ...d, dropOff: v }))}
            onSlot={(slot) => setDraft((d) => ({ ...d, slot }))}
            selectedSlot={draft.slot}
            onNext={async (slotOverride) => {
if ((!draft.dropOff && !draft.slot) || !draft.vehicleId) {
  setError(
    draft.dropOff
      ? 'Please select a vehicle and drop-off date.'
      : 'Please select a vehicle and appointment time.'
  );
  return;
}

  setError(null);

  try {
    const res = await bookAppointment({
      token: draft.token,
      vehicleId: draft.vehicleId,
      serviceIds: draft.serviceIds,
      slot: slotOverride ?? draft.slot,
      dropOff: draft.dropOff,
    });

    if (res.error) {
      setError(res.error);
      return;
    }

    if (res.appointment) {
      setConfirmation(res.appointment);
      setStep('done');
      return;
    }

    setError('The booking request returned no appointment. Please try again.');
  } catch (err) {
    console.error('Booking error:', err);
    setError(
      err instanceof Error ? err.message : 'Something went wrong while booking.'
    );
  }
}}
            onBack={() => setStep('services')}
          />
        )}
        {step === 'done' && confirmation && (
          <Confirmation
            appointment={confirmation}
            vehicle={vehicles.find((v) => v.id === draft.vehicleId)}
            services={services.filter((s) => draft.serviceIds.includes(s.id))}
            name={draft.name}
            phone={draft.phone}
          />
        )}
      </main>
    </div>
  );
}

// ==================== Welcome ====================

function Welcome({ onStart, onManage }: { onStart: () => void; onManage: () => void }) {
  const items = [
    { icon: <ShieldCheck className="h-5 w-5" />, title: 'Verify once', text: 'Confirm your phone with a 6-digit code. No password, no app.' },
    { icon: <Car className="h-5 w-5" />, title: 'Your garage', text: 'We remember your vehicles so rebooking takes seconds.' },
    { icon: <CalendarDays className="h-5 w-5" />, title: 'Pick your time', text: 'Choose a 15-minute arrival window that works for you.' },
  ];
  return (
    <div className="space-y-6">
      <div className="card overflow-hidden">
        <div className="bg-neutral-900 px-6 py-8 text-center">
          <div className="mx-auto mb-3 flex h-14 w-14 items-center justify-center rounded-2xl bg-red-600">
            <Wrench className="h-7 w-7 text-white" strokeWidth={2.5} />
          </div>
          <h1 className="text-2xl font-bold text-white">Book your next service</h1>
          <p className="mt-1 text-sm text-neutral-400">Quality Car Care · Trusted since 1993</p>
        </div>
        <div className="space-y-4 px-6 py-6">
          {items.map((it) => (
            <div key={it.title} className="flex items-start gap-3">
              <div className="mt-0.5 flex h-9 w-9 shrink-0 items-center justify-center rounded-xl bg-red-50 text-red-600">
                {it.icon}
              </div>
              <div>
                <p className="text-sm font-semibold text-neutral-900">{it.title}</p>
                <p className="text-sm text-neutral-500">{it.text}</p>
              </div>
            </div>
          ))}
        </div>
        <div className="space-y-3 px-6 pb-6">
          <button className="btn-primary w-full" onClick={onStart}>
            Start booking <ArrowRight className="h-4 w-4" />
          </button>
          <button className="btn-secondary w-full" onClick={onManage}>
            Manage an existing booking
          </button>
        </div>
      </div>
    </div>
  );
}

// ==================== Verify ====================

function VerifyStep({
  onVerified, onBack,
}: {
  onVerified: (token: string, phone: string, name: string, vehicles: Vehicle[]) => void;
  onBack: () => void;
}) {
  const [phase, setPhase] = useState<'phone' | 'code' | 'name'>('phone');
  const [phone, setPhone] = useState('');
  const [code, setCode] = useState('');
  const [name, setName] = useState('');
  const [devCode, setDevCode] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const sendCode = async () => {
  setBusy(true);
  setError(null);

  const res = await requestVerification(phone);

  setBusy(false);

  if (res.error) {
    if (res.error.toLowerCase().includes('too many attempts')) {
      setError(
        'You have requested too many verification codes. Please wait 15 minutes before trying again.'
      );
    } else {
      setError(res.error);
    }
    return;
  }

  setDevCode(res.dev_code ?? null);
  setPhase('code');
};

  const checkCode = async () => {
    setBusy(true); setError(null);
    const res = await verifyCode(phone, code, null);
    setBusy(false);
    if (res.error) { setError(res.error); return; }
    if (res.needs_name) { setPhase('name'); return; }
    if (res.token && res.customer) {
      onVerified(res.token, phone, res.customer.full_name, res.vehicles ?? []);
    }
  };

  const submitName = async () => {
    setBusy(true); setError(null);
    const res = await verifyCode(phone, code, name.trim() || null);
    setBusy(false);
    if (res.error) { setError(res.error); return; }
    if (res.needs_name) { setError('Please enter your name to continue.'); return; }
    if (res.token && res.customer) {
      onVerified(res.token, phone, res.customer.full_name, res.vehicles ?? []);
    }
  };

  return (
    <div className="space-y-4">
      <StepHeader
        icon={<ShieldCheck className="h-5 w-5" />}
        title="Verify it's you"
        text="We check your phone with a 6-digit code so your saved details stay private."
        onBack={onBack}
      />

      {phase === 'phone' && (
        <div className="card space-y-4 p-6">
  <div>
    <label className="field-label" htmlFor="phone">Mobile phone number</label>
    <input
      id="phone" className="field-input" type="tel" inputMode="tel" autoComplete="tel"
      placeholder="(555) 555-0100" value={phone} onChange={(e) => {
  setPhone(e.target.value);
  setError(null);
}}
    />
  </div>

  {error && <Alert kind="error">{error}</Alert>}

  <button className="btn-primary w-full" disabled={busy || phone.replace(/\D/g, '').length < 10} onClick={sendCode}>
    {busy ? <Spinner /> : <>Get code <ArrowRight className="h-4 w-4" /></>}
  </button>
</div>
      )}

      {phase === 'code' && (
        <div className="card space-y-4 p-6">
          {devCode && (
            <Alert kind="info">
              <span className="block">SMS delivery is not configured yet, so here is your code:</span>
              <span className="mt-1 block font-mono text-lg font-bold tracking-widest">{devCode}</span>
            </Alert>
          )}
          <div>
            <label className="field-label" htmlFor="code">6-digit code sent to {formatPhone(phone)}</label>
            <input
              id="code" className="field-input text-center font-mono text-2xl tracking-[0.5em]" type="text"
              inputMode="numeric" maxLength={6} autoComplete="one-time-code"
              placeholder="000000" value={code} onChange={(e) => setCode(e.target.value.replace(/\D/g, ''))}
            />
          </div>
          <button className="btn-primary w-full" disabled={busy || code.length !== 6} onClick={checkCode}>
            {busy ? <Spinner /> : <>Verify <BadgeCheck className="h-4 w-4" /></>}
          </button>
          <button className="btn-secondary w-full" disabled={busy} onClick={sendCode}>Resend code</button>
        </div>
      )}

      {phase === 'name' && (
        <div className="card space-y-4 p-6">
          <p className="text-sm font-medium text-neutral-700">
            Welcome! We couldn't find an account with this number — what's your name?
          </p>
          <div>
            <label className="field-label" htmlFor="name">Full name</label>
            <input
              id="name" className="field-input" type="text" autoComplete="name"
              value={name} onChange={(e) => setName(e.target.value)}
            />
          </div>
          <button className="btn-primary w-full" disabled={busy || name.trim().length < 2} onClick={submitName}>
            {busy ? <Spinner /> : <>Continue <ArrowRight className="h-4 w-4" /></>}
          </button>
        </div>
      )}
    </div>
  );
}

// ==================== Vehicles ====================

function VehicleStep({
  vehicles, token, selectedId, onSelect, onAdded, onNext, onBack,
}: {
  vehicles: Vehicle[];
  token: string;
  selectedId: string | null;
  onSelect: (id: string) => void;
  onAdded: (v: Vehicle) => void;
  onNext: (slotOverride?: string) => void;
  onBack: () => void;
}) {
  const [adding, setAdding] = useState(vehicles.length === 0);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [form, setForm] = useState({ year: '', make: '', model: '', plate: '' });

  const submit = async () => {
    setBusy(true); setError(null);
    const res = await addVehicle(token, {
      year: parseInt(form.year, 10),
      make: form.make,
      model: form.model,
      plate: form.plate,
    });
    setBusy(false);
    if (res.error || !res.vehicle) { setError(res.error ?? 'Could not save the vehicle.'); return; }
    onAdded(res.vehicle);
    setAdding(false);
    setForm({ year: '', make: '', model: '', plate: '' });
  };

  const currentYear = new Date().getFullYear() + 1;

  return (
    <div className="space-y-4">
      <StepHeader icon={<Car className="h-5 w-5" />} title="Your vehicle" text="Which vehicle are we servicing?" onBack={onBack} />

      {vehicles.length > 0 && (
        <div className="space-y-3">
          {vehicles.map((v) => (
            <button
              key={v.id}
              onClick={() => onSelect(v.id)}
              className={`card flex w-full items-center gap-3 p-4 text-left transition ${selectedId === v.id ? 'ring-2 ring-red-600' : 'hover:border-neutral-300'}`}
            >
              <div className={`flex h-10 w-10 shrink-0 items-center justify-center rounded-xl ${selectedId === v.id ? 'bg-red-600 text-white' : 'bg-neutral-100 text-neutral-500'}`}>
                <Car className="h-5 w-5" />
              </div>
              <div className="min-w-0 flex-1">
                <p className="truncate text-sm font-semibold text-neutral-900">{v.year} {v.make} {v.model}</p>
                <p className="text-xs text-neutral-500">Plate {v.plate.toUpperCase()}</p>
              </div>
              {selectedId === v.id && <Check className="h-5 w-5 shrink-0 text-red-600" />}
            </button>
          ))}
        </div>
      )}

      {adding ? (
        <div className="card space-y-4 p-6">
          <div className="grid grid-cols-2 gap-3">
            <div>
              <label className="field-label" htmlFor="year">Year</label>
              <input id="year" className="field-input" type="number" inputMode="numeric" placeholder={`${currentYear - 8}`} value={form.year} onChange={(e) => setForm({ ...form, year: e.target.value })} />
            </div>
            <div>
              <label className="field-label" htmlFor="make">Make</label>
              <input id="make" className="field-input" placeholder="Toyota" value={form.make} onChange={(e) => setForm({ ...form, make: e.target.value })} />
            </div>
          </div>
          <div>
            <label className="field-label" htmlFor="model">Model</label>
            <input id="model" className="field-input" placeholder="Camry" value={form.model} onChange={(e) => setForm({ ...form, model: e.target.value })} />
          </div>
          <div>
            <label className="field-label" htmlFor="plate">License plate</label>
            <input id="plate" className="field-input uppercase" placeholder="ABC123" value={form.plate} onChange={(e) => setForm({ ...form, plate: e.target.value.toUpperCase() })} />
          </div>
          {error && <Alert kind="error">{error}</Alert>}
          <div className="flex gap-3">
            {vehicles.length > 0 && (
              <button className="btn-secondary flex-1" onClick={() => setAdding(false)}>Cancel</button>
            )}
            <button
              className="btn-primary flex-1"
              disabled={busy || !form.year || !form.make.trim() || !form.model.trim() || !form.plate.trim()}
              onClick={submit}
            >
              {busy ? <Spinner /> : 'Save vehicle'}
            </button>
          </div>
        </div>
      ) : (
        <button className="btn-secondary w-full" onClick={() => setAdding(true)}>
          <Car className="h-4 w-4" /> Add another vehicle
        </button>
      )}

      {!adding && (
        <button className="btn-primary w-full" disabled={!selectedId} onClick={onNext}>
          Continue <ArrowRight className="h-4 w-4" />
        </button>
      )}
    </div>
  );
}

// ==================== Services ====================

function ServiceStep({
  services, selected, onToggle, onNext, onBack,
}: {
  services: Service[];
  selected: string[];
  onToggle: (id: string) => void;
  onNext: () => void;
  onBack: () => void;
}) {
  return (
    <div className="space-y-4">
      <StepHeader icon={<ListChecks className="h-5 w-5" />} title="What do you need?" text="Choose one or more services." onBack={onBack} />
      <div className="space-y-3">
        {services.map((s) => {
          const active = selected.includes(s.id);
          return (
            <button
              key={s.id}
              onClick={() => onToggle(s.id)}
              className={`card flex w-full items-center gap-3 p-4 text-left transition ${active ? 'ring-2 ring-red-600' : 'hover:border-neutral-300'}`}
            >
              <div className={`flex h-10 w-10 shrink-0 items-center justify-center rounded-xl ${active ? 'bg-red-600 text-white' : 'bg-neutral-100 text-neutral-500'}`}>
                <Wrench className="h-5 w-5" />
              </div>
              <div className="min-w-0 flex-1">
                <p className="text-sm font-semibold text-neutral-900">{s.name}</p>
                {s.description && <p className="text-xs text-neutral-500">{s.description}</p>}
              </div>
          
              {active && <Check className="h-5 w-5 shrink-0 text-red-600" />}
            </button>
          );
        })}
      </div>
      <button className="btn-primary w-full" disabled={selected.length === 0} onClick={onNext}>
        Continue <ArrowRight className="h-4 w-4" />
      </button>
    </div>
  );
}

// ==================== Slot picker ====================


function SlotStep({
  serviceIds, services, dropOff, onDropOffChange, onSlot, selectedSlot, onNext, onBack,
}: {
  serviceIds: string[];
  services: Service[];
  dropOff: boolean;
  onDropOffChange: (v: boolean) => void;
  onSlot: (slot: string | null) => void;
  selectedSlot: string | null;
  onNext: () => void;
  onBack: () => void;
}) {
  const [dayOffset, setDayOffset] = useState(0);
  const [slots, setSlots] = useState<string[]>([]);
  const [loading, setLoading] = useState(true);
  const [dayStatus, setDayStatus] = useState<{
    can_book: boolean;
    count: number;
    capacity: number;
  } | null>(null);

  const days = useMemo(() => {
    const out: { date: Date; key: string }[] = [];
    const now = new Date();

    for (let i = 0; i < 30; i++) {
      const d = new Date(now);
      d.setDate(now.getDate() + i);
      out.push({ date: d, key: d.toLocaleDateString('en-CA') });
    }

    return out;
  }, []);

  useEffect(() => {
    let cancelled = false;
    const date = days[dayOffset].key;

    setLoading(true);
    setDayStatus(null);
    onSlot(null);

    Promise.all([
      fetchBookingDayStatus(date),
      dropOff ? Promise.resolve([]) : fetchAvailableSlots(date),
    ])
      .then(([status, availableSlots]) => {
        if (cancelled) return;
        setDayStatus(status);
        setSlots(availableSlots ?? []);
      })
      .catch(() => {
        if (cancelled) return;
        setDayStatus(null);
        setSlots([]);
      })
      .finally(() => {
        if (!cancelled) setLoading(false);
      });

    return () => {
      cancelled = true;
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [dayOffset, dropOff]);

  const day = days[dayOffset];
  const prettyDate = day.date.toLocaleDateString('en-US', {
    weekday: 'long',
    month: 'long',
    day: 'numeric',
    year: 'numeric',
  });

  const handleTypeChange = (isDropOff: boolean) => {
    onDropOffChange(isDropOff);
    onSlot(null);
  };

  const handleNext = () => {
  const slot = dropOff ? `${day.key} 12:00:00` : selectedSlot;

  if (dropOff) {
    onSlot(slot);
  }

  onNext(slot ?? undefined);
};

  const full = !dayStatus?.can_book;

  return (
    <div className="space-y-4">
      <StepHeader
        icon={<CalendarDays className="h-5 w-5" />}
        title={dropOff ? "Choose a drop-off date" : "Choose a waiter appointment"}
        text={
          dropOff
            ? "Choose the day you plan to leave your vehicle. No arrival time is needed."
            : "Waiter appointments are available every 30 minutes, from 8:00 AM through 4:00 PM."
        }
        onBack={onBack}
      />

      <div className="card space-y-3 p-4">
        <p className="text-sm font-semibold text-neutral-900">
          How will you bring in your vehicle?
        </p>

        <div className="grid grid-cols-2 gap-3">
          <button
            onClick={() => handleTypeChange(false)}
            className={`rounded-xl border px-3 py-3 text-sm font-semibold transition ${
              !dropOff
                ? 'border-red-600 bg-red-50 text-red-700'
                : 'border-neutral-200 bg-white text-neutral-700'
            }`}
          >
            I'll wait
          </button>

          <button
            onClick={() => handleTypeChange(true)}
            className={`rounded-xl border px-3 py-3 text-sm font-semibold transition ${
              dropOff
                ? 'border-red-600 bg-red-50 text-red-700'
                : 'border-neutral-200 bg-white text-neutral-700'
            }`}
          >
            Drop off
          </button>
        </div>

        <p className="text-xs text-neutral-500">
          {dropOff
            ? "Leave your vehicle with us anytime during the day or use our overnight key drop. We'll call when it's ready."
            : "Choose a specific appointment time and wait while we service your vehicle."}
        </p>
      </div>

      <div className="card p-4">
        <div className="mb-3 flex items-center justify-between gap-3">
          <div>
            <p className="text-xs font-medium uppercase tracking-wide text-neutral-500">
              Selected date
            </p>
            <p className="text-sm font-semibold text-neutral-900">{prettyDate}</p>
          </div>

          <div className="flex gap-2">
            <button
              className="btn-secondary !px-3 !py-1.5"
              disabled={dayOffset === 0 || loading}
              onClick={() => setDayOffset(dayOffset - 1)}
              aria-label="Previous day"
            >
              <ArrowLeft className="h-4 w-4" />
            </button>

            <button
              className="btn-secondary !px-3 !py-1.5"
              disabled={dayOffset === days.length - 1 || loading}
              onClick={() => setDayOffset(dayOffset + 1)}
              aria-label="Next day"
            >
              <ArrowRight className="h-4 w-4" />
            </button>
          </div>
        </div>

        {loading ? (
          <div className="flex justify-center py-8 text-neutral-400">
            <Spinner />
          </div>
        ) : !dayStatus ? (
          <p className="py-6 text-center text-sm text-red-600">
            We couldn't check availability. Please try again.
          </p>
        ) : (
          <>
            <div className="mb-4 rounded-xl bg-neutral-50 p-3 text-center">
              <p className="text-sm font-semibold text-neutral-800">
                {dayStatus.count} of {dayStatus.capacity} oil changes booked
              </p>
              <p className="mt-1 text-xs text-neutral-500">
                {full
                  ? "This day is full. Please choose another date."
                  : `${dayStatus.capacity - dayStatus.count} spots remaining`}
              </p>
            </div>

            {full ? (
              <p className="py-4 text-center text-sm text-neutral-500">
                No more oil changes can be booked on this date.
              </p>
            ) : dropOff ? (
              <div className="rounded-xl border border-emerald-200 bg-emerald-50 p-4 text-center">
                <Check className="mx-auto h-6 w-6 text-emerald-600" />
                <p className="mt-2 text-sm font-semibold text-emerald-800">
                  Drop-off date available
                </p>
                <p className="mt-1 text-xs text-emerald-700">
                  No arrival time is necessary.
                </p>
              </div>
            ) : slots.length === 0 ? (
              <p className="py-6 text-center text-sm text-neutral-500">
                No waiter appointment times are available this day.
                Try another date.
              </p>
            ) : (
              <div className="grid grid-cols-3 gap-2 sm:grid-cols-4">
                {slots.map((s) => {
                  const label = s.split(' ')[1]?.slice(0, 5);
                  const hour = parseInt(label?.slice(0, 2) ?? '0', 10);
                  const min = label?.slice(3, 5);
                  const ampm = hour >= 12 ? 'PM' : 'AM';
                  const h12 = ((hour + 11) % 12) + 1;
                  const active = selectedSlot === s;

                  return (
                    <button
                      key={s}
                      onClick={() => onSlot(s)}
                      className={`rounded-xl border px-2 py-2.5 text-sm font-semibold tabular-nums transition ${
                        active
                          ? 'border-red-600 bg-red-600 text-white'
                          : 'border-neutral-200 bg-white text-neutral-800 hover:border-neutral-400'
                      }`}
                    >
                      {h12}:{min} {ampm}
                    </button>
                  );
                })}
              </div>
            )}
          </>
        )}
      </div>

      <button
        className="btn-primary w-full"
        disabled={
          loading ||
          !dayStatus?.can_book ||
          (!dropOff && !selectedSlot)
        }
        onClick={handleNext}
      >
        Confirm booking <Check className="h-4 w-4" />
      </button>
    </div>
  );
}

// ==================== Confirmation ====================

function Confirmation({
  appointment, vehicle, services, name, phone,
}: {
  appointment: Appointment;
  vehicle?: Vehicle;
  services: Service[];
  name: string;
  phone: string;
}) {
  return (
    <div className="space-y-4">
      <div className="card overflow-hidden">
        <div className="bg-emerald-600 px-6 py-8 text-center">
          <div className="mx-auto mb-3 flex h-14 w-14 items-center justify-center rounded-full bg-white/20">
            <Check className="h-8 w-8 text-white" strokeWidth={3} />
          </div>
          <h1 className="text-xl font-bold text-white">You're booked, {name.split(' ')[0]}!</h1>
          <p className="mt-1 text-sm text-emerald-100">
  {appointment.drop_off
    ? new Date(appointment.scheduled_for).toLocaleDateString('en-US', {
        weekday: 'long',
        month: 'long',
        day: 'numeric',
        year: 'numeric',
      })
    : formatDateTime(appointment.scheduled_for)}
</p>
        </div>
        <div className="space-y-4 p-6">
          <div className="rounded-xl bg-neutral-50 p-4 text-center">
            <p className="text-xs font-medium uppercase tracking-wide text-neutral-500">Confirmation code</p>
            <p className="mt-1 font-mono text-3xl font-bold tracking-[0.2em] text-neutral-900">{appointment.confirmation_code}</p>
            <p className="mt-2 text-xs text-neutral-500">Save this code to view, reschedule, or cancel.</p>
          </div>

          <dl className="space-y-2 text-sm">
            <div className="flex justify-between gap-4"><dt className="text-neutral-500">Vehicle</dt><dd className="font-medium text-neutral-900">{vehicleLabel(vehicle)}</dd></div>
            <div className="flex justify-between gap-4"><dt className="text-neutral-500">Phone</dt><dd className="font-medium text-neutral-900">{formatPhone(phone)}</dd></div>
            <div className="flex justify-between gap-4"><dt className="text-neutral-500">Services</dt><dd className="text-right font-medium text-neutral-900">{services.map((s) => s.name).join(', ')}</dd></div>
            <div className="flex justify-between gap-4"><dt className="text-neutral-500">Drop off?</dt><dd className="font-medium text-neutral-900">{appointment.drop_off ? 'Drop off' : "I'll wait"}</dd></div>
          </dl>
        </div>
      </div>

      <button className="btn-dark w-full" onClick={() => { window.location.hash = `#manage?code=${appointment.confirmation_code}`; }}>
        View / manage this booking
      </button>
      <button className="btn-secondary w-full" onClick={() => window.location.reload()}>
        Book another vehicle
      </button>
    </div>
  );
}

export function StepHeader({ icon, title, text, onBack }: { icon: React.ReactNode; title: string; text: string; onBack?: () => void }) {
  return (
    <div className="flex items-start gap-3">
      {onBack && (
        <button onClick={onBack} className="mt-0.5 rounded-xl border border-neutral-200 bg-white p-2.5 text-neutral-600 transition hover:bg-neutral-50" aria-label="Go back">
          <ArrowLeft className="h-4 w-4" />
        </button>
      )}
      <div>
        <h2 className="flex items-center gap-2 text-lg font-bold text-neutral-900">
          <span className="text-red-600">{icon}</span> {title}
        </h2>
        <p className="text-sm text-neutral-500">{text}</p>
      </div>
    </div>
  );
}
