-- Synthetic transaction test: every fixture is rolled back via sentinel exception.
-- Storage rows simulate uploaded metadata, not actual uploaded bytes.
do $test$
declare
  org uuid := gen_random_uuid(); other_org uuid := gen_random_uuid(); usr uuid := gen_random_uuid();
  dep uuid := gen_random_uuid(); prog uuid := gen_random_uuid(); term uuid := gen_random_uuid(); sec uuid := gen_random_uuid();
  aid uuid; second_aid uuid; did uuid; path text; result jsonb; n integer;
begin
  begin
    insert into auth.users(id,email,aud,role) values(usr,'synthetic-'||usr||'@example.invalid','authenticated','authenticated');
    insert into public.user_profiles(id,full_name) values(usr,'Synthetic Test') on conflict(id) do nothing;
    update public.user_profiles set full_name='Synthetic Updated' where id=usr;
    insert into public.organizations(id,name,status) values(org,'Synthetic Org','active'),(other_org,'Synthetic Other','active');
    insert into public.organization_memberships(organization_id,user_id,role,status) values(org,usr,'registrar','active');
    insert into public.departments(id,organization_id,code,name,status) values(dep,org,'CSE','Computer Science','active');
    insert into public.programmes(id,organization_id,department_id,code,name,qualification_level,duration_semesters,minimum_eligibility_percent,status)
    values(prog,org,dep,'BTECH','BTech','undergraduate',8,60,'active');
    insert into public.academic_terms(id,organization_id,code,name,starts_on,ends_on,status) values(term,org,'TEST','Test Term',current_date,current_date+90,'active');
    insert into public.sections(id,organization_id,programme_id,academic_term_id,code,name,capacity,status) values(sec,org,prog,term,'A','Test A',1,'active');
    perform set_config('request.jwt.claims',jsonb_build_object('sub',usr,'role','authenticated','app_metadata',jsonb_build_object('active_organization_id',org))::text,true);
    aid := public.create_admission(prog,term,'Synthetic Applicant','applicant@example.invalid',85);
    result := public.advance_admission(aid,1,'submit');
    if result->>'status'<>'submitted' then raise exception 'submit failed'; end if;
    begin
      perform public.advance_admission(aid,1,'verify_documents');
      raise exception 'stale request unexpectedly succeeded';
    exception when serialization_failure then null; end;
    begin
      perform public.advance_admission(aid,2,'verify_documents');
      raise exception 'empty evidence unexpectedly succeeded';
    exception when raise_exception then
      if sqlerrm <> 'all required documents must be verified' then raise; end if;
    end;
    path := org||'/'||aid||'/synthetic.pdf';
    insert into storage.objects(bucket_id,name) values('admission-documents',path);
    did := public.register_admission_document(aid,'transcript',path);
    perform public.review_admission_document(did,true);
    perform public.advance_admission(aid,2,'verify_documents');
    perform public.advance_admission(aid,3,'approve');
    result := public.advance_admission(aid,4,'enroll',sec);
    if result->>'status'<>'enrolled' then raise exception 'enrollment failed'; end if;
    -- Prepare second applicant using the same workflow to test a full section.
    second_aid := public.create_admission(prog,term,'Synthetic Second','second@example.invalid',90);
    perform public.advance_admission(second_aid,1,'submit');
    path := org||'/'||second_aid||'/synthetic.pdf';
    insert into storage.objects(bucket_id,name) values('admission-documents',path);
    did := public.register_admission_document(second_aid,'transcript',path);
    perform public.review_admission_document(did,true);
    perform public.advance_admission(second_aid,2,'verify_documents');
    perform public.advance_admission(second_aid,3,'approve');
    begin
      perform public.advance_admission(second_aid,4,'enroll',sec);
      raise exception 'full section unexpectedly accepted enrollment';
    exception when raise_exception then
      if sqlerrm <> 'section capacity reached' then raise; end if;
    end;
    select count(*) into n from public.student_enrollments where organization_id=org;
    if n<>1 then raise exception 'invalid seat count'; end if;
    perform set_config('request.jwt.claims',jsonb_build_object('sub',usr,'role','authenticated','app_metadata',jsonb_build_object('active_organization_id',other_org))::text,true);
    begin
      perform public.create_admission(prog,term,'Wrong Tenant','wrong@example.invalid',80);
      raise exception 'cross-tenant action succeeded';
    exception when insufficient_privilege then null; end;
    perform set_config('request.jwt.claims',jsonb_build_object('sub',usr,'role','authenticated','app_metadata',jsonb_build_object('active_organization_id',org))::text,true);
    update public.organizations set status='suspended' where id=org;
    begin
      perform public.create_admission(prog,term,'Suspended Tenant','wrong@example.invalid',80);
      raise exception 'suspended tenant action succeeded';
    exception when insufficient_privilege then null; end;
    raise exception using errcode='PZ001', message='rollback successful synthetic test';
  exception when sqlstate 'PZ001' then
    raise notice 'PASS: profile update, admissions lifecycle, stale version, missing evidence, capacity, cross-tenant and suspended tenant guards';
  end;
end $test$;