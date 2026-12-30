-- Explicit email opt-in, private outbox. No external provider or real send is enabled.
create table public.guardian_email_consents(
 id bigint generated always as identity primary key, organization_id uuid not null,link_id uuid not null,
 granted boolean not null,actor_id uuid not null references auth.users(id),recorded_at timestamptz not null default now(),
 foreign key(organization_id,link_id) references public.guardian_links(organization_id,id)
);
create index guardian_email_consent_latest on public.guardian_email_consents(organization_id,link_id,id desc);
create table public.parent_email_outbox(
 id uuid primary key default gen_random_uuid(),organization_id uuid not null,notice_id uuid not null,link_id uuid not null,
 state text not null check(state in ('pending_provider','skipped_consent','skipped_link','skipped_email')),
 created_at timestamptz not null default now(),checked_at timestamptz not null default now(),
 unique(organization_id,notice_id,link_id),
 foreign key(organization_id,notice_id) references public.parent_notices(organization_id,id),
 foreign key(organization_id,link_id) references public.guardian_links(organization_id,id)
);
alter table public.guardian_email_consents enable row level security;
alter table public.parent_email_outbox enable row level security;
revoke all on public.guardian_email_consents,public.parent_email_outbox from public,anon,authenticated;
create function public.parent_email_granted(p_org uuid,p_link uuid) returns boolean
language sql stable security definer set search_path=pg_catalog,public as $$
 select coalesce((select granted from public.guardian_email_consents where organization_id=p_org and link_id=p_link order by id desc limit 1),false)
$$;
create function public.parent_email_preferences() returns table(link_id uuid,granted boolean,email_verified boolean)
language plpgsql stable security definer set search_path=pg_catalog,public,auth as $$
declare org uuid:=public.current_organization_id();
begin
 if not public.has_org_role(org,array['guardian']) then raise insufficient_privilege;end if;
 return query select l.id,public.parent_email_granted(org,l.id),coalesce(u.email_confirmed_at is not null and u.email is not null,false)
 from public.guardian_links l join auth.users u on u.id=l.guardian_id where l.organization_id=org and l.guardian_id=auth.uid();
end $$;
create function public.parent_set_email_consent(p_link uuid,p_granted boolean) returns void
language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare org uuid:=public.current_organization_id(); l public.guardian_links%rowtype;
begin
 if not public.has_org_role(org,array['guardian']) or p_granted is null then raise insufficient_privilege;end if;
 select * into l from public.guardian_links where organization_id=org and id=p_link and guardian_id=auth.uid() for update;
 if not found or (p_granted and not public.parent_guardian_valid(org,l.id)) then raise insufficient_privilege;end if;
 if p_granted and not exists(select 1 from auth.users where id=auth.uid() and email_confirmed_at is not null and email is not null) then raise exception 'Verified email required' using errcode='22023';end if;
 insert into public.guardian_email_consents(organization_id,link_id,granted,actor_id) values(org,l.id,p_granted,auth.uid());
 if not p_granted then update public.parent_email_outbox set state='skipped_consent',checked_at=now() where organization_id=org and link_id=l.id and state='pending_provider';end if;
 insert into public.audit_events(organization_id,actor_id,action,object_type,object_id,after_json,request_id) values(org,auth.uid(),'parent.email_consent_changed','guardian_link',l.id,jsonb_build_object('granted',p_granted),gen_random_uuid()::text);
end $$;
create function public.parent_email_prepare(p_notice uuid) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare org uuid:=public.current_organization_id(); n public.parent_notices%rowtype; l public.guardian_links%rowtype; d record; next_state text; tz text;
begin
 if not coalesce(public.parent_staff(org),false) then raise insufficient_privilege;end if;
 select * into n from public.parent_notices where organization_id=org and id=p_notice for update;
 if not found then raise insufficient_privilege;end if;
 select timezone into tz from public.organizations where id=org;
 if now()<n.not_before or public.parent_next_window(now(),tz)>now() then return jsonb_build_object('deferred',true,'counts','{}'::jsonb);end if;
 -- Only portal deliveries already processed as eligible can be prepared for email.
 for d in select * from public.parent_deliveries where organization_id=org and notice_id=n.id and status='delivered' order by link_id loop
  select * into l from public.guardian_links where organization_id=org and id=d.link_id for update;
  next_state:=case when not public.parent_guardian_valid(org,l.id) then 'skipped_link'
   when not public.parent_consent(org,l.id,n.topic) or not public.parent_email_granted(org,l.id) then 'skipped_consent'
   when not exists(select 1 from auth.users where id=l.guardian_id and email_confirmed_at is not null and email is not null) then 'skipped_email'
   else 'pending_provider' end;
  insert into public.parent_email_outbox(organization_id,notice_id,link_id,state) values(org,n.id,l.id,next_state)
   on conflict(organization_id,notice_id,link_id) do update set state=excluded.state,checked_at=now() where public.parent_email_outbox.state='pending_provider';
 end loop;
 insert into public.audit_events(organization_id,actor_id,action,object_type,object_id,request_id) values(org,auth.uid(),'parent.email_prepared','parent_notice',n.id,gen_random_uuid()::text);
 return jsonb_build_object('deferred',false,'counts',(select coalesce(jsonb_object_agg(q.state,q.n),'{}'::jsonb) from (select state,count(*) n from public.parent_email_outbox where organization_id=org and notice_id=n.id group by state) q));
end $$;
create function public.parent_email_counts() returns table(notice_id uuid,counts jsonb)
language plpgsql stable security definer set search_path=pg_catalog,public as $$
declare org uuid:=public.current_organization_id();
begin
 if not coalesce(public.parent_staff(org),false) then raise insufficient_privilege;end if;
 return query select q.nid,jsonb_object_agg(q.state,q.n) from (select o.notice_id nid,o.state,count(*) n from public.parent_email_outbox o where o.organization_id=org group by o.notice_id,o.state) q group by q.nid;
end $$;
revoke all on function public.parent_email_granted(uuid,uuid) from public,anon,authenticated,service_role;
revoke all on function public.parent_email_preferences(),public.parent_set_email_consent(uuid,boolean),public.parent_email_prepare(uuid),public.parent_email_counts() from public,anon,service_role;
grant execute on function public.parent_email_preferences(),public.parent_set_email_consent(uuid,boolean),public.parent_email_prepare(uuid),public.parent_email_counts() to authenticated;
