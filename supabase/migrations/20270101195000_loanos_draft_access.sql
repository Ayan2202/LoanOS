-- Additive migration. Never edits the existing allowlist or posted events.
begin;
create or replace function public.loanos_operator_access() returns boolean
language sql stable security invoker set search_path = ''
as $$ select lendos_private.is_lendos_user(); $$;
revoke all on function public.loanos_operator_access() from public, anon, authenticated;
grant execute on function public.loanos_operator_access() to authenticated;

create or replace function public.loanos_create_loan_draft(
  p_customer_id uuid, p_loan_number text, p_principal_paise bigint,
  p_loan_date date, p_first_due date, p_rate numeric, p_period text,
  p_repayment text, p_method text, p_policy text, p_basis text,
  p_installment_paise bigint default null
) returns uuid language plpgsql security definer set search_path = '' as $$
declare v_id uuid;
begin
  if not lendos_private.is_lendos_user() then
    raise exception 'Unauthorized operator' using errcode = '42501';
  end if;
  if p_customer_id is null or p_loan_number is null or length(trim(p_loan_number)) not between 1 and 100
    or p_principal_paise is null or p_principal_paise <= 0
    or p_loan_date is null or p_first_due is null or p_first_due <= p_loan_date
    or p_rate is null or p_rate < 0 or p_rate >= 1000000 or scale(p_rate) > 8
    or p_period is null or p_repayment is null or p_method is null or p_policy is null or p_basis is null
    or (p_installment_paise is not null and p_installment_paise <= 0) then
    raise exception 'Invalid draft fields' using errcode = '22023';
  end if;
  perform 1 from public.customers where id=p_customer_id and archived_at is null for update;
  if not found then raise exception 'Customer not active' using errcode='22023'; end if;
  insert into public.loans(customer_id, loan_number, original_principal_paise, loan_date, due_anchor_day,
    first_due_date, rate_percent, rate_period, repayment_type, interest_method, reduction_policy, day_basis,
    installment_paise, overdue_policy, base_terms, status, created_by)
  values(p_customer_id, trim(p_loan_number), p_principal_paise, p_loan_date, extract(day from p_loan_date)::smallint,
    p_first_due,p_rate,p_period,p_repayment,p_method,p_policy,p_basis,p_installment_paise,'manual_review',
    '{"terms_approved":false}'::jsonb,'draft',auth.uid()) returning id into v_id;
  return v_id;
end; $$;
revoke all on function public.loanos_create_loan_draft(uuid,text,bigint,date,date,numeric,text,text,text,text,text,bigint) from public,anon,authenticated;
grant execute on function public.loanos_create_loan_draft(uuid,text,bigint,date,date,numeric,text,text,text,text,text,bigint) to authenticated;
commit;
