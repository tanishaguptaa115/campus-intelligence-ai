-- Process already authorized in-app notices only. Never invokes an email provider.
create function public.parent_process_internal(org uuid,p_notice uuid) returns jsonb language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare n public.parent_notices%rowtype; d record; l public.guardian_links%rowtype; next_status text; tz text; delivered int:=0; skipped int:=0;
begin
 if not exists(select 1 from public.organizations where id=org and status='active') then raise insufficient_privilege; end if;
 -- Serialize delivery limits across notices in the same organization.
 perform 1 from public.organizations where id=org for update;
 select * into n from public.parent_notices where organization_id=org and id=p_notice for update;
 if not found then raise exception 'Notice unavailable'; end if;
 select timezone into tz from public.organizations where id=org;
 if now()<n.not_before or public.parent_next_window(now(),tz)>now() then return jsonb_build_object('deferred',true,'not_before',greatest(n.not_before,public.parent_next_window(now(),tz))); end if;
 for d in select * from public.parent_deliveries where organization_id=org and notice_id=n.id and status='queued' order by id for update loop
 select * into l from public.guardian_links where organization_id=org and id=d.link_id for update;
 if not public.parent_guardian_valid(org,l.id) then next_status:='skipped_link';
 elsif not public.parent_consent(org,l.id,n.topic) then next_status:='skipped_consent';
 elsif (select count(*) from public.parent_deliveries x join public.guardian_links y on y.organization_id=x.organization_id and y.id=x.link_id where x.organization_id=org and y.guardian_id=l.guardian_id and x.status='delivered' and x.processed_at>=now()-interval '7 days')>=3 then next_status:='skipped_limit';
 else next_status:='delivered'; end if;
 update public.parent_deliveries set status=next_status,processed_at=now() where id=d.id;
 if next_status='delivered' then delivered:=delivered+1; else skipped:=skipped+1; end if;
 end loop;
 return jsonb_build_object('delivered',delivered,'skipped',skipped,'deferred',false);
end $$;
revoke all on function public.parent_process_internal(uuid,uuid) from public,anon,authenticated,service_role;
create or replace function public.parent_process(p_notice uuid) returns jsonb language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare org uuid:=public.current_organization_id();
begin
 if not coalesce(public.parent_staff(org),false) then raise exception 'Staff only' using errcode='42501'; end if;
 return public.parent_process_internal(org,p_notice);
end $$;
create function public.parent_portal_delivery_worker() returns integer
language plpgsql security definer set search_path=pg_catalog,public as $$
declare n record; processed integer:=0;
begin
 for n in select p.id,p.organization_id from public.parent_notices p
 join public.organizations o on o.id=p.organization_id and o.status='active'
 where p.not_before<=now() and public.parent_next_window(now(),o.timezone)<=now()
 and exists(select 1 from public.parent_deliveries d where d.organization_id=p.organization_id and d.notice_id=p.id and d.status='queued')
 order by p.not_before,p.id limit 100 loop
   perform public.parent_process_internal(n.organization_id,n.id);
   processed:=processed+1;
 end loop;
 return processed;
end $$;
revoke all on function public.parent_portal_delivery_worker() from public,anon,authenticated,service_role;
select cron.schedule('campus-parent-portal-delivery','*/5 * * * *','select public.parent_portal_delivery_worker()');
