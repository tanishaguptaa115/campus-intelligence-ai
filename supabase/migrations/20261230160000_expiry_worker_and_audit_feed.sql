-- System events must be distinguishable from human decisions.
alter table public.audit_events add column actor_type text not null default 'user';
alter table public.audit_events alter column actor_id drop not null;
alter table public.audit_events add constraint audit_actor_identity_check
 check ((actor_type='user' and actor_id is not null)
     or (actor_type='system' and actor_id is null and action='admission.offer_expired'));
create index admission_held_deadline_idx on public.admission_seat_holds(reply_by,organization_id,application_id) where status='held';

-- Database-owner-only maintenance; not an authenticated REST RPC.
create function public.expire_admission_offers_worker() returns integer
language plpgsql security definer set search_path=pg_catalog,public as $$
declare a record; n integer:=0;
begin
 for a in select ap.id,ap.organization_id from public.admission_applications ap
 where ap.status='offered'
 and exists(select 1 from public.organizations o where o.id=ap.organization_id and o.status='active')
 and exists(select 1 from public.admission_seat_holds h where h.organization_id=ap.organization_id and h.application_id=ap.id and h.status='held' and h.reply_by<=now())
 order by ap.id limit 500 for update of ap skip locked loop
   update public.admission_seat_holds set status='released'
    where organization_id=a.organization_id and application_id=a.id and status='held' and reply_by<=now();
   if found then
     -- Retain last human updated_by; system transition is attributed explicitly in audit.
     update public.admission_applications set status='expired',version=version+1,updated_at=now()
      where organization_id=a.organization_id and id=a.id;
     insert into public.audit_events(organization_id,actor_id,actor_type,action,object_type,object_id,after_json,request_id)
     values(a.organization_id,null,'system','admission.offer_expired','admission_application',a.id,jsonb_build_object('status','expired','source','scheduled_worker'),gen_random_uuid()::text);
     n:=n+1;
   end if;
 end loop;
 return n;
end $$;
revoke all on function public.expire_admission_offers_worker() from public,anon,authenticated,service_role;

-- Minimal metadata only; never return before/after JSON, filenames or evidence.
create function public.campus_audit_feed(p_limit integer default 100) returns table(
 id uuid,occurred_at timestamptz,actor_id uuid,actor_type text,action text,object_type text,object_id uuid,request_id text)
 language plpgsql stable security definer set search_path=pg_catalog,public,auth as $$
declare org uuid:=public.current_organization_id();
begin
 if not coalesce(public.has_org_role(org,array['registrar','system_administrator']),false) then raise insufficient_privilege; end if;
 return query select a.id,a.occurred_at,a.actor_id,a.actor_type,a.action,a.object_type,a.object_id,a.request_id
 from public.audit_events a where a.organization_id=org
 order by a.occurred_at desc,a.id desc limit greatest(1,least(coalesce(p_limit,100),200));
end $$;
revoke all on function public.campus_audit_feed(integer) from public,anon,authenticated,service_role;
grant execute on function public.campus_audit_feed(integer) to authenticated;
