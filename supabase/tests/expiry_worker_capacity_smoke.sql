-- Requires the persistent synthetic one-seat race fixture; rolls back all changes.
do $test$
declare org uuid:='11111111-1111-4111-8111-111111111111'; sec uuid; original uuid; contender uuid; v integer; registrar uuid; accounts uuid; denied boolean:=false; result jsonb;
begin
 begin
 select id into sec from public.sections where organization_id=org and name='Synthetic last-seat race' and capacity=1 limit 1;
 select h.application_id into original from public.admission_seat_holds h where h.organization_id=org and h.section_id=sec and h.status='held';
 select a.id,a.version into contender,v from public.admission_applications a where a.organization_id=org and a.contact_email like 'race-%@example.invalid' and a.status='documents_verified' and a.id<>original limit 1;
 select user_id into registrar from public.organization_memberships where organization_id=org and role='registrar' and status='active' limit 1;
 select user_id into accounts from public.organization_memberships where organization_id=org and role='accounts_officer' and status='active' limit 1;
 if sec is null or original is null or contender is null or registrar is null or accounts is null then raise exception 'Persistent race demo fixture required';end if;
 update public.admission_seat_holds set reply_by=now()-interval '1 minute' where organization_id=org and application_id=original and status='held';
 if public.expire_admission_offers_worker()<1 then raise exception 'Worker found no expired synthetic hold';end if;
 if (select status from public.admission_applications where id=original)<>'expired' or (select status from public.admission_seat_holds where application_id=original)<>'released' then raise exception 'Worker failed expiry';end if;
 if not exists(select 1 from public.audit_events where organization_id=org and actor_type='system' and actor_id is null and action='admission.offer_expired' and object_id=original) then raise exception 'System audit missing';end if;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',registrar,'role','authenticated','app_metadata',jsonb_build_object('active_organization_id',org))::text,true);
 execute 'set local role authenticated';
 begin perform public.expire_admission_offers_worker();exception when insufficient_privilege then denied:=true;end;
 if not denied then raise exception 'Authenticated worker access';end if;
 result:=public.issue_admission_offer(contender,v,sec,now()+interval '1 day');
 if result->>'status'<>'offered' then raise exception 'Expired seat not available';end if;
 if (select count(*) from public.admission_seat_holds where organization_id=org and section_id=sec and status='held' and reply_by>now())<>1 then raise exception 'Incorrect active hold count';end if;
 if not exists(select 1 from public.campus_audit_feed(200) a where a.actor_type='system' and a.object_id=original) then raise exception 'Registrar audit missing';end if;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',accounts,'role','authenticated','app_metadata',jsonb_build_object('active_organization_id',org))::text,true);
 denied:=false;
 begin perform public.campus_audit_feed(10);exception when insufficient_privilege then denied:=true;end;
 if not denied then raise exception 'Accounts audit leaked';end if;
 execute 'reset role';
 raise exception using errcode='PZ008',message='Rollback successful fixture';
 exception when sqlstate 'PZ008' then null;
 end;
end $test$;
