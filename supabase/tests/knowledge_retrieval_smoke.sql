do $test$
declare org uuid:='11111111-1111-4111-8111-111111111111'; s uuid:=gen_random_uuid(); staff uuid:=gen_random_uuid(); i integer;
begin
 begin
 insert into auth.users(id,email,aud,role,email_confirmed_at) select x,x||'@example.invalid','authenticated','authenticated',now() from unnest(array[s,staff]) x;
 insert into public.organization_memberships(organization_id,user_id,role) values(org,s,'student'),(org,staff,'registrar');
 perform set_config('request.jwt.claims',jsonb_build_object('sub',s,'role','authenticated','app_metadata',jsonb_build_object('active_organization_id',org))::text,true);
 execute 'set local role authenticated';
 if not exists(select 1 from public.knowledge_retrieve('Can I get my tuition back?') where policy_title='Demo fee policy' and coverage=1) then raise exception 'Natural language retrieval failed';end if;
 if not exists(select 1 from public.knowledge_retrieve('tuition reimbursement') where policy_title='Demo fee policy') then raise exception 'Synonym failed';end if;
 if exists(select 1 from public.knowledge_retrieve('staff workload')) then raise exception 'Staff-only leak';end if;
 if exists(select 1 from public.knowledge_retrieve('helicopter parking')) then raise exception 'Unknown query did not abstain';end if;
 for i in 1..5 loop if not public.knowledge_reserve_model_call() then raise exception 'Quota premature';end if;end loop;
 if public.knowledge_reserve_model_call() then raise exception 'Quota bypass';end if;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',staff,'role','authenticated','app_metadata',jsonb_build_object('active_organization_id',org))::text,true);
 if not exists(select 1 from public.knowledge_retrieve('staff workload')) then raise exception 'Staff retrieval failed';end if;
 if not public.knowledge_reserve_model_call() then raise exception 'User quota not isolated';end if;
 execute 'reset role';
 raise exception using errcode='PZ008',message='Rollback successful fixture';
 exception when sqlstate 'PZ008' then null;
 end;
end $test$;
select 'PASS: natural-language retrieval, synonym matching, role filtering, abstention and user quota; rolled back' as result;
