-- Latest workflow integration test. All synthetic rows are rolled back.
-- Storage rows stand in for real uploaded bytes; real browser auth/upload remains separate.
do $test$
declare
  org uuid:=gen_random_uuid(); other_org uuid:=gen_random_uuid(); usr uuid:=gen_random_uuid();
  dep uuid:=gen_random_uuid(); prog uuid:=gen_random_uuid(); term uuid:=gen_random_uuid(); sec uuid:=gen_random_uuid();
  aid uuid; aid2 uuid; low_aid uuid; did uuid; kind text; path text; result jsonb; n bigint; app uuid;
begin
  begin
    insert into auth.users(id,email,aud,role) values(usr,'synthetic-'||usr||'@example.invalid','authenticated','authenticated');
    insert into public.user_profiles(id,full_name) values(usr,'Synthetic Test') on conflict(id) do nothing;
    update public.user_profiles set full_name='Synthetic Updated' where id=usr;
    insert into public.organizations(id,name,status) values(org,'Transient Campus Test','active'),(other_org,'Transient Other Campus','active');
    insert into public.organization_memberships(organization_id,user_id,role,status) values(org,usr,'registrar','active');
    insert into public.departments(id,organization_id,code,name,status) values(dep,org,'CSE','Computer Science','active');
    insert into public.programmes(id,organization_id,department_id,code,name,qualification_level,duration_semesters,minimum_eligibility_percent,status)
    values(prog,org,dep,'BTECH','BTech','undergraduate',8,60,'active');
    insert into public.academic_terms(id,organization_id,code,name,starts_on,ends_on,status) values(term,org,'TEST','Test Term',current_date,current_date+90,'active');
    insert into public.sections(id,organization_id,programme_id,academic_term_id,code,name,capacity,status) values(sec,org,prog,term,'A','Test A',1,'active');
    insert into public.programme_document_requirements values(org,prog,'transcript','Transcript'),(org,prog,'photo','Photo');
    insert into public.programme_fee_templates(organization_id,programme_id,academic_term_id,total_paise,installment_1_paise,installment_2_paise,installment_3_paise,installment_2_day_offset,installment_3_day_offset,source,approved_on)
    values(org,prog,term,5720000,2860000,1430000,1430000,30,60,'Synthetic test',current_date);
    perform set_config('request.jwt.claims',jsonb_build_object('sub',usr,'role','authenticated')::text,true);
    select count(*) into n from public.my_campus_memberships();
    if n<>1 then raise exception 'membership list failed'; end if;
    begin perform public.select_campus(other_org); raise exception 'foreign tenant selected'; exception when insufficient_privilege then null; end;
    perform public.select_campus(org);
    if not exists(select 1 from auth.users where id=usr and raw_app_meta_data->>'active_organization_id'=org::text) then raise exception 'metadata update failed'; end if;
    perform set_config('request.jwt.claims',jsonb_build_object('sub',usr,'role','authenticated','app_metadata',jsonb_build_object('active_organization_id',org))::text,true);
    aid:=public.create_admission(prog,term,'Synthetic A','a@example.invalid',85);
    aid2:=public.create_admission(prog,term,'Synthetic B','b@example.invalid',90);
    low_aid:=public.create_admission(prog,term,'Synthetic Low','low@example.invalid',40);
    foreach app in array array[aid,aid2,low_aid] loop
      perform public.advance_admission(app,1,'submit');
      begin perform public.advance_admission(app,1,'verify_documents'); raise exception 'stale version accepted'; exception when serialization_failure then null; end;
      foreach kind in array array['transcript','photo'] loop
        path:=org||'/'||app||'/'||kind||'.pdf';
        insert into storage.objects(bucket_id,name) values('admission-documents',path);
        did:=public.register_admission_document(app,kind,path);
        if kind='transcript' and app=aid then
          begin perform public.decide_admission_document(did,false,null); raise exception 'missing return reason accepted'; exception when raise_exception then if sqlerrm<>'Return reason required' then raise; end if; end;
        end if;
        perform public.decide_admission_document(did,true);
        if kind='transcript' then
          begin perform public.advance_admission(app,2,'verify_documents'); raise exception 'incomplete checklist accepted'; exception when raise_exception then if sqlerrm<>'Every required checklist document must be verified' then raise; end if; end;
        end if;
      end loop;
      result:=public.advance_admission(app,2,'verify_documents');
      if app=low_aid and result->>'status'<>'not_eligible' then raise exception 'low score wrongly accepted'; end if;
      if app<>low_aid and result->>'status'<>'documents_verified' then raise exception 'eligible result failed'; end if;
    end loop;
    update public.organization_memberships set role='admissions_officer' where organization_id=org and user_id=usr;
    begin perform public.issue_admission_offer(aid,3,sec,now()+interval '1 day'); raise exception 'officer approved own offer'; exception when insufficient_privilege then null; end;
    update public.organization_memberships set role='registrar' where organization_id=org and user_id=usr;
    result:=public.issue_admission_offer(aid,3,sec,now()+interval '1 day');
    if result->>'status'<>'offered' then raise exception 'offer failed'; end if;
    select sum(i.amount_paise) into n from public.admission_fee_installments i join public.admission_fee_plans p on p.id=i.fee_plan_id and p.organization_id=i.organization_id where p.application_id=aid;
    if n<>5720000 then raise exception 'fee plan total mismatch'; end if;
    begin perform public.issue_admission_offer(aid2,3,sec,now()+interval '1 day'); raise exception 'overbooking accepted'; exception when raise_exception then if sqlerrm<>'No seat is free' then raise; end if; end;
    result:=public.advance_admission(aid,4,'accept');
    if result->>'status'<>'accepted' then raise exception 'acceptance failed'; end if;
    begin perform public.advance_admission(aid,5,'enroll',sec); raise exception 'unpaid enrollment succeeded'; exception when raise_exception then if sqlerrm not like 'Enrollment requires a verified first installment%' then raise; end if; end;
    perform public.advance_admission(aid,5,'withdraw');
    result:=public.issue_admission_offer(aid2,3,sec,now()+interval '1 day');
    if result->>'status'<>'offered' then raise exception 'released seat not reusable'; end if;
    update public.organizations set status='suspended' where id=org;
    begin perform public.select_campus(org); raise exception 'suspended campus selected'; exception when insufficient_privilege then null; end;
    raise exception using errcode='PZ001',message='rollback successful synthetic test';
  exception when sqlstate 'PZ001' then
    raise notice 'PASS: profile, authorized tenant selection, checklist, human return reason, eligibility, registrar authorization, seat capacity, fee total, payment gate and seat release';
  end;
end $test$;