-- P0 financial corrections. Accounting records only; no bank transfers.
create table public.finance_adjustments (
  id uuid primary key default gen_random_uuid(), organization_id uuid not null,
  allocation_id uuid not null, kind text not null check(kind in ('reversal','refund')),
  amount_paise bigint not null check(amount_paise>0),
  reason text not null check(length(trim(reason)) between 3 and 500),
  status text not null default 'pending' check(status in ('pending','approved','rejected')),
  requested_by uuid not null references auth.users(id), requested_at timestamptz not null default now(),
  decided_by uuid references auth.users(id), decided_at timestamptz, decision_reason text,
  external_reference text,
  foreign key(organization_id,allocation_id) references public.finance_allocations(organization_id,id),
  check((status='pending' and decided_by is null and decided_at is null) or (status in ('approved','rejected') and decided_by is not null and decided_at is not null and decided_by<>requested_by)),
  check(status<>'approved' or kind<>'refund' or length(trim(coalesce(external_reference,''))) between 3 and 120)
);
create index finance_adjustment_allocation_idx on public.finance_adjustments(organization_id,allocation_id,status);
alter table public.finance_adjustments enable row level security;
revoke all on public.finance_adjustments from anon,authenticated;
grant select on public.finance_adjustments to authenticated;
create policy finance_adjustment_read on public.finance_adjustments for select to authenticated using (
 organization_id=(select public.current_organization_id()) and public.has_org_role(organization_id,array['accounts_officer','finance_head','system_administrator'])
);
create function public.finance_adjustment_guard() returns trigger language plpgsql set search_path=pg_catalog,public as $$
begin
 if tg_op='DELETE' then raise exception 'Adjustment history cannot be deleted'; end if;
 if old.status<>'pending' or new.status not in ('approved','rejected') or
  (new.id,new.organization_id,new.allocation_id,new.kind,new.amount_paise,new.reason,new.requested_by,new.requested_at)
  is distinct from (old.id,old.organization_id,old.allocation_id,old.kind,old.amount_paise,old.reason,old.requested_by,old.requested_at)
 then raise exception 'Adjustment request or decision is immutable'; end if;
 return new;
end $$;
create trigger finance_adjustment_immutable before update or delete on public.finance_adjustments for each row execute function public.finance_adjustment_guard();
revoke all on function public.finance_adjustment_guard() from public,anon,authenticated,service_role;
revoke update,delete,truncate on public.finance_adjustments from service_role;

-- Effective allocations leave the immutable original rows and receipts intact.
create view public.finance_effective_allocations with (security_invoker=true) as
 select a.id,a.organization_id,a.payment_id,a.installment_id,
  (a.amount_paise-coalesce((select sum(j.amount_paise) from public.finance_adjustments j where j.organization_id=a.organization_id and j.allocation_id=a.id and j.status='approved'),0))::bigint as amount_paise
 from public.finance_allocations a;
revoke all on public.finance_effective_allocations from public,anon,authenticated;
grant select on public.finance_effective_allocations to authenticated;

create function public.finance_request_adjustment(p_allocation uuid,p_kind text,p_amount_paise bigint,p_reason text)
returns uuid language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare org uuid:=public.current_organization_id(); a public.finance_allocations%rowtype; available bigint; rid uuid;
begin
 if org is null or not public.has_org_role(org,array['accounts_officer','finance_head']) then raise exception 'Finance role required' using errcode='42501'; end if;
 if p_kind is null or p_kind not in ('reversal','refund') or p_amount_paise is null or p_amount_paise<=0 or length(trim(coalesce(p_reason,''))) not between 3 and 500 then raise exception 'Valid adjustment type, positive amount and reason required'; end if;
 select * into a from public.finance_allocations where organization_id=org and id=p_allocation;
 if not found then raise exception 'Allocation not found'; end if;
 perform 1 from public.finance_payments where organization_id=org and id=a.payment_id for update;
 select a.amount_paise-coalesce(sum(j.amount_paise),0) into available from public.finance_adjustments j where j.organization_id=org and j.allocation_id=a.id and j.status in ('pending','approved');
 if p_amount_paise>available then raise exception 'Adjustment exceeds remaining allocation' using errcode='22023'; end if;
 insert into public.finance_adjustments(organization_id,allocation_id,kind,amount_paise,reason,requested_by)
 values(org,a.id,p_kind,p_amount_paise,trim(p_reason),auth.uid()) returning id into rid;
 insert into public.audit_events(organization_id,actor_id,action,object_type,object_id,after_json,request_id)
 values(org,auth.uid(),'finance.adjustment_requested','finance_adjustment',rid,jsonb_build_object('kind',p_kind,'amount_paise',p_amount_paise),gen_random_uuid()::text);
 return rid;
end $$;

create function public.finance_decide_adjustment(p_adjustment uuid,p_approve boolean,p_reason text,p_external_reference text default null)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare org uuid:=public.current_organization_id(); j public.finance_adjustments%rowtype; a public.finance_allocations%rowtype; p public.finance_payments%rowtype;
 available bigint; effective bigint; refunded bigint; next_status text; app uuid; first_balance bigint;
begin
 if org is null or not public.has_org_role(org,array['finance_head']) then raise exception 'Finance head role required' using errcode='42501'; end if;
 if p_approve is null or length(trim(coalesce(p_reason,''))) not between 3 and 500 then raise exception 'Decision reason required'; end if;
 select * into j from public.finance_adjustments where organization_id=org and id=p_adjustment for update;
 if not found or j.status<>'pending' then raise exception 'Pending adjustment required'; end if;
 if j.requested_by=auth.uid() then raise exception 'Requester cannot approve or reject own adjustment' using errcode='42501'; end if;
 select * into a from public.finance_allocations where organization_id=org and id=j.allocation_id;
 select * into p from public.finance_payments where organization_id=org and id=a.payment_id for update;
 perform 1 from public.admission_fee_installments where organization_id=org and id=a.installment_id for update;
 if p_approve then
  select amount_paise into available from public.finance_effective_allocations where organization_id=org and id=a.id;
  if available is null or j.amount_paise>available then raise exception 'Adjustment exceeds remaining allocation' using errcode='22023'; end if;
  if j.kind='refund' and length(trim(coalesce(p_external_reference,''))) not between 3 and 120 then raise exception 'Recorded refund reference required; this application does not send money'; end if;
 end if;
 update public.finance_adjustments set status=case when p_approve then 'approved' else 'rejected' end,decided_by=auth.uid(),decided_at=now(),decision_reason=trim(p_reason),
  external_reference=case when p_approve and j.kind='refund' then trim(p_external_reference) else null end where id=j.id;
 if p_approve then
  select coalesce(sum(amount_paise),0) into effective from public.finance_effective_allocations where organization_id=org and payment_id=p.id;
  select coalesce(sum(k.amount_paise),0) into refunded from public.finance_adjustments k join public.finance_allocations f on f.id=k.allocation_id and f.organization_id=k.organization_id where k.organization_id=org and f.payment_id=p.id and k.status='approved' and k.kind='refund';
  next_status:=case when effective+refunded=p.amount_paise then 'matched' when effective+refunded=0 then 'unmatched' else 'partial' end;
  update public.finance_payments set status=next_status,last_candidates=null where id=p.id;
  select fp.application_id into app from public.admission_fee_installments i join public.admission_fee_plans fp on fp.id=i.fee_plan_id and fp.organization_id=i.organization_id where i.organization_id=org and i.id=a.installment_id;
  select i.amount_paise-coalesce((select sum(e.amount_paise) from public.finance_effective_allocations e where e.organization_id=org and e.installment_id=i.id),0)::bigint into first_balance
    from public.admission_fee_installments i join public.admission_fee_plans fp on fp.id=i.fee_plan_id and fp.organization_id=i.organization_id
    where i.organization_id=org and fp.application_id=app and i.installment_no=1;
  if first_balance>0 and exists(select 1 from public.admission_applications where organization_id=org and id=app and status='enrolled') then
    insert into public.audit_events(organization_id,actor_id,action,object_type,object_id,after_json,request_id)
    values(org,auth.uid(),'finance.enrollment_review_required','admission_application',app,jsonb_build_object('first_installment_outstanding_paise',first_balance),gen_random_uuid()::text);
  end if;
 end if;
 insert into public.audit_events(organization_id,actor_id,action,object_type,object_id,after_json,request_id)
 values(org,auth.uid(),case when p_approve then 'finance.adjustment_approved' else 'finance.adjustment_rejected' end,'finance_adjustment',j.id,jsonb_build_object('kind',j.kind,'amount_paise',j.amount_paise),gen_random_uuid()::text);
 return jsonb_build_object('status',case when p_approve then 'approved' else 'rejected' end,'payment_status',next_status);
end $$;
revoke all on function public.finance_request_adjustment(uuid,text,bigint,text),public.finance_decide_adjustment(uuid,boolean,text,text) from public,anon,service_role;
grant execute on function public.finance_request_adjustment(uuid,text,bigint,text),public.finance_decide_adjustment(uuid,boolean,text,text) to authenticated;

CREATE OR REPLACE FUNCTION public.finance_allocate_internal(p_payment uuid, p_items jsonb, p_method text, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'auth'
AS $function$
declare org uuid:=public.current_organization_id(); p public.finance_payments%rowtype; item record; installment public.admission_fee_installments%rowtype;
 paid bigint; used bigint; requested bigint; allocation uuid; apps uuid[]:='{}'; aid uuid; enrolled integer:=0; next_status text; cnt integer;
begin
 if org is null or not public.has_org_role(org,array['accounts_officer','finance_head']) then raise exception 'Finance role required' using errcode='42501'; end if;
 if jsonb_typeof(p_items) is distinct from 'array' or jsonb_array_length(p_items) not between 1 and 50 then raise exception 'One to 50 allocations required'; end if;
 if length(trim(coalesce(p_reason,''))) not between 3 and 500 then raise exception 'Review reason required'; end if;
 select * into p from public.finance_payments where organization_id=org and id=p_payment for update;
 if not found or p.direction<>'credit' or p.status not in ('unmatched','partial') then raise exception 'Unmatched or partial credit required'; end if;
 select count(distinct x.installment_id),coalesce(sum(x.amount_paise),0) into cnt,requested from jsonb_to_recordset(p_items) x(installment_id uuid,amount_paise bigint);
 if cnt<>jsonb_array_length(p_items) or exists(select 1 from jsonb_to_recordset(p_items) x(installment_id uuid,amount_paise bigint) where x.installment_id is null or x.amount_paise is null or x.amount_paise<=0) then raise exception 'Invalid or duplicate allocation item'; end if;
 select coalesce(sum(amount_paise),0) into used from public.finance_effective_allocations where organization_id=org and payment_id=p.id;
 select used+coalesce(sum(j.amount_paise),0) into used from public.finance_adjustments j join public.finance_allocations f on f.id=j.allocation_id and f.organization_id=j.organization_id where j.organization_id=org and f.payment_id=p.id and j.status='approved' and j.kind='refund';
 if requested>p.amount_paise-used then raise exception 'OVER_ALLOCATED: payment limit exceeded' using errcode='22023'; end if;
 -- Acquire installment locks in a consistent order.
 for item in select * from jsonb_to_recordset(p_items) x(installment_id uuid,amount_paise bigint) order by installment_id loop
  select * into installment from public.admission_fee_installments where organization_id=org and id=item.installment_id for update;
  if not found then raise exception 'Installment unavailable'; end if;
  select a.id into aid from public.admission_fee_plans fp join public.admission_applications a on a.organization_id=fp.organization_id and a.id=fp.application_id
  where fp.organization_id=org and fp.id=installment.fee_plan_id and a.status in ('accepted','enrolled') for update of a;
  if not found then raise exception 'Applicant has not accepted an offer'; end if;
  select coalesce(sum(amount_paise),0) into paid from public.finance_effective_allocations where organization_id=org and installment_id=installment.id;
  if item.amount_paise>installment.amount_paise-paid then raise exception 'OVER_ALLOCATED: installment balance exceeded' using errcode='22023'; end if;
  insert into public.finance_allocations(organization_id,payment_id,installment_id,amount_paise,method,reason,allocated_by)
   values(org,p.id,installment.id,item.amount_paise,p_method,trim(p_reason),auth.uid()) returning id into allocation;
  insert into public.finance_receipts(organization_id,allocation_id) values(org,allocation);
  apps:=array_append(apps,aid);
 end loop;
 next_status:=case when requested+used=p.amount_paise then 'matched' else 'partial' end;
 update public.finance_payments set status=next_status where id=p.id;
 for aid in select distinct x from unnest(apps) x order by x loop
  if public.finance_try_enroll(aid) then enrolled:=enrolled+1; end if;
 end loop;
 insert into public.audit_events(organization_id,actor_id,action,object_type,object_id,after_json,request_id)
 values(org,auth.uid(),'finance.allocated','finance_payment',p.id,jsonb_build_object('amount_paise',requested,'method',p_method,'enrollments',enrolled),gen_random_uuid()::text);
 return jsonb_build_object('status',next_status,'allocated_paise',requested,'unallocated_paise',p.amount_paise-requested-used,'enrollments',enrolled);
end $function$;

CREATE OR REPLACE FUNCTION public.finance_candidates(p_payment uuid)
 RETURNS TABLE(installment_id uuid, application_id uuid, application_number text, applicant_name text, installment_no smallint, due_on date, open_paise bigint, total_due_paise bigint, score integer, signals jsonb)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'auth'
AS $function$
declare org uuid:=public.current_organization_id(); payment public.finance_payments%rowtype;
begin
 if org is null or not public.has_org_role(org,array['accounts_officer','finance_head']) then raise exception 'Finance role required' using errcode='42501'; end if;
 select * into payment from public.finance_payments p where p.organization_id=org and p.id=p_payment and p.direction='credit';
 if not found then raise exception 'Payment not found'; end if;
 return query
 with balances as (
  select i.id,i.fee_plan_id,i.installment_no,i.due_on,i.amount_paise-coalesce((select sum(f.amount_paise) from public.finance_effective_allocations f where f.organization_id=org and f.installment_id=i.id),0)::bigint as outstanding
  from public.admission_fee_installments i where i.organization_id=org
 ), pending as (
  select b.*,sum(b.outstanding) over(partition by b.fee_plan_id)::bigint as total_due,row_number() over(partition by b.fee_plan_id order by b.due_on,b.installment_no) as rn
  from balances b where b.outstanding>0
 ), ranked as (
  select b.id,a.id as app_id,a.application_number as app_number,a.applicant_name as applicant,b.installment_no,b.due_on,b.outstanding,b.total_due,
  public.finance_score(payment.amount_paise,b.outstanding,b.total_due,
   (upper(payment.narration) ~ ('(^|[^A-Z0-9-])'||a.application_number||'($|[^A-Z0-9-])')) or
   exists(select 1 from public.student_enrollments e where e.organization_id=org and e.application_id=a.id and position(upper(e.enrollment_number) in upper(payment.narration))>0),
   greatest(public.finance_name_similarity(payment.narration,a.applicant_name),public.finance_name_similarity(payment.narration,a.declared_payer_name)),
   payment.value_date-b.due_on) as detail
  from pending b join public.admission_fee_plans f on f.id=b.fee_plan_id and f.organization_id=org
  join public.admission_applications a on a.id=f.application_id and a.organization_id=org
  where b.rn=1 and a.status in ('accepted','enrolled')
 )
 select r.id,r.app_id,r.app_number,r.applicant,r.installment_no,r.due_on,r.outstanding,r.total_due,(r.detail->>'score')::int,r.detail from ranked r
 order by (r.detail->>'score')::int desc,r.due_on,r.id limit 100;
end $function$;

CREATE OR REPLACE FUNCTION public.finance_ledger()
 RETURNS TABLE(application_id uuid, application_number text, applicant_name text, application_status text, installment_id uuid, installment_no smallint, due_on date, amount_paise bigint, paid_paise bigint)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'auth'
AS $function$
declare org uuid:=public.current_organization_id();
begin
 if org is null or not public.has_org_role(org,array['accounts_officer','finance_head']) then raise exception 'Finance role required' using errcode='42501'; end if;
 return query select a.id,a.application_number,a.applicant_name,a.status,i.id,i.installment_no,i.due_on,i.amount_paise,
 coalesce((select sum(f.amount_paise) from public.finance_effective_allocations f where f.organization_id=org and f.installment_id=i.id),0)::bigint
 from public.admission_fee_installments i join public.admission_fee_plans p on p.organization_id=i.organization_id and p.id=i.fee_plan_id join public.admission_applications a on a.organization_id=p.organization_id and a.id=p.application_id
 where a.organization_id=org and a.status in ('accepted','enrolled') order by a.applicant_name,i.installment_no;
end $function$;

CREATE OR REPLACE FUNCTION public.finance_reconcile_payment(p_payment uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'auth'
AS $function$
declare org uuid:=public.current_organization_id(); p public.finance_payments%rowtype; ranked jsonb; best jsonb; second jsonb;
begin
 if org is null or not public.has_org_role(org,array['accounts_officer','finance_head']) then raise exception 'Finance role required' using errcode='42501'; end if;
 select * into p from public.finance_payments where organization_id=org and id=p_payment for update;
 if not found or p.status<>'unmatched' or p.direction<>'credit' then raise exception 'Unmatched credit required'; end if;
 select coalesce(jsonb_agg(to_jsonb(c) order by c.score desc,c.due_on,c.installment_id),'[]'::jsonb) into ranked from public.finance_candidates(p.id) c;
 update public.finance_payments set scoring_version='rules-v1',last_candidates=ranked where id=p.id;
 best:=ranked->0; second:=ranked->1;
 if exists(select 1 from public.finance_adjustments j join public.finance_allocations f on f.id=j.allocation_id and f.organization_id=j.organization_id where j.organization_id=org and f.payment_id=p.id and j.status='approved') then return jsonb_build_object('status','unmatched','candidates',jsonb_array_length(ranked),'manual_only',true); end if;
 -- Exact installment plus reference is required even when score threshold is met.
 if best is not null and (best->>'score')::int>=90 and (second is null or (best->>'score')::int-(second->>'score')::int>15)
  and (best->>'open_paise')::bigint=p.amount_paise and (best->'signals'->>'reference')::int=30 then
  return public.finance_allocate_internal(p.id,jsonb_build_array(jsonb_build_object('installment_id',best->>'installment_id','amount_paise',p.amount_paise)),'automatic','rules-v1: exact balance, reference found, clear score margin');
 end if;
 return jsonb_build_object('status','unmatched','candidates',jsonb_array_length(ranked));
end $function$;

CREATE OR REPLACE FUNCTION public.finance_try_enroll(p_application uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'auth'
AS $function$
declare org uuid:=public.current_organization_id(); a public.admission_applications%rowtype; h public.admission_seat_holds%rowtype; first_due bigint; first_paid bigint; eid uuid;
begin
 select * into a from public.admission_applications where organization_id=org and id=p_application for update;
 if not found or a.status<>'accepted' then return false; end if;
 select i.amount_paise,coalesce((select sum(f.amount_paise) from public.finance_effective_allocations f where f.organization_id=org and f.installment_id=i.id),0)::bigint into first_due,first_paid
 from public.admission_fee_installments i join public.admission_fee_plans p on p.organization_id=i.organization_id and p.id=i.fee_plan_id
 where p.organization_id=org and p.application_id=a.id and i.installment_no=1;
 if not found or first_paid<first_due then return false; end if;
 select * into h from public.admission_seat_holds where organization_id=org and application_id=a.id for update;
 if not found or h.status<>'accepted' or h.reply_by<=now() then return false; end if;
 perform 1 from public.sections where organization_id=org and id=h.section_id for update;
 if not found then return false; end if;
 insert into public.student_enrollments(organization_id,application_id,section_id,enrolled_by) values(org,a.id,h.section_id,auth.uid()) returning id into eid;
 update public.admission_seat_holds set status='converted' where id=h.id;
 update public.admission_applications set status='enrolled',updated_by=auth.uid() where id=a.id;
 insert into public.audit_events(organization_id,actor_id,action,object_type,object_id,after_json,request_id)
 values(org,auth.uid(),'admission.enrolled','admission_application',a.id,jsonb_build_object('enrollment_id',eid,'trigger','first_installment_paid'),gen_random_uuid()::text);
 return true;
end $function$;
