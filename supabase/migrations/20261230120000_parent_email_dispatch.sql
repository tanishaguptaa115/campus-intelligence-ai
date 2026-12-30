-- External delivery is opt-in, service-only, and limited to one configured approved test recipient.
alter table public.parent_email_outbox drop constraint parent_email_outbox_state_check;
alter table public.parent_email_outbox add constraint parent_email_outbox_state_check check(state in ('pending_provider','skipped_consent','skipped_link','skipped_email','sending','provider_accepted','failed','uncertain'));
alter table public.parent_email_outbox add column attempt_id uuid,add column provider_reference text,add column dispatch_actor uuid references auth.users(id);
create function public.parent_email_claim(p_org uuid,p_notice uuid,p_actor uuid,p_allowed_email text) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare n public.parent_notices%rowtype; l public.guardian_links%rowtype; d record; mail text; tz text; st text; attempt uuid;
begin
 if p_allowed_email is null or length(p_allowed_email)>254 or not exists(select 1 from public.organization_memberships m join public.organizations o on o.id=m.organization_id where m.organization_id=p_org and m.user_id=p_actor and m.status='active' and m.role in ('registrar','system_administrator','admissions_officer') and o.status='active') then raise insufficient_privilege;end if;
 select * into n from public.parent_notices where organization_id=p_org and id=p_notice for update;
 if not found then raise insufficient_privilege;end if;
 select timezone into tz from public.organizations where id=p_org;
 if now()<n.not_before or public.parent_next_window(now(),tz)>now() then return jsonb_build_object('status','deferred');end if;
 for d in select o.id,o.link_id from public.parent_email_outbox o where o.organization_id=p_org and o.notice_id=n.id and o.state='pending_provider' order by o.link_id loop
  select * into l from public.guardian_links where organization_id=p_org and id=d.link_id for update;
  select u.email into mail from auth.users u where u.id=l.guardian_id and u.email_confirmed_at is not null;
  st:=case when not public.parent_guardian_valid(p_org,l.id) then 'skipped_link'
    when not public.parent_consent(p_org,l.id,n.topic) or not public.parent_email_granted(p_org,l.id) then 'skipped_consent'
    when mail is null then 'skipped_email' else 'pending_provider' end;
  if st<>'pending_provider' then update public.parent_email_outbox set state=st,checked_at=now() where id=d.id and state='pending_provider';continue;end if;
  if lower(mail)<>lower(trim(p_allowed_email)) then continue;end if;
  -- The actual recipient must have independently opted in; never redirect a notice to an unrelated address.
  attempt:=gen_random_uuid();
  update public.parent_email_outbox set state='sending',attempt_id=attempt,dispatch_actor=p_actor,checked_at=now() where id=d.id and state='pending_provider';
  if found then
   insert into public.audit_events(organization_id,actor_id,action,object_type,object_id,request_id) values(p_org,p_actor,'parent.email_claimed','parent_notice',n.id,gen_random_uuid()::text);
   return jsonb_build_object('status','claimed','id',d.id,'attempt',attempt,'email',mail);
  end if;
 end loop;
 return jsonb_build_object('status','no_eligible_test_recipient');
end $$;
create function public.parent_email_finish(p_id uuid,p_attempt uuid,p_state text,p_provider_ref text default null) returns boolean
language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare d public.parent_email_outbox%rowtype;
begin
 if p_state is null or p_state not in ('provider_accepted','failed','uncertain') or (p_state='provider_accepted' and (p_provider_ref is null or length(p_provider_ref) not between 1 and 200)) then raise invalid_parameter_value;end if;
 update public.parent_email_outbox set state=p_state,provider_reference=case when p_state='provider_accepted' then p_provider_ref else null end,checked_at=now()
 where id=p_id and attempt_id=p_attempt and state='sending' returning * into d;
 if not found then return false;end if;
 insert into public.audit_events(organization_id,actor_id,action,object_type,object_id,after_json,request_id) values(d.organization_id,d.dispatch_actor,'parent.email_result','parent_notice',d.notice_id,jsonb_build_object('state',p_state),gen_random_uuid()::text);
 return true;
end $$;
revoke all on function public.parent_email_claim(uuid,uuid,uuid,text),public.parent_email_finish(uuid,uuid,text,text) from public,anon,authenticated;
grant execute on function public.parent_email_claim(uuid,uuid,uuid,text),public.parent_email_finish(uuid,uuid,text,text) to service_role;
