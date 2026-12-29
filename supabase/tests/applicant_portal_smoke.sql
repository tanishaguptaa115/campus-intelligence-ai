-- Seeded demo only. Rollback-only storage metadata fixtures; no actual files transferred.
do $test$
declare org uuid:='11111111-1111-4111-8111-111111111111'; prog uuid:='33333333-3333-4333-8333-333333333333'; term uuid:='44444444-4444-4444-8444-444444444444'; sec uuid:='66666666-6666-4666-8666-666666666666';
 applicant uuid:=gen_random_uuid(); outsider uuid:=gen_random_uuid(); reg uuid:=gen_random_uuid(); a uuid; b uuid; did uuid; path text; first_path text; doc record; result jsonb; ver int; denied bool;
begin
 begin
 insert into auth.users(id,email,aud,role,email_confirmed_at) select id,id||'@example.invalid','authenticated','authenticated',now() from unnest(array[applicant,outsider,reg]) id;
 insert into public.organization_memberships(organization_id,user_id,role) values(org,applicant,'applicant'),(org,outsider,'applicant'),(org,reg,'registrar');
 perform set_config('request.jwt.claims',jsonb_build_object('sub',applicant,'role','authenticated','app_metadata',jsonb_build_object('active_organization_id',org))::text,true);
 execute 'set local role authenticated';
 a:=public.applicant_create(prog,term,'Synthetic applicant',(current_date-interval '17 years')::date,71.4);
 result:=public.applicant_portal_data();
 if jsonb_array_length(result->'applications')<>1 or jsonb_array_length(result->'applications'->0->'documents')<>4 then raise exception 'Checklist or ownership mismatch: %', result;end if;
 if exists(select 1 from public.faculty_profiles) or exists(select 1 from public.sections where organization_id=org) then raise exception 'Applicant can read internal tables'; end if;
 denied:=false;begin perform public.applicant_create(prog,term,'Duplicate',(current_date-interval '17 years')::date,71.4);exception when unique_violation then denied:=true;end;
 if not denied then raise exception 'Duplicate application accepted'; end if;
 for doc in select value->>'type' as typ from jsonb_array_elements(result->'applications'->0->'documents') loop
 path:=org||'/'||a||'/'||gen_random_uuid()||'.pdf';
 insert into storage.objects(bucket_id,name,owner_id,metadata) values('admission-documents',path,applicant::text,jsonb_build_object('mimetype','application/pdf','size',100));
 did:=public.applicant_register_document(a,doc.typ,path);
 if doc.typ='mark_sheet' then first_path:=path;end if;
 end loop;
 if not exists(select 1 from storage.objects where bucket_id='admission-documents' and name=first_path) then raise exception 'Own object not readable'; end if;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',outsider,'role','authenticated','app_metadata',jsonb_build_object('active_organization_id',org))::text,true);
 b:=public.applicant_create(prog,term,'Other synthetic applicant',(current_date-interval '19 years')::date,80);
 if jsonb_array_length(public.applicant_portal_data()->'applications')<>1 or public.applicant_portal_data()->'applications'->0->>'id'<>b::text then raise exception 'Cross account data leak';end if;
 if exists(select 1 from storage.objects where bucket_id='admission-documents' and name=first_path) or public.applicant_object_access(first_path,false) then raise exception 'Cross account document readable';end if;
 denied:=false;begin perform public.applicant_register_document(a,'mark_sheet',first_path);exception when raise_exception then denied:=true;end;
 if not denied then raise exception 'Cross-account registration allowed'; end if;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',reg,'role','authenticated','app_metadata',jsonb_build_object('active_organization_id',org))::text,true);
 for doc in select id,document_type from public.admission_documents where application_id=a loop
 if doc.document_type='transfer_certificate' then perform public.decide_admission_document(doc.id,false,'Please upload readable copy'); else perform public.decide_admission_document(doc.id,true,null);end if;
 end loop;
 denied:=false;begin perform public.advance_admission(a,1,'verify_documents');exception when raise_exception then denied:=true;end;
 if not denied then raise exception 'Missing returned document did not block review';end if;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',applicant,'role','authenticated','app_metadata',jsonb_build_object('active_organization_id',org))::text,true);
 path:=org||'/'||a||'/'||gen_random_uuid()||'.pdf';
 insert into storage.objects(bucket_id,name,owner_id,metadata) values('admission-documents',path,applicant::text,jsonb_build_object('mimetype','application/pdf','size',100));
 did:=public.applicant_register_document(a,'transfer_certificate',path);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',reg,'role','authenticated','app_metadata',jsonb_build_object('active_organization_id',org))::text,true);
 perform public.decide_admission_document(did,true,null);
 result:=public.advance_admission(a,1,'verify_documents');if result->>'status'<>'documents_verified' then raise exception 'Eligibility failure: %',result;end if;
 result:=public.issue_admission_offer(a,2,sec,now()+interval '2 days');if result->>'status'<>'offered' then raise exception 'Offer failure';end if;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',applicant,'role','authenticated','app_metadata',jsonb_build_object('active_organization_id',org))::text,true);
 result:=public.applicant_decide_offer(a,3,true);if result->>'status'<>'accepted' then raise exception 'Acceptance failure';end if;
 result:=public.applicant_portal_data();
 if result->'applications'->0->>'status'<>'accepted' or jsonb_array_length(result->'applications'->0->'fee_plan'->'installments')<>3 or result->'applications'->0->'enrollment'<>'null'::jsonb then raise exception 'Applicant result incorrect: %',result;end if;
 execute 'reset role';
 if not exists(select 1 from public.admission_seat_holds where application_id=a and status='accepted') then raise exception 'Seat hold not accepted';end if;
 raise exception using errcode='PZ004',message='Rollback successful applicant fixture';
 exception when sqlstate 'PZ004' then null;
 end;
end $test$;
select 'PASS: verified applicant role, 4-document checklist, duplicate rejection, internal read denial, own storage metadata access, cross-account denial, returned document blocks review, re-upload, registrar offer, applicant acceptance and 3 fee installments; fixture rolled back' as result;
