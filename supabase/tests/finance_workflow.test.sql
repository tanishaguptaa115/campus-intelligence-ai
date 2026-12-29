-- Rollback-only synthetic finance integration test.
do $test$
declare org uuid:=gen_random_uuid(); other_org uuid:=gen_random_uuid(); usr uuid:=gen_random_uuid(); dep uuid:=gen_random_uuid(); prog uuid:=gen_random_uuid(); term uuid:=gen_random_uuid(); sec uuid:=gen_random_uuid(); bank uuid:=gen_random_uuid();
 a uuid; a2 uuid; a3 uuid; f uuid; f2 uuid; f3 uuid; i uuid; i2 uuid; i3 uuid; p uuid; p2 uuid; ref text; rows jsonb; result jsonb; n bigint; due date:=current_date+2; app uuid; plan uuid;
begin
 begin
  insert into auth.users(id,email,aud,role) values(usr,'finance-test-'||usr||'@example.invalid','authenticated','authenticated');
  insert into public.organizations(id,name,status) values(org,'Transient Finance Campus','active'),(other_org,'Transient Finance Other','active');
  insert into public.organization_memberships(organization_id,user_id,role,status) values(org,usr,'accounts_officer','active');
  insert into public.departments(id,organization_id,code,name,status) values(dep,org,'CSE','Computer Science','active');
  insert into public.programmes(id,organization_id,department_id,code,name,qualification_level,duration_semesters,minimum_eligibility_percent,status) values(prog,org,dep,'DCA','DCA','diploma',2,50,'active');
  insert into public.academic_terms(id,organization_id,code,name,starts_on,ends_on,status) values(term,org,'TEST','Test Term',current_date,current_date+90,'active');
  insert into public.sections(id,organization_id,programme_id,academic_term_id,code,name,capacity,status) values(sec,org,prog,term,'A','Test A',3,'active');
  insert into public.finance_bank_accounts(id,organization_id,code,label) values(bank,org,'TEST','Synthetic test bank');
  insert into public.admission_applications(organization_id,programme_id,academic_term_id,applicant_name,contact_email,declared_payer_name,eligibility_percent,status,created_by,updated_by)
   values(org,prog,term,'Riya Verma','riya@example.invalid','Sanjay Kumar Verma',85,'accepted',usr,usr) returning id,application_number into a,ref;
  insert into public.admission_applications(organization_id,programme_id,academic_term_id,applicant_name,contact_email,declared_payer_name,eligibility_percent,status,created_by,updated_by)
   values(org,prog,term,'Rahul Verma','rahul@example.invalid','Suresh Verma',85,'accepted',usr,usr) returning id into a2;
  insert into public.admission_applications(organization_id,programme_id,academic_term_id,applicant_name,contact_email,declared_payer_name,eligibility_percent,status,created_by,updated_by)
   values(org,prog,term,'Kavita Jain','kavita@example.invalid','Mahesh Jain',85,'accepted',usr,usr) returning id into a3;
  foreach app in array array[a,a2,a3] loop
   insert into public.admission_seat_holds(organization_id,application_id,section_id,reply_by,status,created_by) values(org,app,sec,now()+interval '2 days','accepted',usr);
   insert into public.admission_fee_plans(organization_id,application_id,total_paise,template_source) values(org,app,5720000,'Synthetic test') returning id into plan;
   insert into public.admission_fee_installments(organization_id,fee_plan_id,installment_no,amount_paise,due_on) values(org,plan,1,2860000,due),(org,plan,2,1430000,due+30),(org,plan,3,1430000,due+60);
  end loop;
  select id into f from public.admission_fee_plans where application_id=a;
  select id into f2 from public.admission_fee_plans where application_id=a2;
  select id into f3 from public.admission_fee_plans where application_id=a3;
  select id into i from public.admission_fee_installments where fee_plan_id=f and installment_no=1;
  select id into i2 from public.admission_fee_installments where fee_plan_id=f2 and installment_no=1;
  select id into i3 from public.admission_fee_installments where fee_plan_id=f3 and installment_no=1;
  perform set_config('request.jwt.claims',jsonb_build_object('sub',usr,'role','authenticated','app_metadata',jsonb_build_object('active_organization_id',org))::text,true);
  rows:=jsonb_build_array(jsonb_build_object('value_date',current_date,'bank_reference','634412098871','narration','UPI-SANJAY K VERMA-COLLEGE FEE','direction','credit','amount_paise',2860000));
  begin perform public.finance_import_statement(bank,'test.csv',0,0,rows); raise exception 'wrong statement balance accepted'; exception when raise_exception then if sqlerrm not like 'STATEMENT_BALANCE_MISMATCH%' then raise; end if; end;
  result:=public.finance_import_statement(bank,'test.csv',0,2860000,rows);
  if (result->>'auto_matched')::int<>0 then raise exception 'ambiguous payment automatically matched'; end if;
  select id into p from public.finance_payments where organization_id=org and bank_reference='634412098871';
  if (select score from public.finance_candidates(p) where application_id=a)<>68 or (select score from public.finance_candidates(p) where application_id=a2)<>59 or (select score from public.finance_candidates(p) where application_id=a3)<>50 then raise exception 'PRD candidate scores differ'; end if;
  result:=public.finance_import_statement(bank,'test-repeat.csv',0,2860000,rows);
  if (result->>'duplicates')::int<>1 or (result->>'new')::int<>0 then raise exception 'duplicate import not skipped'; end if;
  begin perform public.finance_allocate(p,jsonb_build_array(jsonb_build_object('installment_id',i,'amount_paise',2860000),jsonb_build_object('installment_id',i2,'amount_paise',10000)),'Synthetic review'); raise exception 'over-allocation accepted'; exception when invalid_parameter_value then null; end;
  result:=public.finance_allocate(p,jsonb_build_array(jsonb_build_object('installment_id',i,'amount_paise',2860000)),'Synthetic human confirmation');
  if (result->>'enrollments')::int<>1 then raise exception 'first installment did not enroll'; end if;
  if not exists(select 1 from public.admission_applications where id=a and status='enrolled') then raise exception 'enrollment status missing'; end if;
  select application_number into ref from public.admission_applications where id=a2;
  rows:=jsonb_build_array(jsonb_build_object('value_date',current_date,'bank_reference','EXACT-REF','narration',ref||' SURESH VERMA','direction','credit','amount_paise',2860000));
  result:=public.finance_import_statement(bank,'exact.csv',0,2860000,rows);
  if (result->>'auto_matched')::int<>1 then raise exception 'strong reference failed automatic matching'; end if;
  select id into p2 from public.finance_payments where organization_id=org and bank_reference='EXACT-REF';
  if not exists(select 1 from public.finance_allocations where payment_id=p2 and method='automatic') then raise exception 'auto allocation not stored'; end if;
  select count(*) into n from public.finance_receipts where organization_id=org;
  if n<>2 then raise exception 'receipt count mismatch'; end if;
  select count(*) into n from public.student_enrollments where organization_id=org;
  if n<>2 then raise exception 'enrollment count mismatch'; end if;
  -- Split an unmatched credit between two valid open installments.
  select id into i from public.admission_fee_installments where fee_plan_id=f and installment_no=2;
  rows:=jsonb_build_array(jsonb_build_object('value_date',current_date,'bank_reference','SPLIT','narration','UNSPECIFIED','direction','credit','amount_paise',2000000));
  perform public.finance_import_statement(bank,'split.csv',0,2000000,rows);
  select id into p from public.finance_payments where organization_id=org and bank_reference='SPLIT';
  result:=public.finance_allocate(p,jsonb_build_array(jsonb_build_object('installment_id',i,'amount_paise',1000000),jsonb_build_object('installment_id',i3,'amount_paise',1000000)),'Synthetic split confirmation');
  if result->>'status'<>'matched' or (result->>'enrollments')::int<>0 then raise exception 'split or partial enrollment incorrect'; end if;
  perform set_config('request.jwt.claims',jsonb_build_object('sub',usr,'role','authenticated','app_metadata',jsonb_build_object('active_organization_id',other_org))::text,true);
  begin perform public.finance_ledger(); raise exception 'cross-tenant access succeeded'; exception when insufficient_privilege then null; end;
  raise exception using errcode='PZ001',message='rollback successful finance test';
 exception when sqlstate 'PZ001' then
  raise notice 'PASS: statement balance, 68/59/50, duplicate skip, allocation limit, automatic match, receipt, enrollment gate, split, tenant guard';
 end;
end $test$;