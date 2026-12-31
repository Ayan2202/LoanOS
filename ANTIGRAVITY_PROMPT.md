# LendOS Lite master prompt
Read README.md and schema.sql. This replaces the previous 28-table plan. Build ONLY a single-business, two-operator Flutter LendOS using Supabase Free Plan and exactly three core app tables: customers, loans, transactions. Supabase Auth and managed system tables are not counted. No Node backend, paid hosting, Vercel, Railway, or separate API server. Use a single Supabase project and separate allowlisted logins. Do not deploy/create projects/change remote databases without explicit approval. Use fake data.

First inspect existing repo, generate a migration/implementation plan, flag conflicts and confirm unapproved financial decisions. Don't create duplicate tables or rewrite existing migrations. Ask before adopting any new database table. Preserve per-loan rates, daily proration, anniversary due dates, interest-only and principal+interest, partial payment, multiple loans, overdue policies and reports.

## Phase 1 foundation
Flutter/Riverpod + Supabase Auth and RLS, project URL/publishable key, responsive Bengali/English/Hindi UI. Use two Auth users; SQL allowlisted UUIDs must be configured by Owner. Third account denied. No secret/service-role key client-side. Apply starter DDL only on approved isolated dev DB. No direct client writes.

## Phase 2 customer, loans and finance
Create scoped customer RPCs; loan preview/create, term amendments via events, exact integer-paise calculations with deterministic daily accrual and obligation IDs, day-count validation. Implement payment preview/record, credit handling, closure, reversal and opening balances as transaction RPCs. Same operation_id reused on retry, canonical hash (server computed, never trust client), per-operation locking, sorted loan row locks and revisions; all grouped rows commit together. Validate every event amount/direction, paid amounts, allocation IDs, pending principal and terms approval. Prevent direct financial UPDATE/DELETE and deny PUBLIC execute on RPCs. Add tests for exact calculations, month-end, leap years, partial payment, independent loans, stale concurrent submissions and reversals. No automatic compounding or unapproved late fees.

## Phase 3 live sync
Subscribe to three tables via Postgres Changes using signed-in JWT. Initial data fetch after subscription, refresh after events, coalesce grouped transaction invalidations, refetch on reconnect/resume. Treat database as authoritative. If optional offline draft cache enabled, use encrypted Drift store, provisional receipts and explicit conflict resolution; do not rely on realtime as durable change log. No online-dependent actions while offline. Test two phones, distinct accounts, unauthorized third account, duplicate and stale payments, lost acknowledgment retry.

## Phase 4 dashboard + reports
Dashboard, customers, loan details, collection screen, dues and calendar, cashbook/capital/expenses, day/week/month/year/FY and custom date reports. Distinguish outstanding principal, unpaid due principal subset, billed interest, unbilled accrual, interest received, advance liability, principal recovered, cash flows and profit. Derive from transactions/terms; no extra tables or fake balances. PDF receipts, CSV/Excel export, manual consent-based WhatsApp/SMS composer, local reminders (not sent/delivered just for opening composer). Add simple mode for mother, large touch targets.

## Phase 5 validation and backups
Implement encrypted consistent backup + restore rehearsal. Validate opening migration, cashbook reconciliation, concurrent writes, receipt totals, local language, authentication and RLS, audit history. Free plan pauses after inactivity; display last sync and unavailable service state. Test before real data; legal/accounting review required. Report actual test results, not assumed success. Stop before any deployment.

For each phase provide files changed, tests actually run, failure/blockers, and next phase request. Never silently change financial rules or disable access safeguards. The SQL is a safe read-only baseline, not complete production mutation logic.
