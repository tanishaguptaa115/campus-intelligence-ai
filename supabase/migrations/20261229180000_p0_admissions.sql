-- P0 admissions engine: use authenticated RPCs for every state change.
-- No real applicant information or credentials are seeded.
create or replace function public.set_updated_at()
returns trigger language plpgsql set search_path = pg_catalog, public as $$
begin
  new.updated_at := now();
  if tg_table_name <> 'user_profiles' then
    new.version := old.version + 1;
  end if;
  return new;
end $$;

create or replace function public.is_active_org_member(target_org uuid)
returns boolean language sql stable security definer set search_path = pg_catalog, public, auth as $$
  select exists (select 1 from public.organization_memberships m
    join public.organizations o on o.id=m.organization_id
    where m.organization_id=target_org and m.user_id=auth.uid()
      and m.status='active' and o.status='active')
$$;
create or replace function public.has_org_role(target_org uuid, allowed_roles text[])
returns boolean language sql stable security definer set search_path = pg_catalog, public, auth as $$
  select exists (select 1 from public.organization_memberships m
    join public.organizations o on o.id=m.organization_id
    where m.organization_id=target_org and m.user_id=auth.uid()
      and m.status='active' and o.status='active' and m.role=any(allowed_roles))
$$;
revoke truncate, update, delete on public.audit_events from anon, authenticated, service_role;

create table public.admission_applications (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id),
  programme_id uuid not null,
  academic_term_id uuid not null,
  applicant_name text not null check (length(trim(applicant_name)) between 1 and 120),
  contact_email text not null check (length(contact_email) between 3 and 254),
  eligibility_percent numeric(5,2) check (eligibility_percent between 0 and 100),
  status text not null default 'enquiry' check (status in ('enquiry','submitted','documents_verified','approved','rejected','enrolled')),
  created_by uuid not null references auth.users(id),
  updated_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  version integer not null default 1,
  unique (organization_id,id),
  foreign key (organization_id,programme_id) references public.programmes(organization_id,id),
  foreign key (organization_id,academic_term_id) references public.academic_terms(organization_id,id)
);
create table public.admission_documents (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  application_id uuid not null,
  document_type text not null check (length(trim(document_type)) between 1 and 80),
  object_path text not null,
  status text not null default 'pending' check (status in ('pending','verified','rejected')),
  uploaded_by uuid not null references auth.users(id),
  verified_by uuid references auth.users(id),
  created_at timestamptz not null default now(),
  verified_at timestamptz,
  foreign key (organization_id,application_id) references public.admission_applications(organization_id,id),
  unique (organization_id,application_id,document_type),
  unique (object_path),
  check (object_path like organization_id::text || '/' || application_id::text || '/%'),
  check ((status='pending' and verified_by is null and verified_at is null) or (status in ('verified','rejected') and verified_by is not null and verified_at is not null))
);
create table public.student_enrollments (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  application_id uuid not null,
  section_id uuid not null,
  enrollment_number text not null default ('CI-' || upper(replace(gen_random_uuid()::text,'-',''))),
  enrolled_by uuid not null references auth.users(id),
  enrolled_at timestamptz not null default now(),
  unique (organization_id,application_id),
  unique (organization_id,enrollment_number),
  foreign key (organization_id,application_id) references public.admission_applications(organization_id,id),
  foreign key (organization_id,section_id) references public.sections(organization_id,id)
);
create index admission_queue_idx on public.admission_applications(organization_id,status,created_at);
create index enrollment_section_idx on public.student_enrollments(organization_id,section_id);
create trigger admission_set_updated_at before update on public.admission_applications for each row execute function public.set_updated_at();
alter table public.admission_applications enable row level security;
alter table public.admission_documents enable row level security;
alter table public.student_enrollments enable row level security;
do $$
declare t text;
begin
  foreach t in array array['admission_applications','admission_documents','student_enrollments'] loop
    execute format('revoke all on public.%I from anon, authenticated, service_role',t);
    execute format('grant select on public.%I to authenticated, service_role',t);
    execute format('create policy admissions_staff_read on public.%I for select to authenticated using (organization_id = (select public.current_organization_id()) and public.has_org_role(organization_id,array[''admissions_officer'',''registrar'',''system_administrator'']))',t);
  end loop;
end $$;

-- All writes use security-definer RPCs with membership checks, never client-supplied roles.
create function public.create_admission(p_programme uuid,p_term uuid,p_name text,p_email text,p_score numeric default null)
returns uuid language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare org uuid := public.current_organization_id(); aid uuid;
begin
  if org is null or not public.has_org_role(org,array['admissions_officer','registrar']) then
    raise exception 'admissions role required' using errcode='42501';
  end if;
  if not exists(select 1 from public.programmes where id=p_programme and organization_id=org and status='active')
     or not exists(select 1 from public.academic_terms where id=p_term and organization_id=org and status in ('planned','active')) then
    raise exception 'programme or term unavailable';
  end if;
  insert into public.admission_applications(organization_id,programme_id,academic_term_id,applicant_name,contact_email,eligibility_percent,created_by,updated_by)
    values(org,p_programme,p_term,trim(p_name),lower(trim(p_email)),p_score,auth.uid(),auth.uid()) returning id into aid;
  insert into public.audit_events(organization_id,actor_id,action,object_type,object_id,after_json,request_id)
    values(org,auth.uid(),'admission.created','admission_application',aid,jsonb_build_object('status','enquiry'),gen_random_uuid()::text);
  return aid;
end $$;

create function public.advance_admission(p_application uuid,p_expected_version integer,p_action text,p_section uuid default null)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare org uuid := public.current_organization_id(); a public.admission_applications%rowtype;
  s public.sections%rowtype; next_status text; threshold numeric; enrolled_count integer; eid uuid;
begin
  if org is null or not public.has_org_role(org,array['admissions_officer','registrar']) then
    raise exception 'admissions role required' using errcode='42501';
  end if;
  select * into a from public.admission_applications where id=p_application and organization_id=org for update;
  if not found then raise exception 'application not found' using errcode='P0002'; end if;
  if a.version is distinct from p_expected_version then raise exception 'stale application version' using errcode='40001'; end if;
  case p_action
    when 'submit' then
      if a.status <> 'enquiry' then raise exception 'invalid transition'; end if;
      next_status := 'submitted';
    when 'verify_documents' then
      if a.status <> 'submitted' then raise exception 'invalid transition'; end if;
      if not exists(select 1 from public.admission_documents where application_id=a.id and organization_id=org)
        or exists(select 1 from public.admission_documents where application_id=a.id and organization_id=org and status <> 'verified') then
        raise exception 'all required documents must be verified';
      end if;
      next_status := 'documents_verified';
    when 'approve' then
      if not public.has_org_role(org,array['registrar']) then raise exception 'registrar role required' using errcode='42501'; end if;
      if a.status <> 'documents_verified' then raise exception 'invalid transition'; end if;
      select minimum_eligibility_percent into threshold from public.programmes where organization_id=org and id=a.programme_id and status='active';
      if not found or a.eligibility_percent is null or a.eligibility_percent < coalesce(threshold,0) then raise exception 'eligibility threshold not met'; end if;
      next_status := 'approved';
    when 'reject' then
      if not public.has_org_role(org,array['registrar']) then raise exception 'registrar role required' using errcode='42501'; end if;
      if a.status not in ('submitted','documents_verified') then raise exception 'invalid transition'; end if;
      next_status := 'rejected';
    when 'enroll' then
      if not public.has_org_role(org,array['registrar']) then raise exception 'registrar role required' using errcode='42501'; end if;
      if a.status <> 'approved' then raise exception 'invalid transition'; end if;
      -- Serialize enrollment requests for the same section to prevent overbooking.
      select * into s from public.sections where id=p_section and organization_id=org for update;
      if not found or s.programme_id<>a.programme_id or s.academic_term_id<>a.academic_term_id or s.status not in ('planned','active') then raise exception 'section unavailable or incompatible'; end if;
      select count(*) into enrolled_count from public.student_enrollments where organization_id=org and section_id=s.id;
      if enrolled_count >= s.capacity then raise exception 'section capacity reached'; end if;
      insert into public.student_enrollments(organization_id,application_id,section_id,enrolled_by) values(org,a.id,s.id,auth.uid()) returning id into eid;
      next_status := 'enrolled';
    else raise exception 'unknown transition';
  end case;
  update public.admission_applications set status=next_status,updated_by=auth.uid() where id=a.id;
  insert into public.audit_events(organization_id,actor_id,action,object_type,object_id,before_json,after_json,request_id)
    values(org,auth.uid(),'admission.'||p_action,'admission_application',a.id,jsonb_build_object('status',a.status),jsonb_build_object('status',next_status,'enrollment_id',eid),gen_random_uuid()::text);
  return jsonb_build_object('id',a.id,'status',next_status,'version',a.version+1,'enrollment_id',eid);
end $$;
revoke all on function public.create_admission(uuid,uuid,text,text,numeric) from public,anon,service_role;
revoke all on function public.advance_admission(uuid,integer,text,uuid) from public,anon,service_role;
grant execute on function public.create_admission(uuid,uuid,text,text,numeric) to authenticated;
grant execute on function public.advance_admission(uuid,integer,text,uuid) to authenticated;

-- Private document bucket. Only authenticated admissions staff can upload or read
-- objects associated with an application in their active organization.
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('admission-documents','admission-documents',false,10485760,array['application/pdf','image/jpeg','image/png']);
create policy admission_object_insert on storage.objects for insert to authenticated with check (
  bucket_id='admission-documents' and exists (
    select 1 from public.admission_applications a
    where a.organization_id::text=split_part(name,'/',1) and a.id::text=split_part(name,'/',2)
      and split_part(name,'/',3)<>'' and a.status='submitted'
      and a.organization_id=(select public.current_organization_id())
      and public.has_org_role(a.organization_id,array['admissions_officer','registrar'])
  )
);
create policy admission_object_read on storage.objects for select to authenticated using (
  bucket_id='admission-documents' and exists (
    select 1 from public.admission_applications a
    where a.organization_id::text=split_part(name,'/',1) and a.id::text=split_part(name,'/',2)
      and a.organization_id=(select public.current_organization_id())
      and public.has_org_role(a.organization_id,array['admissions_officer','registrar'])
  )
);
create function public.register_admission_document(p_application uuid,p_type text,p_path text)
returns uuid language plpgsql security definer set search_path=pg_catalog,public,auth,storage as $$
declare org uuid := public.current_organization_id(); a public.admission_applications%rowtype; did uuid;
begin
  if org is null or not public.has_org_role(org,array['admissions_officer','registrar']) then raise exception 'admissions role required' using errcode='42501'; end if;
  select * into a from public.admission_applications where id=p_application and organization_id=org for update;
  if not found or a.status <> 'submitted' then raise exception 'submitted application required'; end if;
  if split_part(p_path,'/',1)<>org::text or split_part(p_path,'/',2)<>a.id::text
    or not exists(select 1 from storage.objects where bucket_id='admission-documents' and name=p_path) then
    raise exception 'uploaded document not found';
  end if;
  -- Rejected evidence can be replaced; verified evidence cannot be overwritten.
  insert into public.admission_documents(organization_id,application_id,document_type,object_path,uploaded_by)
  values(org,a.id,lower(trim(p_type)),p_path,auth.uid())
  on conflict(organization_id,application_id,document_type) do update set
    object_path=excluded.object_path,uploaded_by=auth.uid(),status='pending',verified_by=null,verified_at=null
    where admission_documents.status='rejected'
  returning id into did;
  if did is null then raise exception 'document already exists; review it first'; end if;
  insert into public.audit_events(organization_id,actor_id,action,object_type,object_id,request_id)
    values(org,auth.uid(),'admission.document_registered','admission_document',did,gen_random_uuid()::text);
  return did;
end $$;
create function public.review_admission_document(p_document uuid,p_verified boolean)
returns void language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare org uuid := public.current_organization_id(); aid uuid; a public.admission_applications%rowtype;
begin
  if org is null or not public.has_org_role(org,array['admissions_officer','registrar']) then raise exception 'admissions role required' using errcode='42501'; end if;
  if p_verified is null then raise exception 'review decision required'; end if;
  select application_id into aid from public.admission_documents where id=p_document and organization_id=org;
  if not found then raise exception 'document not found'; end if;
  select * into a from public.admission_applications where id=aid and organization_id=org for update;
  if not found or a.status<>'submitted' then raise exception 'submitted application required'; end if;
  update public.admission_documents set status=case when p_verified then 'verified' else 'rejected' end,verified_by=auth.uid(),verified_at=now()
    where id=p_document and organization_id=org and status='pending';
  if not found then raise exception 'pending document required'; end if;
  insert into public.audit_events(organization_id,actor_id,action,object_type,object_id,after_json,request_id)
    values(org,auth.uid(),'admission.document_reviewed','admission_document',p_document,jsonb_build_object('verified',p_verified),gen_random_uuid()::text);
end $$;
revoke all on function public.register_admission_document(uuid,text,text) from public,anon,service_role;
revoke all on function public.review_admission_document(uuid,boolean) from public,anon,service_role;
grant execute on function public.register_admission_document(uuid,text,text) to authenticated;
grant execute on function public.review_admission_document(uuid,boolean) to authenticated;
