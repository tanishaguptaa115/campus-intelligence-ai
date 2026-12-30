do $test$
declare org uuid:='11111111-1111-4111-8111-111111111111'; editor uuid:=gen_random_uuid(); reviewer uuid:=gen_random_uuid(); student uuid:=gen_random_uuid(); first_id uuid; second_id uuid; third_id uuid; self_id uuid; denied boolean;
begin
 begin
 insert into auth.users(id,email,aud,role,email_confirmed_at) select x,x||'@example.invalid','authenticated','authenticated',now() from unnest(array[editor,reviewer,student]) x;
 insert into public.organization_memberships(organization_id,user_id,role) values(org,editor,'campus_administrator'),(org,reviewer,'registrar'),(org,student,'student');
 execute 'set local role authenticated';
 perform set_config('request.jwt.claims',jsonb_build_object('sub',editor,'role','authenticated','app_metadata',jsonb_build_object('active_organization_id',org))::text,true);
 first_id:=public.knowledge_submit('fixture-policy','Fixture policy','Synthetic handbook','Campus office',current_date,array['student'],jsonb_build_array(jsonb_build_object('section','1','body','quartz eligibility rules')),true);
 denied:=false;
 begin perform public.knowledge_review(first_id,true,null);exception when insufficient_privilege then denied:=true;end;
 if not denied then raise exception 'Editor approved draft';end if;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',student,'role','authenticated','app_metadata',jsonb_build_object('active_organization_id',org))::text,true);
 if exists(select 1 from public.knowledge_search('quartz eligibility')) then raise exception 'Draft visible';end if;
 denied:=false;begin perform public.knowledge_admin_list(0);exception when insufficient_privilege then denied:=true;end;if not denied then raise exception 'Student can list private drafts';end if;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',reviewer,'role','authenticated','app_metadata',jsonb_build_object('active_organization_id',org))::text,true);
 perform public.knowledge_review(first_id,true,null);
 self_id:=public.knowledge_submit('fixture-self','Self review fixture','Synthetic','Campus office',current_date,array['student'],'[{"section":"1","body":"Self approval fixture"}]'::jsonb,true);
 denied:=false;begin perform public.knowledge_review(self_id,true,null);exception when invalid_parameter_value then denied:=true;end;if not denied then raise exception 'Self approval permitted';end if;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',editor,'role','authenticated','app_metadata',jsonb_build_object('active_organization_id',org))::text,true);
 second_id:=public.knowledge_submit('fixture-policy','Fixture policy','Synthetic handbook','Campus office',current_date+1,array['student'],'[{"section":"2","body":"opal eligibility rules"}]'::jsonb,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',reviewer,'role','authenticated','app_metadata',jsonb_build_object('active_organization_id',org))::text,true);
 perform public.knowledge_review(second_id,true,null);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',editor,'role','authenticated','app_metadata',jsonb_build_object('active_organization_id',org))::text,true);
 third_id:=public.knowledge_submit('fixture-policy','Fixture policy','Synthetic handbook','Campus office',current_date+2,array['student'],'[{"section":"3","body":"zircon eligibility rules"}]'::jsonb,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',reviewer,'role','authenticated','app_metadata',jsonb_build_object('active_organization_id',org))::text,true);
 perform public.knowledge_review(third_id,false,'Synthetic review rejection');
 perform set_config('request.jwt.claims',jsonb_build_object('sub',student,'role','authenticated','app_metadata',jsonb_build_object('active_organization_id',org))::text,true);
 if not exists(select 1 from public.knowledge_search('quartz eligibility')) or exists(select 1 from public.knowledge_search('opal eligibility')) or exists(select 1 from public.knowledge_search('zircon eligibility')) then raise exception 'Effective date or state filter failed';end if;
 execute 'reset role';
 if (select valid_to from public.knowledge_policies where id=first_id) is distinct from current_date+1 then raise exception 'Version transition incorrect';end if;
 if (select state from public.knowledge_policies where id=third_id)<>'rejected' then raise exception 'Rejection not persisted';end if;
 if (select count(*) from public.audit_events where object_id in (first_id,second_id,third_id) and action like 'knowledge.%')<>6 then raise exception 'Audit event count wrong';end if;
 raise exception using errcode='PZ007',message='Rollback successful fixture';
 exception when sqlstate 'PZ007' then null;
 end;
end $test$;
select 'PASS: independent review, draft invisibility, role checks, scheduled version handoff, rejection and audit; fixtures rolled back' as result;
