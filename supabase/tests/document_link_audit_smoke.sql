-- Requires a persistent synthetic demo application with attached evidence.
-- Test uses role/JWT simulation; no actual signed link is created.
do $test$
declare org uuid:='11111111-1111-4111-8111-111111111111'; applicant uuid; staff uuid; accounts uuid; other uuid:=gen_random_uuid(); path text; doc uuid; started timestamptz:=now();
begin
 begin
 select a.applicant_user_id,d.object_path,d.id into applicant,path,doc
 from public.admission_applications a join public.admission_documents d on d.application_id=a.id and d.organization_id=a.organization_id
 where a.organization_id=org and a.applicant_name like 'Synthetic Demo Student %' and a.applicant_user_id is not null limit 1;
 select user_id into staff from public.organization_memberships where organization_id=org and role='registrar' and status='active' limit 1;
 select user_id into accounts from public.organization_memberships where organization_id=org and role='accounts_officer' and status='active' limit 1;
 if applicant is null or path is null or staff is null or accounts is null then raise exception 'Run synthetic demo first';end if;
 insert into auth.users(id,email,aud,role,email_confirmed_at) values(other,other||'@example.invalid','authenticated','authenticated',now());
 insert into public.organization_memberships(organization_id,user_id,role) values(org,other,'applicant');
 perform set_config('request.jwt.claims',jsonb_build_object('sub',applicant,'role','authenticated','app_metadata',jsonb_build_object('active_organization_id',org))::text,true);
 execute 'set local role authenticated';
 if not public.request_admission_document_link(path) then raise exception 'Owner denied';end if;
 if not exists(select 1 from storage.objects where bucket_id='admission-documents' and name=path) then raise exception 'Owner RLS blocked existing object';end if;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',other,'role','authenticated','app_metadata',jsonb_build_object('active_organization_id',org))::text,true);
 if public.request_admission_document_link(path) then raise exception 'Cross-applicant authorization leaked';end if;
 if exists(select 1 from storage.objects where bucket_id='admission-documents' and name=path) then raise exception 'Cross-applicant Storage RLS leaked object';end if;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',accounts,'role','authenticated','app_metadata',jsonb_build_object('active_organization_id',org))::text,true);
 if public.request_admission_document_link(path) then raise exception 'Accounts authorization leaked';end if;
 if exists(select 1 from storage.objects where bucket_id='admission-documents' and name=path) then raise exception 'Accounts Storage RLS leaked object';end if;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',staff,'role','authenticated','app_metadata',jsonb_build_object('active_organization_id',org))::text,true);
 if not public.request_admission_document_link(path) then raise exception 'Registrar denied';end if;
 if public.request_admission_document_link('invalid-synthetic-path') then raise exception 'Invalid path accepted';end if;
 execute 'reset role';
 if (select count(*) from public.audit_events where organization_id=org and occurred_at>=started and actor_id in (applicant,staff) and action='admission.document_link_requested' and object_id=doc)<>2 then raise exception 'Missing allow audit';end if;
 if (select count(*) from public.audit_events where organization_id=org and occurred_at>=started and actor_id in (other,accounts,staff) and action='admission.document_link_denied' and object_id is null and after_json='{"authorized":false}'::jsonb)<>3 then raise exception 'Missing or unsafe deny audit';end if;
 raise exception using errcode='PZ007',message='Rollback successful fixture';
 exception when sqlstate 'PZ007' then null;
 end;
end $test$;
