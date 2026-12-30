-- Seeded demo tenant only; all temporary identities and records rolled back.
do $test$
declare
 org uuid:='11111111-1111-4111-8111-111111111111'; prog uuid:='33333333-3333-4333-8333-333333333333'; term uuid:='44444444-4444-4444-8444-444444444444'; sec uuid:='66666666-6666-4666-8666-666666666666';
 officer uuid:=gen_random_uuid(); reg uuid:=gen_random_uuid(); g uuid; app uuid; en uuid; lid uuid; links uuid[]:='{}'; guardians uuid[]:='{}'; nid uuid; res jsonb; denied bool;
begin
 begin
 insert into auth.users(id,email,aud,role) select id,id||'@example.invalid','authenticated','authenticated' from unnest(array[officer,reg]) id;
 insert into public.organization_memberships(organization_id,user_id,role) values(org,officer,'admissions_officer'),(org,reg,'registrar');
 -- Use a daytime timezone solely within the rollback fixture.
 update public.organizations set timezone=case when public.parent_next_window(now(),'UTC')=now() then 'UTC' when public.parent_next_window(now(),'Asia/Kolkata')=now() then 'Asia/Kolkata' else 'Pacific/Honolulu' end where id=org;
 for i in 1..34 loop
 g:=gen_random_uuid();app:=gen_random_uuid();en:=gen_random_uuid();
 insert into auth.users(id,email,aud,role,email_confirmed_at) values(g,g||'@example.invalid','authenticated','authenticated',case when i<=3 then now() else null end);
 insert into public.organization_memberships(organization_id,user_id,role) values(org,g,'guardian');
 insert into public.admission_applications(id,organization_id,programme_id,academic_term_id,applicant_name,contact_email,status,created_by,updated_by) values(app,org,prog,term,'Synthetic student '||i,app||'@example.invalid','enrolled',officer,officer);
 insert into public.student_enrollments(id,organization_id,application_id,section_id,enrolled_by) values(en,org,app,sec,officer);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',officer,'role','authenticated','app_metadata',jsonb_build_object('active_organization_id',org))::text,true);
 execute 'set local role authenticated';
 lid:=public.parent_create_link(en,g,current_date+30,'Synthetic authorization reference');
 links:=array_append(links,lid);guardians:=array_append(guardians,g);
 if i<=32 then
 perform set_config('request.jwt.claims',jsonb_build_object('sub',reg,'role','authenticated','app_metadata',jsonb_build_object('active_organization_id',org))::text,true);
 perform public.parent_verify_link(lid,true);
 end if;
 if i<=29 then
 perform set_config('request.jwt.claims',jsonb_build_object('sub',g,'role','authenticated','app_metadata',jsonb_build_object('active_organization_id',org))::text,true);
 perform public.parent_set_consent(lid,true);
 if i<=3 then perform public.parent_set_email_consent(lid,true);end if;
 end if;
 execute 'reset role';
 end loop;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',officer,'role','authenticated','app_metadata',jsonb_build_object('active_organization_id',org))::text,true);
 execute 'set local role authenticated';
 res:=public.parent_preview(sec);
 if (res->>'students')::int<>34 or (res->>'eligible')::int<>29 or (res->>'no_consent')::int<>3 or (res->>'unverified_or_expired')::int<>2 then raise exception 'Preview wrong: %',res; end if;
 nid:=public.parent_queue(sec);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',guardians[1],'role','authenticated','app_metadata',jsonb_build_object('active_organization_id',org))::text,true);
 res:=public.parent_inbox();
 if jsonb_array_length(res->'links')<>1 then raise exception 'Guardian scope leak'; end if;
 denied:=false;begin perform public.parent_set_consent(links[2],false);exception when raise_exception then denied:=true;end;
 if not denied then raise exception 'Cross-guardian consent allowed'; end if;
 perform public.parent_set_consent(links[1],false);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',officer,'role','authenticated','app_metadata',jsonb_build_object('active_organization_id',org))::text,true);
 res:=public.parent_process(nid);
 if (res->>'delivered')::int<>28 or (res->>'skipped')::int<>1 then raise exception 'Delivery recheck wrong: %',res; end if;
 res:=public.parent_email_prepare(nid);
 if (res->'counts'->>'pending_provider')::int<>2 or (res->'counts'->>'skipped_consent')::int<>26 then raise exception 'Email outbox wrong: %',res; end if;
 res:=public.parent_email_prepare(nid);
 if (res->'counts'->>'pending_provider')::int<>2 then raise exception 'Duplicate outbox';end if;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',guardians[2],'role','authenticated','app_metadata',jsonb_build_object('active_organization_id',org))::text,true);
 denied:=false;begin perform public.parent_set_email_consent(links[3],false);exception when insufficient_privilege then denied:=true;end;if not denied then raise exception 'Cross-guardian email consent';end if;
 perform public.parent_set_email_consent(links[2],false);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',officer,'role','authenticated','app_metadata',jsonb_build_object('active_organization_id',org))::text,true);
 res:=public.parent_email_prepare(nid);
 if (res->'counts'->>'pending_provider')::int<>1 or (res->'counts'->>'skipped_consent')::int<>27 then raise exception 'Email withdrawal not respected: %',res;end if;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',guardians[1],'role','authenticated','app_metadata',jsonb_build_object('active_organization_id',org))::text,true);
 if jsonb_array_length(public.parent_inbox()->'notices')<>0 then raise exception 'Withdrawn guardian saw notice'; end if;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',guardians[2],'role','authenticated','app_metadata',jsonb_build_object('active_organization_id',org))::text,true);
 if jsonb_array_length(public.parent_inbox()->'notices')<>1 then raise exception 'Permitted guardian did not see notice'; end if;
 execute 'reset role';
 execute 'set local role service_role';
 res:=public.parent_email_claim(org,nid,officer,guardians[2]||'@example.invalid');
 if res->>'status'<>'no_eligible_test_recipient' then raise exception 'Withdrawn recipient claimed';end if;
 res:=public.parent_email_claim(org,nid,officer,guardians[3]||'@example.invalid');
 if res->>'status'<>'claimed' then raise exception 'Eligible claim failed: %',res;end if;
 if not public.parent_email_finish((res->>'id')::uuid,(res->>'attempt')::uuid,'provider_accepted','fictional-provider-id') then raise exception 'Finish failed';end if;
 if public.parent_email_finish((res->>'id')::uuid,(res->>'attempt')::uuid,'provider_accepted','duplicate') then raise exception 'Duplicate finish';end if;
 res:=public.parent_email_claim(org,nid,officer,guardians[3]||'@example.invalid');
 if res->>'status'<>'no_eligible_test_recipient' then raise exception 'Duplicate claim';end if;
 execute 'reset role';
 if not exists(select 1 from public.parent_deliveries where notice_id=nid and link_id=links[1] and status='skipped_consent') then raise exception 'Missing skipped_consent'; end if;
 if public.parent_next_window('2026-12-29 21:30:00+05:30','Asia/Kolkata')<>'2026-12-30 08:00:00+05:30'::timestamptz then raise exception 'Quiet hour calculation failed'; end if;
 raise exception using errcode='PZ003',message='Rollback successful ParentConnect fixture';
 exception when sqlstate 'PZ003' then null;
 end;
end $test$;
select 'PASS: consent recheck, allowlisted claim, provider-result recording, duplicate claim/finish blocked; rolled back (no email sent)' as result;
