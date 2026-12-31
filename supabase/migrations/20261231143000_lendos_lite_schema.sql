-- LendOS Lite production schema + scoped customer RPCs
-- Core tables: public.customers, public.loans, public.transactions

create table if not exists public.customers (
  id uuid primary key default gen_random_uuid(),
  name text not null check (length(trim(name)) > 0),
  phone text,
  whatsapp_phone text,
  address text,
  notes text,
  whatsapp_consent_at timestamptz,
  sms_consent_at timestamptz,
  consent_revoked_at timestamptz,
  archived_at timestamptz,
  revision bigint not null default 0 check (revision >= 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.loans (
  id uuid primary key default gen_random_uuid(),
  customer_id uuid not null references public.customers(id),
  loan_number text not null unique,
  original_principal_paise bigint not null check (original_principal_paise > 0),
  loan_date date not null,
  due_anchor_day smallint not null check (due_anchor_day between 1 and 31),
  first_due_date date not null check (first_due_date > loan_date),
  maturity_date date,
  rate_percent numeric(14, 8) not null check (rate_percent >= 0),
  rate_period text not null check (rate_period in ('monthly', 'annual')),
  repayment_type text not null check (
    repayment_type in ('interest_only', 'fixed_principal', 'reducing_emi', 'flat_installment')
  ),
  interest_method text not null check (interest_method in ('reducing', 'flat')),
  reduction_policy text not null check (reduction_policy in ('immediate', 'next_cycle', 'flat')),
  day_basis text not null check (day_basis in ('actual_cycle', 'fixed_30')),
  installment_paise bigint check (installment_paise > 0),
  overdue_policy text not null default 'carry' check (
    overdue_policy in ('carry', 'manual_review', 'approved_fee')
  ),
  grace_days integer not null default 0 check (grace_days >= 0),
  base_terms jsonb not null default '{}' check (jsonb_typeof(base_terms) = 'object'),
  status text not null default 'draft' check (
    status in ('draft', 'active', 'closed', 'written_off')
  ),
  closed_on date,
  revision bigint not null default 0 check (revision >= 0),
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (maturity_date is null or maturity_date >= first_due_date),
  check ((interest_method = 'flat') = (reduction_policy = 'flat')),
  check ((status in ('closed', 'written_off')) = (closed_on is not null)),
  check (closed_on is null or closed_on >= loan_date)
);

-- All typed terms above are ORIGINAL terms and immutable after activation.
-- TERMS_CHANGED events contain approved full term snapshots + effective date.
create table if not exists public.transactions (
  id uuid primary key default gen_random_uuid(),
  event_seq bigint generated always as identity unique,
  operation_id uuid not null,
  line_no integer not null check (line_no >= 1),
  request_hash text not null check (length(request_hash) = 64),
  group_id uuid not null,
  loan_id uuid references public.loans(id),
  event_type text not null check (
    event_type in (
      'LOAN_DISBURSED', 'PAYMENT_RECEIVED', 'INTEREST_WAIVER', 'FEE_POSTED',
      'ADVANCE_APPLIED', 'REFUND', 'CAPITAL_ADDED', 'CAPITAL_WITHDRAWN', 'EXPENSE',
      'ACCOUNT_TRANSFER', 'TERMS_CHANGED', 'PAYMENT_REVERSAL', 'LOAN_CLOSED',
      'OPENING_BALANCE', 'ACCRUAL_ADJUSTMENT', 'PRINCIPAL_WRITE_OFF', 'PROMISE_TO_PAY'
    )
  ),
  effective_date date not null,
  amount_paise bigint not null default 0 check (amount_paise >= 0),
  principal_paise bigint not null default 0 check (principal_paise >= 0),
  interest_paise bigint not null default 0 check (interest_paise >= 0),
  fee_paise bigint not null default 0 check (fee_paise >= 0),
  advance_paise bigint not null default 0 check (advance_paise >= 0),
  payment_mode text check (payment_mode in ('cash', 'upi', 'bank')),
  payment_reference text,
  related_transaction_id uuid references public.transactions(id),
  event_details jsonb not null default '{}' check (jsonb_typeof(event_details) = 'object'),
  notes text,
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(),
  unique (operation_id, line_no),
  check (
    event_type <> 'PAYMENT_RECEIVED'
    or (
      amount_paise > 0
      and loan_id is not null
      and payment_mode is not null
      and amount_paise = principal_paise + interest_paise + fee_paise + advance_paise
    )
  ),
  check (
    event_type not in (
      'LOAN_DISBURSED', 'INTEREST_WAIVER', 'FEE_POSTED',
      'ADVANCE_APPLIED', 'TERMS_CHANGED', 'LOAN_CLOSED', 'ACCRUAL_ADJUSTMENT',
      'PRINCIPAL_WRITE_OFF', 'PROMISE_TO_PAY'
    )
    or loan_id is not null
  ),
  check (
    event_type not in ('CAPITAL_ADDED', 'CAPITAL_WITHDRAWN', 'EXPENSE', 'ACCOUNT_TRANSFER')
    or loan_id is null
  ),
  check (event_type <> 'PAYMENT_REVERSAL' or related_transaction_id is not null)
);

create unique index if not exists one_reversal_per_event
  on public.transactions(related_transaction_id)
  where event_type = 'PAYMENT_REVERSAL';

create index if not exists customers_name_idx on public.customers(lower(name));
create index if not exists customers_phone_idx on public.customers(phone);
create index if not exists loans_customer_idx on public.loans(customer_id, status);
create index if not exists txn_loan_date_idx on public.transactions(loan_id, effective_date, event_seq);
create index if not exists txn_date_idx on public.transactions(effective_date, event_seq);
create index if not exists txn_group_idx on public.transactions(group_id);
create index if not exists txn_reference_idx on public.transactions(payment_reference)
  where payment_reference is not null;

-- Fixed allowlist avoids an additional app membership table. Placeholder values
-- fail closed until real Owner/Admin Auth user UUIDs are configured.
create schema if not exists lendos_private;
revoke all on schema lendos_private from public;
grant usage on schema lendos_private to authenticated;

create or replace function lendos_private.is_lendos_user()
returns boolean
language sql
stable
set search_path = ''
as $$
  select coalesce(
    auth.uid() in (
      '00000000-0000-0000-0000-000000000001'::uuid, -- REPLACE: Owner Auth UUID
      '00000000-0000-0000-0000-000000000002'::uuid  -- REPLACE: Admin Auth UUID
    ),
    false
  );
$$;

revoke all on function lendos_private.is_lendos_user() from public;
grant execute on function lendos_private.is_lendos_user() to authenticated;

alter table public.customers enable row level security;
alter table public.loans enable row level security;
alter table public.transactions enable row level security;

revoke all on public.customers, public.loans, public.transactions from public, anon, authenticated;
grant select on public.customers, public.loans, public.transactions to authenticated;

drop policy if exists customers_read on public.customers;
create policy customers_read
  on public.customers
  for select
  to authenticated
  using (lendos_private.is_lendos_user());

drop policy if exists loans_read on public.loans;
create policy loans_read
  on public.loans
  for select
  to authenticated
  using (lendos_private.is_lendos_user());

drop policy if exists transactions_read on public.transactions;
create policy transactions_read
  on public.transactions
  for select
  to authenticated
  using (lendos_private.is_lendos_user());

-- Scoped customer RPCs (no direct client table INSERT/UPDATE/DELETE)
create or replace function public.create_customer(
  p_name text,
  p_phone text default null,
  p_whatsapp_phone text default null,
  p_address text default null,
  p_notes text default null
)
returns public.customers
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_row public.customers;
begin
  if not lendos_private.is_lendos_user() then
    raise exception 'Unauthorized operator' using errcode = '42501';
  end if;

  insert into public.customers (name, phone, whatsapp_phone, address, notes)
  values (trim(p_name), nullif(trim(p_phone), ''), nullif(trim(p_whatsapp_phone), ''), nullif(trim(p_address), ''), nullif(trim(p_notes), ''))
  returning * into v_row;

  return v_row;
end;
$$;

revoke all on function public.create_customer(text, text, text, text, text) from public;
grant execute on function public.create_customer(text, text, text, text, text) to authenticated;

create or replace function public.update_customer(
  p_id uuid,
  p_expected_revision bigint,
  p_name text,
  p_phone text default null,
  p_whatsapp_phone text default null,
  p_address text default null,
  p_notes text default null
)
returns public.customers
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_row public.customers;
begin
  if not lendos_private.is_lendos_user() then
    raise exception 'Unauthorized operator' using errcode = '42501';
  end if;

  update public.customers
  set
    name = trim(p_name),
    phone = nullif(trim(p_phone), ''),
    whatsapp_phone = nullif(trim(p_whatsapp_phone), ''),
    address = nullif(trim(p_address), ''),
    notes = nullif(trim(p_notes), ''),
    revision = revision + 1,
    updated_at = now()
  where id = p_id
    and revision = p_expected_revision
  returning * into v_row;

  if v_row.id is null then
    raise exception 'Customer not found or stale revision' using errcode = '40001';
  end if;

  return v_row;
end;
$$;

revoke all on function public.update_customer(uuid, bigint, text, text, text, text, text) from public;
grant execute on function public.update_customer(uuid, bigint, text, text, text, text, text) to authenticated;

-- Realtime publication for all three core tables
do $$
declare
  t text;
begin
  foreach t in array array['customers', 'loans', 'transactions'] loop
    if not exists (
      select 1
      from pg_catalog.pg_publication_tables
      where pubname = 'supabase_realtime'
        and schemaname = 'public'
        and tablename = t
    ) then
      execute format('alter publication supabase_realtime add table public.%I', t);
    end if;
  end loop;
end $$;
