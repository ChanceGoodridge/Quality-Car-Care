# Project memory

## Product intent & audience

- Quality Car Care Online Scheduling — booking website + advisor dashboard for an auto repair shop (est. 1993), built with Vite + React on a Supabase backend.
- Two audiences: customers (QR-code access, no password/app) and shop staff/advisors (secure dashboard at `#staff`).
- MVP priority: functional booking + calendar + attribution over decorative mockups.

## Brand personality & voice

- Professional, trustworthy, customer-friendly; messaging is honest about system limits (e.g., notifications shown as previews when SMS isn't configured).

## Visual design & UX direction

- Clean, modern automotive aesthetic: dark charcoal, white, red accents.
- Mobile-first (iPhone) and desktop responsive; progressive web app.
- Customer flow is a guided multi-step booking: name/phone → verification → vehicles → services → wait/drop-off → date/time slot picker → confirmation with saveable code.
- Advisor UI patterns: tappable rows/cards opening a detail drawer; color-coded status pills; "Today" shortcuts; Monday-first month grid with overflow counts.

## Decisions, constraints & rationale

- Stack: Vite + React + Tailwind + lucide-react; `@/` path alias. Backend is Supabase (Postgres) with row-level security — not mock data.
- Schema live: customers, vehicles, services (the 5 requested, pre-seeded), appointments, appointment history, cancellation logs, no-show records, invoices, commissions, staff accounts, shop hours/holidays/blocked times, notification log.
- Security model: customer identity verified via 6-digit phone code; appointment access via confirmation code + phone; customer data never revealed by name/phone alone. Staff auth: first signup auto-becomes active admin, later signups inactive until approved.
- Booking engine runs server-side: 15-minute slots, one vehicle per interval, double-booking rejected, bookings up to 30 days out, all times stored as shop wall-clock time. Availability tested (7:30–17:30, 41 slots). Reschedule releases old slot, preserves history, logs timestamps; cancel enforces 24-hour rule ("call the shop" within 24h).
- Cancellation flows never force customers to answer questions.
- Notifications: stored as previews in a notification log; SMS delivery intentionally not functional until credentials are configured — UI states this clearly. Consent/opt-out fields included in architecture.
- Advisor calendar (built, typecheck + production build pass): day view (full appointment details, prev/next day nav), week view (7 day cards with counts), month view (status pills, overflow counts, today circled). Appointment drawer handles workflow transitions (Scheduled → Checked In → In Service → Completed), invoice entry with auto-commission calc, no-show marking, and cancellation with optional internal note. Status changes write to appointment history and trigger immediate calendar reload.
- End-to-end engine tests passed; test data cleaned up.

## Open questions & assumptions

- Remaining to build: customer/vehicle lookup screens, cancellation/no-show dashboards with notes and follow-up status, revenue attribution + commission dashboards, shop-hours/holiday/blocked-time settings UI, manual appointment creation/editing.
- SMS provider credentials not yet configured; notification previews are the interim behavior.
- Invoices/commissions will be manually entered by staff (no POS integration assumed).
- Deployment plan: publish via Bolt, QR code points at published URL; staff route is `#staff`.