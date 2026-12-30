-- Read-only checks for the pre-existing Aster synthetic demo (not a fresh-db fixture).
-- Run as database owner inside a rollback transaction; no credentials are used or printed.
begin;
do $$
declare org uuid:='11111111-1111-4111-8111-111111111111'; app uuid; other_app uuid; applicant uuid; teacher uuid; guardian uuid; accounts uuid; ledger jsonb; schedule jsonb; g jsonb;
begin
 if not exists(select 1 from public.organizations where id=org and name='Aster Demo University') then raise exception 'Dedicated demo campus required'; end if;
 select id,applicant_user_id into strict app,applicant from public.admission_applications where organization_id=org and applicant_name like 'Synthetic Demo Student %' and status='enrolled';
 select id into strict other_app from public.admission_applications where organization_id=org and applicant_user_id is distinct from applicant and applicant_name like 'Synthetic Race Applicant %' limit 1;
 select user_id into strict teacher from public.organization_memberships where organization_id=org and role='teacher' and status='active';
 select user_id into strict guardian from public.organization_memberships where organization_id=org and role='guardian' and status='active';
 select user_id into strict accounts from public.organization_memberships where organization_id=org and role='accounts_officer' and status='active';
 execute 'set local role authenticated';
 perform set_config('request.jwt.claims',jsonb_build_object('sub',applicant,'role','authenticated','app_metadata',jsonb_build_object('active_organization_id',org))::text,true);
 ledger:=public.applicant_fee_summary(app);
 if (ledger->>'total_paise')::bigint is distinct from 5720000 or jsonb_array_length(ledger->'installments') is distinct from 3 or (ledger->'installments'->0->>'paid_paise')::bigint is distinct from 2860000 or jsonb_array_length(ledger->'installments'->0->'receipts') is distinct from 1 then raise exception 'Applicant fee ledger mismatch'; end if;
 begin perform public.applicant_fee_summary(other_app);raise exception 'Applicant accessed unrelated fee record';exception when insufficient_privilege then null;end;
 begin perform public.teacher_published_schedule();raise exception 'Applicant accessed teacher schedule';exception when insufficient_privilege then null;end;
 if jsonb_array_length(public.applicant_portal_data()->'applications') is distinct from 1 then raise exception 'Applicant scope mismatch';end if;
 if exists(select 1 from public.knowledge_retrieve('staff workload') x where x.policy_title ilike '%staff%') then raise exception 'Staff-only policy leaked';end if;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',teacher,'role','authenticated','app_metadata',jsonb_build_object('active_organization_id',org))::text,true);
 schedule:=public.teacher_published_schedule();
 if schedule->'profile' is null or jsonb_array_length(schedule->'terms'->0->'meetings') is distinct from 2 or (schedule->'profile'->>'max_weekly_hours')::numeric is distinct from 18 then raise exception 'Teacher schedule mismatch';end if;
 if (select sum((x->>'duration')::int) from jsonb_array_elements(schedule->'terms'->0->'meetings') x) is distinct from 120::bigint then raise exception 'Teacher workload mismatch';end if;
 begin perform public.applicant_fee_summary(app);raise exception 'Teacher accessed applicant finance';exception when insufficient_privilege then null;end;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',guardian,'role','authenticated','app_metadata',jsonb_build_object('active_organization_id',org))::text,true);
 g:=public.parent_inbox();
 if jsonb_array_length(g->'links') is distinct from 1 or (g->'links'->0->>'valid')::boolean is distinct from true or (g->'links'->0->>'consent')::boolean is distinct from true then raise exception 'Guardian link mismatch';end if;
 begin perform public.teacher_published_schedule();raise exception 'Guardian accessed teacher schedule';exception when insufficient_privilege then null;end;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',accounts,'role','authenticated','app_metadata',jsonb_build_object('active_organization_id',org))::text,true);
 begin perform public.applicant_fee_summary(app);raise exception 'Accounts accessed applicant-only RPC';exception when insufficient_privilege then null;end;
 execute 'reset role';
 if has_function_privilege('anon','public.applicant_fee_summary(uuid)','EXECUTE') or has_function_privilege('anon','public.teacher_published_schedule()','EXECUTE') then raise exception 'Anonymous grants leaked';end if;
end $$;
rollback;
