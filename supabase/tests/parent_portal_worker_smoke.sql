-- Persistent synthetic demo only; roll back time-window and delivery effects.
do $test$
declare org uuid:='11111111-1111-4111-8111-111111111111'; nid uuid; guardian uuid; denied boolean:=false;
begin
 begin
 select n.id,l.guardian_id into nid,guardian from public.parent_notices n
 join public.parent_deliveries d on d.notice_id=n.id and d.status='queued'
 join public.guardian_links l on l.id=d.link_id
 where n.organization_id=org limit 1;
 if nid is null then raise exception 'Queued synthetic notice required';end if;
 update public.organizations set timezone=case when public.parent_next_window(now(),'UTC')=now() then 'UTC' when public.parent_next_window(now(),'Asia/Kolkata')=now() then 'Asia/Kolkata' else 'Pacific/Honolulu' end where id=org;
 update public.parent_notices set not_before=now()-interval '1 minute' where id=nid;
 if public.parent_portal_delivery_worker()<1 then raise exception 'Worker did not process eligible notice';end if;
 if not exists(select 1 from public.parent_deliveries where notice_id=nid and status='delivered') then raise exception 'Delivery missing';end if;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',guardian,'role','authenticated','app_metadata',jsonb_build_object('active_organization_id',org))::text,true);
 execute 'set local role authenticated';
 if jsonb_array_length(public.parent_inbox()->'notices')<1 then raise exception 'Guardian inbox missing delivery';end if;
 begin perform public.parent_portal_delivery_worker();exception when insufficient_privilege then denied:=true;end;
 if not denied then raise exception 'Worker accessible to guardian';end if;
 execute 'reset role';
 raise exception using errcode='PZ009',message='Rollback successful fixture';
 exception when sqlstate 'PZ009' then null;
 end;
end $test$;
