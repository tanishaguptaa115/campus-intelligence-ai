-- Authenticated tenant selection and PRD-aligned admissions offers.
create or replace function public.current_organization_id()
returns uuid language sql stable security definer set search_path=pg_catalog,public,auth as $$
  select case when (auth.jwt()->'app_metadata'->>'active_organization_id') ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    then (auth.jwt()->'app_metadata'->>'active_organization_id')::uuid else null end
$$;

create function public.my_campus_memberships()
returns table(organization_id uuid,organization_name text,role text)
language sql stable security definer set search_path=pg_catalog,public,auth as $$
  select m.organization_id,o.name,m.role from public.organization_memberships m
  join public.organizations o on o.id=m.organization_id
  where m.user_id=auth.uid() and m.status='active' and o.status='active'
  order by o.name
$$;
create function public.select_campus(p_organization uuid)
returns uuid language plpgsql security definer set search_path=pg_catalog,public,auth as $$
begin
  if auth.uid() is null or not public.is_active_org_member(p_organization) then
    raise exception 'Active campus membership required' using errcode='42501';
  end if;
  update auth.users set raw_app_meta_data=coalesce(raw_app_meta_data,'{}'::jsonb)||jsonb_build_object('active_organization_id',p_organization)
  where id=auth.uid();
  return p_organization;
end $$;
revoke all on function public.my_campus_memberships(),public.select_campus(uuid) from public,anon,service_role;
grant execute on function public.my_campus_memberships(),public.select_campus(uuid) to authenticated;

create table public.programme_document_requirements (
  organization_id uuid not null,
  programme_id uuid not null,
  document_type text not null check (document_type=lower(trim(document_type)) and length(document_type) between 1 and 80),
  label text not null check(length(trim(label)) between 1 and 120),
  primary key(organization_id,programme_id,document_type),
  foreign key(organization_id,programme_id) references public.programmes(organization_id,id)
);
alter table public.programme_document_requirements enable row level security;
revoke all on public.programme_document_requirements from anon,authenticated;
grant select on public.programme_document_requirements to authenticated;
create policy staff_requirement_read on public.programme_document_requirements for select to authenticated using (
  organization_id=(select public.current_organization_id()) and public.has_org_role(organization_id,array['admissions_officer','registrar','system_administrator'])
);

create table public.programme_fee_templates (
  organization_id uuid not null,
  programme_id uuid not null,
  academic_term_id uuid not null,
  total_paise bigint not null check(total_paise>0),
  installment_1_paise bigint not null check(installment_1_paise>0),
  installment_2_paise bigint not null check(installment_2_paise>0),
  installment_3_paise bigint not null check(installment_3_paise>0),
  installment_2_day_offset integer not null check(installment_2_day_offset>=0),
  installment_3_day_offset integer not null check(installment_3_day_offset>=installment_2_day_offset),
  source text not null,
  approved_on date not null,
  primary key(organization_id,programme_id,academic_term_id),
  foreign key(organization_id,programme_id) references public.programmes(organization_id,id),
  foreign key(organization_id,academic_term_id) references public.academic_terms(organization_id,id),
  check(total_paise=installment_1_paise+installment_2_paise+installment_3_paise)
);
create table public.admission_seat_holds (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  application_id uuid not null,
  section_id uuid not null,
  reply_by timestamptz not null,
  status text not null default 'held' check(status in ('held','accepted','released','converted')),
  created_at timestamptz not null default now(),
  created_by uuid not null references auth.users(id),
  unique(organization_id,application_id),
  foreign key(organization_id,application_id) references public.admission_applications(organization_id,id),
  foreign key(organization_id,section_id) references public.sections(organization_id,id)
);
create index seat_holds_section_idx on public.admission_seat_holds(organization_id,section_id,status,reply_by);
create table public.admission_fee_plans (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  application_id uuid not null,
  total_paise bigint not null check(total_paise>0),
  template_source text not null,
  created_at timestamptz not null default now(),
  unique(organization_id,application_id),
  unique(organization_id,id),
  foreign key(organization_id,application_id) references public.admission_applications(organization_id,id)
);
create table public.admission_fee_installments (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  fee_plan_id uuid not null,
  installment_no smallint not null check(installment_no between 1 and 3),
  amount_paise bigint not null check(amount_paise>0),
  due_on date not null,
  unique(organization_id,fee_plan_id,installment_no),
  foreign key(organization_id,fee_plan_id) references public.admission_fee_plans(organization_id,id)
);
do $$
declare t text;
begin
  foreach t in array array['programme_fee_templates','admission_seat_holds','admission_fee_plans','admission_fee_installments'] loop
    execute format('alter table public.%I enable row level security',t);
    execute format('revoke all on public.%I from anon,authenticated',t);
    execute format('grant select on public.%I to authenticated',t);
    execute format('create policy staff_read on public.%I for select to authenticated using (organization_id=(select public.current_organization_id()) and public.has_org_role(organization_id,array[''admissions_officer'',''registrar'',''accounts_officer'',''finance_head'',''system_administrator'']))',t);
  end loop;
end $$;
alter table public.admission_applications drop constraint admission_applications_status_check;
alter table public.admission_applications add constraint admission_applications_status_check
check(status in ('enquiry','submitted','documents_verified','approved','offered','accepted','not_eligible','expired','withdrawn','rejected','enrolled'));
alter table public.admission_applications add column eligibility_result jsonb;
alter table public.admission_documents add column return_reason text;

-- Preserve the existing RPC name, but remove the old shortcut around seat holds and payment.
create or replace function public.advance_admission(p_application uuid,p_expected_version integer,p_action text,p_section uuid default null)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare org uuid:=public.current_organization_id(); a public.admission_applications%rowtype;
  next_status text; threshold numeric; result jsonb;
begin
  if org is null or not public.has_org_role(org,array['admissions_officer','registrar']) then raise exception 'Admissions role required' using errcode='42501'; end if;
  select * into a from public.admission_applications where organization_id=org and id=p_application for update;
  if not found then raise exception 'Application not found' using errcode='P0002'; end if;
  if a.version is distinct from p_expected_version then raise exception 'Stale application version' using errcode='40001'; end if;
  case p_action
    when 'submit' then
      if a.status<>'enquiry' then raise exception 'Invalid transition'; end if;
      next_status:='submitted';
    when 'verify_documents' then
      if a.status<>'submitted' then raise exception 'Invalid transition'; end if;
      if not exists(select 1 from public.programme_document_requirements where organization_id=org and programme_id=a.programme_id)
        or exists(select 1 from public.programme_document_requirements r where r.organization_id=org and r.programme_id=a.programme_id
          and not exists(select 1 from public.admission_documents d where d.organization_id=org and d.application_id=a.id and d.document_type=r.document_type and d.status='verified'))
        then raise exception 'Every required checklist document must be verified'; end if;
      select minimum_eligibility_percent into threshold from public.programmes where organization_id=org and id=a.programme_id and status='active';
      if not found or threshold is null or a.eligibility_percent is null then raise exception 'Approved eligibility threshold and qualifying score required'; end if;
      result:=jsonb_build_object('actual',a.eligibility_percent,'minimum',threshold,'passed',a.eligibility_percent>=threshold);
      next_status:=case when a.eligibility_percent>=threshold then 'documents_verified' else 'not_eligible' end;
    when 'reject' then
      if not public.has_org_role(org,array['registrar']) then raise exception 'Registrar role required' using errcode='42501'; end if;
      if a.status not in ('submitted','documents_verified','not_eligible') then raise exception 'Invalid transition'; end if;
      next_status:='rejected';
    when 'withdraw' then
      if a.status not in ('enquiry','submitted','documents_verified','not_eligible','offered','accepted') then raise exception 'Invalid transition'; end if;
      update public.admission_seat_holds set status='released' where organization_id=org and application_id=a.id and status in ('held','accepted');
      next_status:='withdrawn';
    when 'accept' then
      if a.status<>'offered' then raise exception 'Invalid transition'; end if;
      update public.admission_seat_holds set status='accepted' where organization_id=org and application_id=a.id and status='held' and reply_by>now();
      if not found then raise exception 'Offer expired'; end if;
      next_status:='accepted';
    when 'approve' then raise exception 'Use issue_admission_offer to reserve a seat and create the fee plan';
    when 'enroll' then raise exception 'Enrollment requires a verified first installment; finance reconciliation must be completed';
    else raise exception 'Unknown transition';
  end case;
  update public.admission_applications set status=next_status,eligibility_result=coalesce(result,eligibility_result),updated_by=auth.uid() where id=a.id;
  insert into public.audit_events(organization_id,actor_id,action,object_type,object_id,before_json,after_json,request_id)
    values(org,auth.uid(),'admission.'||p_action,'admission_application',a.id,jsonb_build_object('status',a.status),jsonb_build_object('status',next_status),gen_random_uuid()::text);
  return jsonb_build_object('id',a.id,'status',next_status,'version',a.version+1);
end $$;

create function public.issue_admission_offer(p_application uuid,p_expected_version integer,p_section uuid,p_reply_by timestamptz)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare org uuid:=public.current_organization_id(); a public.admission_applications%rowtype;
  s public.sections%rowtype; template public.programme_fee_templates%rowtype; occupied integer; plan uuid; hold uuid; due_date date;
begin
  if org is null or not public.has_org_role(org,array['registrar']) then raise exception 'Registrar role required' using errcode='42501'; end if;
  if p_reply_by is null or p_reply_by<=now() then raise exception 'Offer reply deadline must be in the future'; end if;
  select * into a from public.admission_applications where organization_id=org and id=p_application for update;
  if not found or a.status<>'documents_verified' or a.eligibility_result->>'passed' is distinct from 'true' then raise exception 'Eligible application required'; end if;
  if a.version is distinct from p_expected_version then raise exception 'Stale application version' using errcode='40001'; end if;
  -- Recheck configuration and evidence at the moment of approval.
  if not exists(select 1 from public.programme_document_requirements where organization_id=org and programme_id=a.programme_id)
    or exists(select 1 from public.programme_document_requirements r where r.organization_id=org and r.programme_id=a.programme_id
    and not exists(select 1 from public.admission_documents d where d.organization_id=org and d.application_id=a.id and d.document_type=r.document_type and d.status='verified'))
    or not exists(select 1 from public.programmes p where p.id=a.programme_id and p.organization_id=org and p.status='active' and a.eligibility_percent>=p.minimum_eligibility_percent)
    then raise exception 'Eligibility or evidence changed; review required'; end if;
  select * into s from public.sections where organization_id=org and id=p_section for update;
  if not found or s.programme_id<>a.programme_id or s.academic_term_id<>a.academic_term_id or s.status not in ('planned','active') then raise exception 'Section unavailable or incompatible'; end if;
  select (select count(*) from public.student_enrollments where organization_id=org and section_id=s.id)
    +(select count(*) from public.admission_seat_holds where organization_id=org and section_id=s.id and status in ('held','accepted') and reply_by>now()) into occupied;
  if occupied>=s.capacity then raise exception 'No seat is free'; end if;
  select * into template from public.programme_fee_templates where organization_id=org and programme_id=a.programme_id and academic_term_id=a.academic_term_id;
  if not found then raise exception 'Approved fee template required'; end if;
  insert into public.admission_seat_holds(organization_id,application_id,section_id,reply_by,created_by) values(org,a.id,s.id,p_reply_by,auth.uid()) returning id into hold;
  insert into public.admission_fee_plans(organization_id,application_id,total_paise,template_source) values(org,a.id,template.total_paise,template.source) returning id into plan;
  select (p_reply_by at time zone o.timezone)::date into due_date from public.organizations o where o.id=org;
  insert into public.admission_fee_installments(organization_id,fee_plan_id,installment_no,amount_paise,due_on) values
    (org,plan,1,template.installment_1_paise,due_date),
    (org,plan,2,template.installment_2_paise,due_date+template.installment_2_day_offset),
    (org,plan,3,template.installment_3_paise,due_date+template.installment_3_day_offset);
  update public.admission_applications set status='offered',updated_by=auth.uid() where id=a.id;
  insert into public.audit_events(organization_id,actor_id,action,object_type,object_id,after_json,request_id)
    values(org,auth.uid(),'admission.offered','admission_application',a.id,jsonb_build_object('seat_hold',hold,'fee_plan',plan),gen_random_uuid()::text);
  return jsonb_build_object('id',a.id,'status','offered','version',a.version+1,'hold_id',hold,'fee_plan_id',plan);
end $$;
revoke all on function public.issue_admission_offer(uuid,integer,uuid,timestamptz) from public,anon,service_role;
grant execute on function public.issue_admission_offer(uuid,integer,uuid,timestamptz) to authenticated;

-- Return reasons are mandatory when a reviewer returns a document.
create function public.decide_admission_document(p_document uuid,p_verified boolean,p_reason text default null)
returns void language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare org uuid:=public.current_organization_id(); aid uuid; a public.admission_applications%rowtype;
begin
  if org is null or not public.has_org_role(org,array['admissions_officer','registrar']) then raise exception 'Admissions role required' using errcode='42501'; end if;
  if p_verified is null or (not p_verified and coalesce(length(trim(p_reason)),0)<3) then raise exception 'Return reason required'; end if;
  select application_id into aid from public.admission_documents where organization_id=org and id=p_document;
  if not found then raise exception 'Document not found'; end if;
  select * into a from public.admission_applications where organization_id=org and id=aid for update;
  if not found or a.status<>'submitted' then raise exception 'Submitted application required'; end if;
  update public.admission_documents set status=case when p_verified then 'verified' else 'rejected' end,verified_by=auth.uid(),verified_at=now(),return_reason=case when p_verified then null else left(trim(p_reason),500) end
    where organization_id=org and id=p_document and status='pending';
  if not found then raise exception 'Pending document required'; end if;
  insert into public.audit_events(organization_id,actor_id,action,object_type,object_id,after_json,request_id)
    values(org,auth.uid(),'admission.document_reviewed','admission_document',p_document,jsonb_build_object('verified',p_verified),gen_random_uuid()::text);
end $$;
revoke all on function public.review_admission_document(uuid,boolean) from authenticated;
revoke all on function public.decide_admission_document(uuid,boolean,text) from public,anon,service_role;
grant execute on function public.decide_admission_document(uuid,boolean,text) to authenticated;

-- Prevent a capacity change from invalidating existing reservations.
create function public.prevent_section_overbooking()
returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
declare occupied integer;
begin
  if new.capacity<old.capacity then
    select (select count(*) from public.student_enrollments where organization_id=old.organization_id and section_id=old.id)
      +(select count(*) from public.admission_seat_holds where organization_id=old.organization_id and section_id=old.id and status in ('held','accepted') and reply_by>now()) into occupied;
    if new.capacity<occupied then raise exception 'Capacity cannot be less than occupied seats'; end if;
  end if;
  return new;
end $$;
create trigger section_capacity_guard before update of capacity on public.sections for each row execute function public.prevent_section_overbooking();
revoke all on function public.prevent_section_overbooking() from public,anon,authenticated,service_role;
