-- Close overdue, unaccepted offers; accepted offers remain a separate finance workflow.
create or replace function public.expire_admission_offers() returns integer
language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare org uuid:=public.current_organization_id(); a record; n int:=0;
begin
 if not public.has_org_role(org,array['registrar','admissions_officer']) then raise insufficient_privilege; end if;
 for a in select ap.id from public.admission_applications ap
 where ap.organization_id=org and ap.status='offered' and exists(select 1 from public.admission_seat_holds h where h.organization_id=org and h.application_id=ap.id and h.status='held' and h.reply_by<=now())
 for update of ap skip locked loop
  update public.admission_seat_holds set status='released' where organization_id=org and application_id=a.id and status='held' and reply_by<=now();
  if found then
   update public.admission_applications set status='expired',version=version+1,updated_at=now(),updated_by=auth.uid() where organization_id=org and id=a.id;
   insert into public.audit_events(organization_id,actor_id,action,object_type,object_id,after_json,request_id)
   values(org,auth.uid(),'admission.offer_expired','admission_application',a.id,jsonb_build_object('status','expired'),gen_random_uuid()::text);
   n:=n+1;
  end if;
 end loop;
 return n;
end $$;
revoke all on function public.expire_admission_offers() from public,anon;
grant execute on function public.expire_admission_offers() to authenticated;

-- Policy versions are kept private; only scoped RPCs return content.
create table public.knowledge_policies(
 id uuid primary key default gen_random_uuid(),
 organization_id uuid not null references public.organizations(id),
 policy_key text not null check(length(trim(policy_key)) between 1 and 100),
 title text not null check(length(trim(title)) between 1 and 160),
 version_no integer not null check(version_no>0),
 valid_from date not null, valid_to date check(valid_to>valid_from),
 audience text[] not null check(cardinality(audience)>0 and audience <@ array['student','guardian','staff','applicant']::text[] and array_position(audience,null) is null),
 owner_office text not null check(length(trim(owner_office)) between 1 and 120),
 state text not null default 'draft' check(state in ('draft','published')),
 created_by uuid, approved_by uuid, approved_at timestamptz,
 is_demo boolean not null default false,
 unique(organization_id,policy_key,version_no),
 check(state='draft' or approved_at is not null)
);
create table public.knowledge_passages(
 id uuid primary key default gen_random_uuid(),
 policy_id uuid not null references public.knowledge_policies(id),
 section_label text not null check(length(trim(section_label)) between 1 and 100),
 body text not null check(length(trim(body)) between 1 and 12000),
 search_vector tsvector generated always as (to_tsvector('english'::regconfig,section_label||' '||body)) stored,
 unique(policy_id,section_label)
);
create index knowledge_passage_fts on public.knowledge_passages using gin(search_vector);
create index knowledge_policy_scope on public.knowledge_policies(organization_id,state,valid_from);
alter table public.knowledge_policies enable row level security;
alter table public.knowledge_passages enable row level security;
revoke all on public.knowledge_policies,public.knowledge_passages from anon,authenticated;

create or replace function public.knowledge_search(p_question text)
returns table(policy_title text,version_no integer,section_label text,valid_from date,owner_office text,excerpt text,is_demo boolean)
language plpgsql stable security definer set search_path=pg_catalog,public,auth as $$
declare org uuid:=public.current_organization_id(); r text; audience_key text; q tsquery;
begin
 select m.role into r from public.organization_memberships m where m.organization_id=org and m.user_id=auth.uid() and m.status='active';
 if r is null or not public.has_org_role(org,array[r]) then raise insufficient_privilege; end if;
 if p_question is null or length(trim(p_question)) not between 3 and 500 then raise invalid_parameter_value; end if;
 audience_key:=case when r in ('student','guardian','applicant') then r else 'staff' end;
 q:=plainto_tsquery('english',p_question);
 if numnode(q)=0 then return; end if;
 return query with allowed as materialized (
  select p.id,p.title,p.version_no,p.valid_from,p.owner_office,p.is_demo
  from public.knowledge_policies p where p.organization_id=org and p.state='published'
   and p.valid_from<=current_date and (p.valid_to is null or p.valid_to>current_date) and audience_key=any(p.audience)
 ) select a.title,a.version_no,x.section_label,a.valid_from,a.owner_office,x.body,a.is_demo
 from allowed a join public.knowledge_passages x on x.policy_id=a.id
 where x.search_vector @@ q order by ts_rank(x.search_vector,q) desc,x.id limit 5;
end $$;
revoke all on function public.knowledge_search(text) from public,anon;
grant execute on function public.knowledge_search(text) to authenticated;

