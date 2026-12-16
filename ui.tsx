import type { ReactNode } from 'react';
import { Wrench } from 'lucide-react';

export function Logo({ light = false }: { light?: boolean }) {
  return (
    <div className="flex items-center gap-2.5">
      <div className="flex h-9 w-9 items-center justify-center rounded-xl bg-red-600 shadow-sm">
        <Wrench className="h-5 w-5 text-white" strokeWidth={2.5} />
      </div>
      <div className="leading-tight">
        <p className={`text-sm font-bold ${light ? 'text-white' : 'text-neutral-900'}`}>Quality Car Care</p>
        <p className={`text-[11px] font-medium ${light ? 'text-neutral-400' : 'text-neutral-500'}`}>
          Since 1993 · Online Scheduling
        </p>
      </div>
    </div>
  );
}

export function Spinner({ className = 'h-5 w-5' }: { className?: string }) {
  return (
    <svg className={`animate-spin ${className}`} viewBox="0 0 24 24" fill="none" aria-label="Loading">
      <circle className="opacity-25" cx="12" cy="12" r="10" stroke="currentColor" strokeWidth="4" />
      <path className="opacity-75" fill="currentColor" d="M4 12a8 8 0 018-8v4a4 4 0 00-4 4H4z" />
    </svg>
  );
}

export function Alert({ kind, children }: { kind: 'error' | 'info' | 'success'; children: ReactNode }) {
  const styles = {
    error: 'bg-red-50 text-red-800 border-red-200',
    info: 'bg-blue-50 text-blue-800 border-blue-200',
    success: 'bg-emerald-50 text-emerald-800 border-emerald-200',
  }[kind];
  return (
    <div className={`rounded-xl border px-4 py-3 text-sm font-medium ${styles}`} role="alert">
      {children}
    </div>
  );
}

export function StatusBadge({ status, label }: { status: string; label: string }) {
  const styles: Record<string, string> = {
    scheduled: 'bg-blue-50 text-blue-700 ring-blue-600/20',
    checked_in: 'bg-amber-50 text-amber-700 ring-amber-600/20',
    in_service: 'bg-violet-50 text-violet-700 ring-violet-600/20',
    completed: 'bg-emerald-50 text-emerald-700 ring-emerald-600/20',
    canceled: 'bg-neutral-100 text-neutral-500 ring-neutral-500/20',
    no_show: 'bg-red-50 text-red-700 ring-red-600/20',
  };
  return (
    <span className={`chip ring-1 ring-inset ${styles[status] ?? 'bg-neutral-100 text-neutral-600'}`}>{label}</span>
  );
}

export function EmptyState({ icon, title, hint }: { icon?: ReactNode; title: string; hint?: string }) {
  return (
    <div className="flex flex-col items-center justify-center gap-2 rounded-2xl border border-dashed border-neutral-300 bg-white px-6 py-12 text-center">
      {icon && <div className="text-neutral-300">{icon}</div>}
      <p className="text-sm font-semibold text-neutral-700">{title}</p>
      {hint && <p className="max-w-xs text-xs text-neutral-500">{hint}</p>}
    </div>
  );
}

export function StatCard({ label, value, sub, tone = 'default' }: { label: string; value: string; sub?: string; tone?: 'default' | 'red' | 'green' | 'amber' }) {
  const tones = {
    default: 'text-neutral-900',
    red: 'text-red-600',
    green: 'text-emerald-600',
    amber: 'text-amber-600',
  };
  return (
    <div className="card p-4">
      <p className="text-xs font-medium uppercase tracking-wide text-neutral-500">{label}</p>
      <p className={`mt-1 text-2xl font-bold tabular-nums ${tones[tone]}`}>{value}</p>
      {sub && <p className="mt-0.5 text-xs text-neutral-500">{sub}</p>}
    </div>
  );
}
