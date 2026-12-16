import { useEffect, useMemo, useState } from 'react';
import {
  CalendarDays, ChevronLeft, ChevronRight, Clock, User, Wrench, X,
} from 'lucide-react';
import { Alert, Spinner, StatusBadge } from '@/components/ui';
import {
  fetchAppointmentsInRange, staffCancel, staffMarkNoShow, staffSetInvoice,
  updateAppointmentStatus, type StaffAppointmentRow,
} from '@/lib/api';
import { formatDateLong, formatMoney, formatTime, vehicleLabel } from '@/lib/format';
import { STATUS_LABELS, STATUS_STYLES, type AppointmentStatus } from '@/lib/types';

type View = 'day' | 'week' | 'month';

interface Props {
  refreshKey?: number;
}

export function AdvisorCalendar({ refreshKey = 0 }: Props) {
  const [view, setView] = useState<View>('day');
  const [anchor, setAnchor] = useState(() => new Date());
  const [rows, setRows] = useState<StaffAppointmentRow[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [selected, setSelected] = useState<StaffAppointmentRow | null>(null);
  const [reloadTick, setReloadTick] = useState(0);

  const range = useMemo(() => {
    const from = new Date(anchor);
    const to = new Date(anchor);
    if (view === 'day') {
      from.setHours(0, 0, 0, 0);
      to.setDate(to.getDate() + 1);
    } else if (view === 'week') {
      const dow = (from.getDay() + 6) % 7; // Monday = 0
      from.setDate(from.getDate() - dow);
      from.setHours(0, 0, 0, 0);
      to.setTime(from.getTime());
      to.setDate(from.getDate() + 7);
    } else {
      from.setDate(1);
      from.setHours(0, 0, 0, 0);
      to.setTime(from.getTime());
      to.setMonth(from.getMonth() + 1);
      // include trailing days of adjacent months that appear in the grid
      to.setDate(to.getDate() + 7);
    }
    return { from: from.toISOString(), to: to.toISOString() };
  }, [anchor, view]);

  useEffect(() => {
    let cancelled = false;
    setLoading(true);
    setError(null);
    fetchAppointmentsInRange(range.from, range.to)
      .then((r) => { if (!cancelled) setRows(r); })
      .catch((e) => { if (!cancelled) setError(e.message); })
      .finally(() => { if (!cancelled) setLoading(false); });
    return () => { cancelled = true; };
  }, [range, refreshKey, reloadTick]);

  useEffect(() => {
    if (!selected) return;
    const fresh = rows.find((r) => r.id === selected.id);
    if (fresh && fresh !== selected) setSelected(fresh);
  }, [rows, selected]);

  const step = (dir: 1 | -1) => {
    setAnchor((a) => {
      const next = new Date(a);
      if (view === 'day') next.setDate(next.getDate() + dir);
      else if (view === 'week') next.setDate(next.getDate() + 7 * dir);
      else next.setMonth(next.getMonth() + dir);
      return next;
    });
  };

  const byDay = useMemo(() => {
    const map = new Map<string, StaffAppointmentRow[]>();
    for (const r of rows) {
      const key = new Date(r.scheduled_for).toLocaleDateString('en-CA'); // shop-tz date via format helpers
      if (!map.has(key)) map.set(key, []);
      map.get(key)!.push(r);
    }
    for (const list of map.values()) {
      list.sort((a, b) => a.scheduled_for.localeCompare(b.scheduled_for));
    }
    return map;
  }, [rows]);

  const title =
    view === 'day'
      ? anchor.toLocaleDateString('en-US', { weekday: 'long', month: 'long', day: 'numeric' })
      : view === 'week'
        ? `Week of ${anchor.toLocaleDateString('en-US', { month: 'short', day: 'numeric' })}`
        : anchor.toLocaleDateString('en-US', { month: 'long', year: 'numeric' });

  return (
    <div className="space-y-4">
      <div className="flex flex-wrap items-center justify-between gap-3">
        <div className="flex items-center gap-2">
          <button className="btn-secondary !px-3 !py-2" onClick={() => step(-1)} aria-label="Previous">
            <ChevronLeft className="h-4 w-4" />
          </button>
          <button className="btn-secondary !px-3 !py-2" onClick={() => step(1)} aria-label="Next">
            <ChevronRight className="h-4 w-4" />
          </button>
          <button className="btn-secondary !px-3 !py-2 text-xs" onClick={() => setAnchor(new Date())}>Today</button>
          <h2 className="ml-1 text-base font-bold text-neutral-900">{title}</h2>
        </div>
        <div className="flex rounded-xl border border-neutral-200 bg-white p-1 shadow-sm">
          {(['day', 'week', 'month'] as View[]).map((v) => (
            <button
              key={v}
              onClick={() => setView(v)}
              className={`rounded-lg px-3.5 py-1.5 text-xs font-semibold capitalize transition ${
                view === v ? 'bg-neutral-900 text-white' : 'text-neutral-600 hover:text-neutral-900'
              }`}
            >
              {v}
            </button>
          ))}
        </div>
      </div>

      {error && <Alert kind="error">{error}</Alert>}

      {loading ? (
        <div className="flex justify-center py-16 text-neutral-400"><Spinner className="h-8 w-8" /></div>
      ) : (
        <>
          {view === 'day' && <DayView rows={byDay.get(anchor.toLocaleDateString('en-CA')) ?? []} onSelect={setSelected} anchor={anchor} />}
          {view === 'week' && <WeekView anchor={anchor} byDay={byDay} onSelect={setSelected} />}
          {view === 'month' && <MonthView anchor={anchor} byDay={byDay} onSelect={setSelected} />}
        </>
      )}

      {selected && (
        <AppointmentDrawer
          row={selected}
          onClose={() => setSelected(null)}
          onChanged={() => setReloadTick((t) => t + 1)}
        />
      )}
    </div>
  );
}

// ==================== Day ====================

function DayView({ rows, onSelect, anchor }: { rows: StaffAppointmentRow[]; onSelect: (r: StaffAppointmentRow) => void; anchor: Date }) {
  const isToday = anchor.toLocaleDateString('en-CA') === new Date().toLocaleDateString('en-CA');
  return (
    <div className="space-y-3">
      {rows.length === 0 ? (
        <EmptyDay isToday={isToday} />
      ) : (
        rows.map((r) => <AppointmentCard key={r.id} row={r} onSelect={onSelect} showDate={false} />)
      )}
    </div>
  );
}

// ==================== Week ====================

function WeekView({
  anchor, byDay, onSelect,
}: {
  anchor: Date;
  byDay: Map<string, StaffAppointmentRow[]>;
  onSelect: (r: StaffAppointmentRow) => void;
}) {
  const days = useMemo(() => {
    const out: Date[] = [];
    const start = new Date(anchor);
    const dow = (start.getDay() + 6) % 7;
    start.setDate(start.getDate() - dow);
    for (let i = 0; i < 7; i++) {
      out.push(new Date(start));
      start.setDate(start.getDate() + 1);
    }
    return out;
  }, [anchor]);

  return (
    <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-1">
      {days.map((d) => {
        const key = d.toLocaleDateString('en-CA');
        const list = byDay.get(key) ?? [];
        const isToday = key === new Date().toLocaleDateString('en-CA');
        return (
          <div key={key} className={`card overflow-hidden ${isToday ? 'ring-2 ring-red-600/40' : ''}`}>
            <div className={`flex items-center justify-between px-4 py-2.5 ${isToday ? 'bg-red-50' : 'bg-neutral-50'}`}>
              <p className={`text-sm font-bold ${isToday ? 'text-red-700' : 'text-neutral-800'}`}>
                {d.toLocaleDateString('en-US', { weekday: 'long', month: 'short', day: 'numeric' })}
              </p>
              <span className="chip bg-white text-neutral-500 ring-1 ring-neutral-200">{list.length} appt{list.length === 1 ? '' : 's'}</span>
            </div>
            <div className="divide-y divide-neutral-100">
              {list.length === 0 ? (
                <p className="px-4 py-4 text-xs text-neutral-400">No appointments</p>
              ) : (
                list.map((r) => <WeekRow key={r.id} row={r} onSelect={onSelect} />)
              )}
            </div>
          </div>
        );
      })}
    </div>
  );
}

function WeekRow({ row, onSelect }: { row: StaffAppointmentRow; onSelect: (r: StaffAppointmentRow) => void }) {
  return (
    <button onClick={() => onSelect(row)} className="flex w-full items-center gap-3 px-4 py-3 text-left transition hover:bg-neutral-50">
      <span className="w-16 shrink-0 text-sm font-bold tabular-nums text-neutral-900">{formatTime(row.scheduled_for)}</span>
      <div className="min-w-0 flex-1">
        <p className="truncate text-sm font-semibold text-neutral-900">{row.customers?.full_name}</p>
        <p className="truncate text-xs text-neutral-500">{vehicleLabel(row.vehicles)} · {(row.appointment_services ?? []).map((s) => s.services?.name).filter(Boolean).join(', ')}</p>
      </div>
      <StatusBadge status={row.status} label={STATUS_LABELS[row.status]} />
    </button>
  );
}

// ==================== Month ====================

function MonthView({
  anchor, byDay, onSelect,
}: {
  anchor: Date;
  byDay: Map<string, StaffAppointmentRow[]>;
  onSelect: (r: StaffAppointmentRow) => void;
}) {
  const cells = useMemo(() => {
    const first = new Date(anchor);
    first.setDate(1);
    const startDow = (first.getDay() + 6) % 7; // Monday-first grid
    const start = new Date(first);
    start.setDate(first.getDate() - startDow);
    const out: Date[] = [];
    for (let i = 0; i < 42; i++) {
      out.push(new Date(start));
      start.setDate(start.getDate() + 1);
    }
    return out;
  }, [anchor]);

  const dowLabels = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  const todayKey = new Date().toLocaleDateString('en-CA');

  return (
    <div className="card overflow-hidden">
      <div className="grid grid-cols-7 border-b border-neutral-100 bg-neutral-50">
        {dowLabels.map((d) => (
          <div key={d} className="px-2 py-2 text-center text-[11px] font-semibold uppercase tracking-wide text-neutral-500">{d}</div>
        ))}
      </div>
      <div className="grid grid-cols-7">
        {cells.map((d, i) => {
          const key = d.toLocaleDateString('en-CA');
          const list = byDay.get(key) ?? [];
          const inMonth = d.getMonth() === anchor.getMonth();
          const isToday = key === todayKey;
          return (
            <button
              key={i}
              onClick={() => list.length > 0 && onSelect(list[0])}
              className={`min-h-[72px] border-b border-r border-neutral-100 p-1.5 text-left align-top transition sm:min-h-[88px] ${inMonth ? 'bg-white' : 'bg-neutral-50/60'} ${list.length > 0 ? 'hover:bg-red-50/50 cursor-pointer' : 'cursor-default'}`}
            >
              <span className={`inline-flex h-5 w-5 items-center justify-center rounded-full text-[11px] font-semibold ${isToday ? 'bg-red-600 text-white' : inMonth ? 'text-neutral-700' : 'text-neutral-400'}`}>
                {d.getDate()}
              </span>
              <div className="mt-1 space-y-0.5">
                {list.slice(0, 2).map((r) => (
                  <span key={r.id} className={`block truncate rounded px-1 py-0.5 text-[10px] font-medium ${STATUS_STYLES[r.status]}`}>
                    {formatTime(r.scheduled_for)} {r.customers?.full_name?.split(' ')[0]}
                  </span>
                ))}
                {list.length > 2 && (
                  <span className="block px-1 text-[10px] font-semibold text-neutral-500">+{list.length - 2} more</span>
                )}
              </div>
            </button>
          );
        })}
      </div>
    </div>
  );
}

// ==================== Shared ====================

function AppointmentCard({ row, onSelect, showDate = true }: { row: StaffAppointmentRow; onSelect: (r: StaffAppointmentRow) => void; showDate?: boolean }) {
  return (
    <button onClick={() => onSelect(row)} className="card w-full p-4 text-left transition hover:border-neutral-300">
      <div className="flex items-start justify-between gap-3">
        <div className="flex items-start gap-3">
          <div className="flex h-10 w-10 shrink-0 items-center justify-center rounded-xl bg-neutral-900 text-white">
            <Clock className="h-5 w-5" />
          </div>
          <div>
            <p className="text-sm font-bold text-neutral-900">
              {formatTime(row.scheduled_for)}
              {showDate && <span className="ml-2 text-xs font-medium text-neutral-500">{formatDateLong(row.scheduled_for)}</span>}
            </p>
            <p className="text-sm font-medium text-neutral-700">{row.customers?.full_name}</p>
            <p className="text-xs text-neutral-500">{vehicleLabel(row.vehicles)}</p>
            <p className="mt-1 text-xs text-neutral-600">
              {(row.appointment_services ?? []).map((s) => s.services?.name).filter(Boolean).join(', ')}
              {row.drop_off ? ' · Drop off' : ' · Wait'}
            </p>
          </div>
        </div>
        <div className="flex flex-col items-end gap-1.5">
          <StatusBadge status={row.status} label={STATUS_LABELS[row.status]} />
          <span className="chip bg-neutral-100 text-neutral-600">{row.source === 'online' ? 'Online' : 'Staff'}</span>
        </div>
      </div>
    </button>
  );
}

function EmptyDay({ isToday }: { isToday: boolean }) {
  return (
    <div className="card flex flex-col items-center justify-center gap-1 p-10 text-center">
      <CalendarDays className="h-8 w-8 text-neutral-300" />
      <p className="text-sm font-semibold text-neutral-600">{isToday ? 'Nothing booked today' : 'No appointments this day'}</p>
      <p className="text-xs text-neutral-400">Online bookings will appear here automatically.</p>
    </div>
  );
}

// ==================== Detail drawer ====================

const FLOW: AppointmentStatus[] = ['scheduled', 'checked_in', 'in_service', 'completed'];

function AppointmentDrawer({
  row, onClose, onChanged,
}: {
  row: StaffAppointmentRow;
  onClose: () => void;
  onChanged: (updated?: StaffAppointmentRow) => void;
}) {
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);
  const [invoiceAmount, setInvoiceAmount] = useState('');
  const [cancelReason, setCancelReason] = useState('');
  const [showCancel, setShowCancel] = useState(false);

  const active = row.status === 'scheduled' || row.status === 'checked_in' || row.status === 'in_service';

  const setStatus = async (status: AppointmentStatus) => {
    setBusy(true); setError(null);
    try {
      await updateAppointmentStatus(row.id, status);
      onChanged();
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Could not update the appointment.');
    } finally {
      setBusy(false);
    }
  };

  const markNoShow = async () => {
    setBusy(true); setError(null);
    const res = await staffMarkNoShow(row.id);
    setBusy(false);
    if (res.error) { setError(res.error); return; }
    onChanged();
  };

  const cancel = async () => {
    setBusy(true); setError(null);
    const res = await staffCancel(row.id, cancelReason.trim() || null);
    setBusy(false);
    if (res.error) { setError(res.error); return; }
    onChanged();
  };

  const saveInvoice = async () => {
    const amount = parseFloat(invoiceAmount);
    if (!Number.isFinite(amount) || amount < 0) {
      setError('Enter a valid invoice amount.');
      return;
    }
    setBusy(true); setError(null);
    const res = await staffSetInvoice(row.id, amount);
    setBusy(false);
    if (res.error) { setError(res.error); return; }
    setNotice(`Invoice of ${formatMoney(amount)} recorded. Commission was calculated and the appointment marked completed.`);
    onChanged();
  };

  return (
    <div className="fixed inset-0 z-50 flex items-end justify-center bg-neutral-900/50 p-0 sm:items-center sm:p-4" role="dialog" aria-modal="true">
      <div className="max-h-[92vh] w-full max-w-lg overflow-y-auto rounded-t-2xl bg-white shadow-xl sm:rounded-2xl">
        <div className="sticky top-0 flex items-center justify-between border-b border-neutral-100 bg-white px-5 py-4">
          <div>
            <p className="text-xs font-medium uppercase tracking-wide text-neutral-500">{formatTime(row.scheduled_for)}</p>
            <h3 className="text-base font-bold text-neutral-900">{row.customers?.full_name}</h3>
          </div>
          <button onClick={onClose} className="rounded-xl p-2 text-neutral-500 transition hover:bg-neutral-100" aria-label="Close">
            <X className="h-5 w-5" />
          </button>
        </div>

        <div className="space-y-5 p-5">
          <dl className="space-y-2 text-sm">
            <div className="flex items-center gap-2">
              <User className="h-4 w-4 shrink-0 text-neutral-400" />
              <dt className="sr-only">Customer</dt>
              <dd className="font-medium text-neutral-900">{row.customers?.full_name}</dd>
            </div>
            <div className="flex items-center gap-2">
              <Wrench className="h-4 w-4 shrink-0 text-neutral-400" />
              <dt className="sr-only">Vehicle</dt>
              <dd className="text-neutral-700">{vehicleLabel(row.vehicles)}</dd>
            </div>
            <div className="flex items-center gap-2">
              <Clock className="h-4 w-4 shrink-0 text-neutral-400" />
              <dt className="sr-only">Services</dt>
              <dd className="text-neutral-700">
                {(row.appointment_services ?? []).map((s) => s.services?.name).filter(Boolean).join(', ') || 'No services'}
              </dd>
            </div>
          </dl>

          <div className="flex items-center gap-2">
            <StatusBadge status={row.status} label={STATUS_LABELS[row.status]} />
            <span className="chip bg-neutral-100 text-neutral-600">{row.source === 'online' ? 'Booked online' : 'Booked by staff'}</span>
            <span className="chip bg-neutral-100 text-neutral-600">{row.drop_off ? 'Drop off' : 'Waiting'}</span>
          </div>

          {error && <Alert kind="error">{error}</Alert>}
          {notice && <Alert kind="success">{notice}</Alert>}

          {active && (
            <div>
              <p className="mb-2 text-sm font-semibold text-neutral-900">Update status</p>
              <div className="flex flex-wrap gap-2">
                {FLOW.filter((s) => s !== row.status).map((s) => (
                  <button
                    key={s}
                    disabled={busy}
                    onClick={() => setStatus(s)}
                    className={`rounded-xl border px-3.5 py-2 text-sm font-semibold transition disabled:opacity-40 ${
                      s === 'completed'
                        ? 'border-emerald-200 bg-emerald-50 text-emerald-700 hover:bg-emerald-100'
                        : 'border-neutral-200 bg-white text-neutral-700 hover:border-neutral-400'
                    }`}
                  >
                    {STATUS_LABELS[s]}
                  </button>
                ))}
              </div>
            </div>
          )}

          {active && (
            <div className="flex flex-wrap gap-2 border-t border-neutral-100 pt-4">
              <button className="btn-secondary !px-3.5 !py-2 text-xs text-red-700" disabled={busy} onClick={markNoShow}>
                Mark no-show
              </button>
              <button className="btn-secondary !px-3.5 !py-2 text-xs text-red-700" disabled={busy} onClick={() => setShowCancel((s) => !s)}>
                Cancel appointment
              </button>
            </div>
          )}

          {showCancel && active && (
            <div className="space-y-2 rounded-xl border border-neutral-200 p-4">
              <label className="field-label" htmlFor="cancelreason">Internal note (optional)</label>
              <input id="cancelreason" className="field-input" value={cancelReason} onChange={(e) => setCancelReason(e.target.value)} placeholder="e.g. Customer called to cancel" />
              <button className="btn-primary w-full !py-2.5" disabled={busy} onClick={cancel}>Confirm cancellation</button>
            </div>
          )}

          {(row.status === 'completed' || row.status === 'in_service' || row.status === 'checked_in') && (
            <div className="space-y-2 border-t border-neutral-100 pt-4">
              <p className="text-sm font-semibold text-neutral-900">Final invoice</p>
              <p className="text-xs text-neutral-500">Entering an amount marks the appointment completed, records the invoice, and calculates commission.</p>
              <div className="flex gap-2">
                <input
                  className="field-input" type="number" inputMode="decimal" min="0" step="0.01"
                  placeholder="0.00" value={invoiceAmount} onChange={(e) => setInvoiceAmount(e.target.value)}
                />
                <button className="btn-dark shrink-0" disabled={busy || !invoiceAmount} onClick={saveInvoice}>Save</button>
              </div>
            </div>
          )}
        </div>
      </div>
    </div>
  );
}
