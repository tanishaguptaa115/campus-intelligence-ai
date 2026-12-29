do $test$
declare org uuid:='11111111-1111-4111-8111-111111111111'; staff uuid:=gen_random_uuid(); learner uuid:=gen_random_uuid(); a uuid:=gen_random_uuid(); b uuid:=gen_random_uuid(); sec uuid; prog uuid; term uuid; denied boolean:=false;
begin
 begin
 select id,programme_id,academic_term_id into sec,prog,term from public.sections where organization_id=org limit 1;
 if sec is null then raise exception 'Demo catalog required';end if;
 insert into auth.users(id,email,aud,role,email_confirmed_at) select x,x||'@example.invalid','authenticated','authenticated',now() from unnest(array[staff,learner]) x;
 insert into public.organization_memberships(organization_id,user_id,role) values(org,staff,'registrar'),(org,learner,'student');
 insert into public.admission_applications(id,organization_id,programme_id,academic_term_id,applicant_name,contact_email,status,created_by,updated_by) values(a,org,prog,term,'Synthetic expired','expired@example.invalid','offered',staff,staff),(b,org,prog,term,'Synthetic accepted','accepted@example.invalid','accepted',staff,staff);
 insert into public.admission_seat_holds(organization_id,application_id,section_id,reply_by,status,created_by) values(org,a,sec,now()-interval '1 day','held',staff),(org,b,sec,now()-interval '1 day','accepted',staff);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',staff,'role','authenticated','app_metadata',jsonb_build_object('active_organization_id',org))::text,true);
 execute 'set local role authenticated';
 if public.expire_admission_offers()<>1 then raise exception 'Expected one expired offer';end if;
 if public.expire_admission_offers()<>0 then raise exception 'Expiry not idempotent';end if;
 if (select status from public.admission_applications where id=a)<>'expired' or (select status from public.admission_seat_holds where application_id=a)<>'released' or (select status from public.admission_seat_holds where application_id=b)<>'accepted' then raise exception 'Invalid expiry result';end if;
 if not exists(select 1 from public.knowledge_search('staff workload')) then raise exception 'Staff search failed';end if;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',learner,'role','authenticated','app_metadata',jsonb_build_object('active_organization_id',org))::text,true);
 if exists(select 1 from public.knowledge_search('staff workload')) then raise exception 'Staff policy leaked';end if;
 if not exists(select 1 from public.knowledge_search('tuition refund')) then raise exception 'Student policy missing';end if;
 if exists(select 1 from public.knowledge_search('helicopter parking')) then raise exception 'Unknown query did not abstain';end if;
 begin perform public.expire_admission_offers();exception when insufficient_privilege then denied:=true;end;
 if not denied then raise exception 'Unauthorized expiry';end if;
 execute 'reset role';
 raise exception using errcode='PZ006',message='Rollback successful fixture';
 exception when sqlstate 'PZ006' then null;
 end;
end $test$;
select 'PASS: expiry, idempotence, accepted hold unchanged, role isolation and unknown query; fixtures rolled back' as result;
