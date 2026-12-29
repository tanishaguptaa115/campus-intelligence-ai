-- P0 finance: validated statement imports, explainable matching and immutable allocations.
alter table public.admission_applications add column application_number text not null default ('APP-'||to_char(now(),'YYYY')||'-'||upper(replace(gen_random_uuid()::text,'-','')));
alter table public.admission_applications add constraint admission_application_number_unique unique(organization_id,application_number);
alter table public.admission_applications add column declared_payer_name text;
alter table public.admission_fee_installments add constraint admission_installment_tenant_id unique(organization_id,id);

create table public.finance_bank_accounts (
 id uuid primary key default gen_random_uuid(), organization_id uuid not null references public.organizations(id),
 code text not null, label text not null, unique(organization_id,id), unique(organization_id,code)
);
create table public.finance_statement_imports (
 id uuid primary key default gen_random_uuid(), organization_id uuid not null, bank_account_id uuid not null,
 filename text not null check(length(filename) between 1 and 200),
 opening_paise bigint not null, closing_paise bigint not null, credits_paise bigint not null, debits_paise bigint not null,
 row_count integer not null, new_count integer not null default 0, duplicate_count integer not null default 0,
 imported_by uuid not null references auth.users(id), imported_at timestamptz not null default now(),
 unique(organization_id,id), foreign key(organization_id,bank_account_id) references public.finance_bank_accounts(organization_id,id),
 check(opening_paise+credits_paise-debits_paise=closing_paise)
);
create table public.finance_payments (
 id uuid primary key default gen_random_uuid(), organization_id uuid not null, bank_account_id uuid not null, import_id uuid not null,
 value_date date not null, bank_reference text not null check(length(bank_reference) between 1 and 100),
 narration text not null default '' check(length(narration)<=200), direction text not null check(direction in ('credit','debit')),
 amount_paise bigint not null check(amount_paise>0),
 status text not null check(status in ('unmatched','partial','matched','not_fee','debit')),
 created_at timestamptz not null default now(), scoring_version text, last_candidates jsonb,
 unique(organization_id,id), unique(organization_id,bank_account_id,bank_reference),
 foreign key(organization_id,bank_account_id) references public.finance_bank_accounts(organization_id,id),
 foreign key(organization_id,import_id) references public.finance_statement_imports(organization_id,id),
 check((direction='debit')=(status='debit'))
);
create table public.finance_allocations (
 id uuid primary key default gen_random_uuid(), organization_id uuid not null, payment_id uuid not null, installment_id uuid not null,
 amount_paise bigint not null check(amount_paise>0), method text not null check(method in ('automatic','manual')),
 reason text not null, allocated_by uuid not null references auth.users(id), allocated_at timestamptz not null default now(),
 unique(organization_id,id), foreign key(organization_id,payment_id) references public.finance_payments(organization_id,id),
 foreign key(organization_id,installment_id) references public.admission_fee_installments(organization_id,id)
);
create table public.finance_receipts (
 id uuid primary key default gen_random_uuid(), organization_id uuid not null, allocation_id uuid not null,
 receipt_number text not null default ('RCT-'||to_char(now(),'YYYY')||'-'||upper(replace(gen_random_uuid()::text,'-',''))),
 issued_at timestamptz not null default now(), unique(organization_id,allocation_id), unique(organization_id,receipt_number),
 foreign key(organization_id,allocation_id) references public.finance_allocations(organization_id,id)
);
create index finance_payment_queue on public.finance_payments(organization_id,status,value_date);
create index finance_alloc_payment on public.finance_allocations(organization_id,payment_id);
create index finance_alloc_installment on public.finance_allocations(organization_id,installment_id);
do $$
declare t text;
begin
 foreach t in array array['finance_bank_accounts','finance_statement_imports','finance_payments','finance_allocations','finance_receipts'] loop
  execute format('alter table public.%I enable row level security',t);
  execute format('revoke all on public.%I from anon,authenticated',t);
  execute format('grant select on public.%I to authenticated',t);
  execute format('create policy finance_read on public.%I for select to authenticated using(organization_id=(select public.current_organization_id()) and public.has_org_role(organization_id,array[''accounts_officer'',''finance_head'',''system_administrator'']))',t);
 end loop;
end $$;
revoke update,delete,truncate on public.finance_allocations,public.finance_receipts from service_role;
create trigger finance_allocations_append_only before update or delete on public.finance_allocations for each row execute function public.reject_audit_mutation();
create trigger finance_receipts_append_only before update or delete on public.finance_receipts for each row execute function public.reject_audit_mutation();

create function public.finance_name_similarity(p_narration text,p_name text)
returns numeric language plpgsql immutable set search_path=pg_catalog as $$
declare tokens text[]; hay text; n integer; score numeric:=0; idx integer; token text;
begin
 hay:=' '||trim(regexp_replace(upper(coalesce(p_narration,'')),'[^A-Z0-9]+',' ','g'))||' ';
 tokens:=regexp_split_to_array(trim(regexp_replace(upper(coalesce(p_name,'')),'[^A-Z0-9]+',' ','g')),' +');
 n:=coalesce(array_length(tokens,1),0);
 if n=0 or tokens[1]='' then return 0; end if;
 if position(' '||array_to_string(tokens,' ')||' ' in hay)>0 then return 1; end if;
 for idx in 1..n loop
  token:=tokens[idx];
  if length(token)>1 and position(' '||token||' ' in hay)>0 then
   score:=score+case when n=1 then 1 when n=2 and idx=1 then .55 when idx=1 or idx=n then .45 else .10/(n-2) end;
  end if;
 end loop;
 return least(score,1);
end $$;
create function public.finance_score(p_amount bigint,p_open bigint,p_total bigint,p_reference boolean,p_similarity numeric,p_days integer)
returns jsonb language sql immutable set search_path=pg_catalog as $$
 select jsonb_build_object('amount',a,'reference',r,'name',n,'date',d,'score',a+r+n+d)
 from (select case when p_amount=p_open then 40 when p_amount=p_total then 15 else 0 end a,
  case when p_reference then 30 else 0 end r,round(greatest(0,least(1,coalesce(p_similarity,0)))*20)::int n,
  case when abs(p_days)<=7 then 10 else 0 end d) x
$$;

-- Payer name is a declared matching hint, never proof of receipt.
create function public.set_admission_payer_name(p_application uuid,p_name text)
returns void language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare org uuid:=public.current_organization_id();
begin
 if org is null or not public.has_org_role(org,array['admissions_officer','registrar']) then raise exception 'Admissions role required' using errcode='42501'; end if;
 if length(trim(coalesce(p_name,''))) not between 2 and 120 then raise exception 'Invalid payer name'; end if;
 update public.admission_applications set declared_payer_name=trim(p_name),updated_by=auth.uid() where organization_id=org and id=p_application and status not in ('enrolled','withdrawn','rejected');
 if not found then raise exception 'Application unavailable'; end if;
 insert into public.audit_events(organization_id,actor_id,action,object_type,object_id,request_id) values(org,auth.uid(),'admission.payer_updated','admission_application',p_application,gen_random_uuid()::text);
end $$;

create function public.finance_candidates(p_payment uuid)
returns table(installment_id uuid,application_id uuid,application_number text,applicant_name text,installment_no smallint,due_on date,open_paise bigint,total_due_paise bigint,score integer,signals jsonb)
language plpgsql stable security definer set search_path=pg_catalog,public,auth as $$
declare org uuid:=public.current_organization_id(); payment public.finance_payments%rowtype;
begin
 if org is null or not public.has_org_role(org,array['accounts_officer','finance_head']) then raise exception 'Finance role required' using errcode='42501'; end if;
 select * into payment from public.finance_payments p where p.organization_id=org and p.id=p_payment and p.direction='credit';
 if not found then raise exception 'Payment not found'; end if;
 return query
 with balances as (
  select i.id,i.fee_plan_id,i.installment_no,i.due_on,i.amount_paise-coalesce((select sum(f.amount_paise) from public.finance_allocations f where f.organization_id=org and f.installment_id=i.id),0)::bigint as outstanding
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
end $$;

-- Internal completion: valid seat hold plus paid first installment, all in same transaction.
create function public.finance_try_enroll(p_application uuid)
returns boolean language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare org uuid:=public.current_organization_id(); a public.admission_applications%rowtype; h public.admission_seat_holds%rowtype; first_due bigint; first_paid bigint; eid uuid;
begin
 select * into a from public.admission_applications where organization_id=org and id=p_application for update;
 if not found or a.status<>'accepted' then return false; end if;
 select i.amount_paise,coalesce((select sum(f.amount_paise) from public.finance_allocations f where f.organization_id=org and f.installment_id=i.id),0)::bigint into first_due,first_paid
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
end $$;

-- One transaction for splits, payment and installment limits, receipts and enrollment.
create function public.finance_allocate_internal(p_payment uuid,p_items jsonb,p_method text,p_reason text)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public,auth as $$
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
 select coalesce(sum(amount_paise),0) into used from public.finance_allocations where organization_id=org and payment_id=p.id;
 if requested>p.amount_paise-used then raise exception 'OVER_ALLOCATED: payment limit exceeded' using errcode='22023'; end if;
 -- Acquire installment locks in a consistent order.
 for item in select * from jsonb_to_recordset(p_items) x(installment_id uuid,amount_paise bigint) order by installment_id loop
  select * into installment from public.admission_fee_installments where organization_id=org and id=item.installment_id for update;
  if not found then raise exception 'Installment unavailable'; end if;
  select a.id into aid from public.admission_fee_plans fp join public.admission_applications a on a.organization_id=fp.organization_id and a.id=fp.application_id
  where fp.organization_id=org and fp.id=installment.fee_plan_id and a.status in ('accepted','enrolled') for update of a;
  if not found then raise exception 'Applicant has not accepted an offer'; end if;
  select coalesce(sum(amount_paise),0) into paid from public.finance_allocations where organization_id=org and installment_id=installment.id;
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
end $$;
create function public.finance_allocate(p_payment uuid,p_items jsonb,p_reason text)
returns jsonb language sql security definer set search_path=pg_catalog,public,auth as $$
 select public.finance_allocate_internal(p_payment,p_items,'manual',p_reason)
$$;
create function public.finance_reconcile_payment(p_payment uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare org uuid:=public.current_organization_id(); p public.finance_payments%rowtype; ranked jsonb; best jsonb; second jsonb;
begin
 if org is null or not public.has_org_role(org,array['accounts_officer','finance_head']) then raise exception 'Finance role required' using errcode='42501'; end if;
 select * into p from public.finance_payments where organization_id=org and id=p_payment for update;
 if not found or p.status<>'unmatched' or p.direction<>'credit' then raise exception 'Unmatched credit required'; end if;
 select coalesce(jsonb_agg(to_jsonb(c) order by c.score desc,c.due_on,c.installment_id),'[]'::jsonb) into ranked from public.finance_candidates(p.id) c;
 update public.finance_payments set scoring_version='rules-v1',last_candidates=ranked where id=p.id;
 best:=ranked->0; second:=ranked->1;
 -- Exact installment plus reference is required even when score threshold is met.
 if best is not null and (best->>'score')::int>=90 and (second is null or (best->>'score')::int-(second->>'score')::int>15)
  and (best->>'open_paise')::bigint=p.amount_paise and (best->'signals'->>'reference')::int=30 then
  return public.finance_allocate_internal(p.id,jsonb_build_array(jsonb_build_object('installment_id',best->>'installment_id','amount_paise',p.amount_paise)),'automatic','rules-v1: exact balance, reference found, clear score margin');
 end if;
 return jsonb_build_object('status','unmatched','candidates',jsonb_array_length(ranked));
end $$;
create function public.finance_mark_not_fee(p_payment uuid,p_reason text)
returns void language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare org uuid:=public.current_organization_id();
begin
 if org is null or not public.has_org_role(org,array['accounts_officer','finance_head']) then raise exception 'Finance role required' using errcode='42501'; end if;
 if length(trim(coalesce(p_reason,''))) not between 3 and 500 then raise exception 'Review reason required'; end if;
 update public.finance_payments set status='not_fee' where organization_id=org and id=p_payment and status='unmatched' and direction='credit';
 if not found then raise exception 'Unmatched credit required'; end if;
 insert into public.audit_events(organization_id,actor_id,action,object_type,object_id,after_json,request_id)
 values(org,auth.uid(),'finance.not_fee','finance_payment',p_payment,jsonb_build_object('reason',trim(p_reason)),gen_random_uuid()::text);
end $$;

create function public.finance_import_statement(p_account uuid,p_filename text,p_opening bigint,p_closing bigint,p_rows jsonb)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare org uuid:=public.current_organization_id(); row record; existing public.finance_payments%rowtype; import_id uuid; payment_id uuid;
 credits bigint; debits bigint; inserted integer:=0; skipped integer:=0; total integer; reconciled jsonb; auto_count integer:=0;
begin
 if org is null or not public.has_org_role(org,array['accounts_officer','finance_head']) then raise exception 'Finance role required' using errcode='42501'; end if;
 if not exists(select 1 from public.finance_bank_accounts where organization_id=org and id=p_account) then raise exception 'Bank account unavailable'; end if;
 if jsonb_typeof(p_rows) is distinct from 'array' or jsonb_array_length(p_rows) not between 1 and 250 then raise exception 'CSV must contain 1 to 250 rows'; end if;
 if p_opening is null or p_closing is null then raise exception 'Opening and closing balances required'; end if;
 total:=jsonb_array_length(p_rows);
 if exists(select 1 from jsonb_to_recordset(p_rows) x(value_date date,bank_reference text,narration text,direction text,amount_paise bigint)
 where x.value_date is null or x.value_date>current_date or x.bank_reference is null or length(trim(x.bank_reference)) not between 1 and 100 or length(coalesce(x.narration,''))>200 or x.direction is null or x.direction not in ('credit','debit') or x.amount_paise is null or x.amount_paise<=0) then raise exception 'Invalid statement row'; end if;
 if (select count(distinct upper(trim(x.bank_reference))) from jsonb_to_recordset(p_rows) x(bank_reference text))<>total then raise exception 'Duplicate bank reference within statement'; end if;
 select coalesce(sum(x.amount_paise) filter(where x.direction='credit'),0),coalesce(sum(x.amount_paise) filter(where x.direction='debit'),0) into credits,debits from jsonb_to_recordset(p_rows) x(direction text,amount_paise bigint);
 if p_opening+credits-debits<>p_closing then raise exception 'STATEMENT_BALANCE_MISMATCH: difference % paise',p_opening+credits-debits-p_closing; end if;
 -- Serialize imports for one logical account to make duplicate handling deterministic.
 perform 1 from public.finance_bank_accounts where organization_id=org and id=p_account for update;
 insert into public.finance_statement_imports(organization_id,bank_account_id,filename,opening_paise,closing_paise,credits_paise,debits_paise,row_count,imported_by)
 values(org,p_account,left(trim(p_filename),200),p_opening,p_closing,credits,debits,total,auth.uid()) returning id into import_id;
 for row in select * from jsonb_to_recordset(p_rows) x(value_date date,bank_reference text,narration text,direction text,amount_paise bigint) loop
  select * into existing from public.finance_payments where organization_id=org and bank_account_id=p_account and bank_reference=upper(trim(row.bank_reference));
  if found then
   if existing.value_date<>row.value_date or existing.amount_paise<>row.amount_paise or existing.direction<>row.direction or existing.narration<>coalesce(row.narration,'') then raise exception 'Conflicting duplicate bank reference'; end if;
   skipped:=skipped+1; continue;
  end if;
  insert into public.finance_payments(organization_id,bank_account_id,import_id,value_date,bank_reference,narration,direction,amount_paise,status)
   values(org,p_account,import_id,row.value_date,upper(trim(row.bank_reference)),coalesce(row.narration,''),row.direction,row.amount_paise,case when row.direction='debit' then 'debit' else 'unmatched' end) returning id into payment_id;
  inserted:=inserted+1;
  if row.direction='credit' then
   reconciled:=public.finance_reconcile_payment(payment_id);
   if reconciled->>'status'='matched' then auto_count:=auto_count+1; end if;
  end if;
 end loop;
 update public.finance_statement_imports set new_count=inserted,duplicate_count=skipped where id=import_id;
 insert into public.audit_events(organization_id,actor_id,action,object_type,object_id,after_json,request_id)
 values(org,auth.uid(),'finance.imported','finance_statement',import_id,jsonb_build_object('new',inserted,'duplicates',skipped,'auto_matched',auto_count),gen_random_uuid()::text);
 return jsonb_build_object('import_id',import_id,'new',inserted,'duplicates',skipped,'auto_matched',auto_count);
end $$;

create function public.finance_ledger()
returns table(application_id uuid,application_number text,applicant_name text,application_status text,installment_id uuid,installment_no smallint,due_on date,amount_paise bigint,paid_paise bigint)
language plpgsql stable security definer set search_path=pg_catalog,public,auth as $$
declare org uuid:=public.current_organization_id();
begin
 if org is null or not public.has_org_role(org,array['accounts_officer','finance_head']) then raise exception 'Finance role required' using errcode='42501'; end if;
 return query select a.id,a.application_number,a.applicant_name,a.status,i.id,i.installment_no,i.due_on,i.amount_paise,
 coalesce((select sum(f.amount_paise) from public.finance_allocations f where f.organization_id=org and f.installment_id=i.id),0)::bigint
 from public.admission_fee_installments i join public.admission_fee_plans p on p.organization_id=i.organization_id and p.id=i.fee_plan_id join public.admission_applications a on a.organization_id=p.organization_id and a.id=p.application_id
 where a.organization_id=org and a.status in ('accepted','enrolled') order by a.applicant_name,i.installment_no;
end $$;
revoke all on function public.finance_try_enroll(uuid),public.finance_allocate_internal(uuid,jsonb,text,text),public.finance_name_similarity(text,text),public.finance_score(bigint,bigint,bigint,boolean,numeric,integer) from public,anon,authenticated,service_role;
revoke all on function public.finance_candidates(uuid),public.finance_allocate(uuid,jsonb,text),public.finance_reconcile_payment(uuid),public.finance_mark_not_fee(uuid,text),public.finance_import_statement(uuid,text,bigint,bigint,jsonb),public.finance_ledger(),public.set_admission_payer_name(uuid,text) from public,anon,service_role;
grant execute on function public.finance_candidates(uuid),public.finance_allocate(uuid,jsonb,text),public.finance_reconcile_payment(uuid),public.finance_mark_not_fee(uuid,text),public.finance_import_statement(uuid,text,bigint,bigint,jsonb),public.finance_ledger(),public.set_admission_payer_name(uuid,text) to authenticated;
