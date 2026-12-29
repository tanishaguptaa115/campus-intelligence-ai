-- Rollback-only correction workflow. Records only, no external transactions.
do $test$
declare org uuid:=gen_random_uuid(); usr uuid:=gen_random_uuid(); approver uuid:=gen_random_uuid(); dep uuid:=gen_random_uuid(); prog uuid:=gen_random_uuid(); term uuid:=gen_random_uuid(); sec uuid:=gen_random_uuid(); bank uuid:=gen_random_uuid();
 app uuid; plan uuid; installment uuid; payment uuid; alloc uuid; request uuid; refund uuid; res jsonb; n bigint; rows jsonb;
begin
 begin
  insert into auth.users(id,email,aud,role) values(usr,'request-'||usr||'@example.invalid','authenticated','authenticated'),(approver,'approve-'||approver||'@example.invalid','authenticated','authenticated');
  insert into public.organizations(id,name,status) values(org,'Transient Adjustment Campus','active');
  insert into public.organization_memberships(organization_id,user_id,role,status) values(org,usr,'finance_head','active'),(org,approver,'finance_head','active');
  insert into public.departments(id,organization_id,code,name,status) values(dep,org,'CSE','Computer Science','active');
  insert into public.programmes(id,organization_id,department_id,code,name,qualification_level,duration_semesters,minimum_eligibility_percent,status) values(prog,org,dep,'DCA','DCA','diploma',2,50,'active');
  insert into public.academic_terms(id,organization_id,code,name,starts_on,ends_on,status) values(term,org,'TEST','Test Term',current_date,current_date+90,'active');
  insert into public.sections(id,organization_id,programme_id,academic_term_id,code,name,capacity,status) values(sec,org,prog,term,'A','Test A',1,'active');
  insert into public.finance_bank_accounts(id,organization_id,code,label) values(bank,org,'TEST','Synthetic Bank');
  insert into public.admission_applications(organization_id,programme_id,academic_term_id,applicant_name,contact_email,eligibility_percent,status,created_by,updated_by)
  values(org,prog,term,'Synthetic Applicant','synthetic@example.invalid',85,'accepted',usr,usr) returning id into app;
  insert into public.admission_seat_holds(organization_id,application_id,section_id,reply_by,status,created_by) values(org,app,sec,now()+interval '2 days','accepted',usr);
  insert into public.admission_fee_plans(organization_id,application_id,total_paise,template_source) values(org,app,5720000,'Synthetic test') returning id into plan;
  insert into public.admission_fee_installments(organization_id,fee_plan_id,installment_no,amount_paise,due_on) values(org,plan,1,2860000,current_date+2) returning id into installment;
  insert into public.admission_fee_installments(organization_id,fee_plan_id,installment_no,amount_paise,due_on) values(org,plan,2,1430000,current_date+32),(org,plan,3,1430000,current_date+62);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',usr,'role','authenticated','app_metadata',jsonb_build_object('active_organization_id',org))::text,true);
  rows:=jsonb_build_array(jsonb_build_object('value_date',current_date,'bank_reference','TEST-ADJ','narration','SYNTHETIC','direction','credit','amount_paise',2860000));
  perform public.finance_import_statement(bank,'synthetic.csv',0,2860000,rows);
  select id into payment from public.finance_payments where organization_id=org and bank_reference='TEST-ADJ';
  res:=public.finance_allocate(payment,jsonb_build_array(jsonb_build_object('installment_id',installment,'amount_paise',2860000)),'Synthetic evidence');
  if (res->>'enrollments')::int<>1 then raise exception 'Initial enrollment failed'; end if;
  select id into alloc from public.finance_allocations where payment_id=payment;
  request:=public.finance_request_adjustment(alloc,'reversal',100000,'Synthetic wrong allocation');
  begin perform public.finance_decide_adjustment(request,true,'Self approval attempt'); raise exception 'Self approval permitted'; exception when insufficient_privilege then null; end;
  select paid_paise into n from public.finance_ledger() where installment_id=installment;
  if n<>2860000 then raise exception 'Unapproved request changed balance'; end if;
  perform set_config('request.jwt.claims',jsonb_build_object('sub',approver,'role','authenticated','app_metadata',jsonb_build_object('active_organization_id',org))::text,true);
  perform public.finance_decide_adjustment(request,true,'Independent reviewer verified');
  select paid_paise into n from public.finance_ledger() where installment_id=installment;
  if n<>2760000 then raise exception 'Reversal did not reopen balance'; end if;
  if not exists(select 1 from public.admission_applications where id=app and status='enrolled') then raise exception 'Enrollment should remain for staff review'; end if;
  if not exists(select 1 from public.audit_events where organization_id=org and action='finance.enrollment_review_required' and object_id=app) then raise exception 'Missing enrollment review audit'; end if;
  refund:=public.finance_request_adjustment(alloc,'refund',200000,'Synthetic refund request');
  perform set_config('request.jwt.claims',jsonb_build_object('sub',usr,'role','authenticated','app_metadata',jsonb_build_object('active_organization_id',org))::text,true);
  begin perform public.finance_decide_adjustment(refund,true,'Independent review'); raise exception 'Refund without recorded reference accepted'; exception when raise_exception then if sqlerrm not like 'Recorded refund reference required%' then raise; end if; end;
  perform public.finance_decide_adjustment(refund,true,'Independent synthetic review','DEMO-REFUND-001');
  select paid_paise into n from public.finance_ledger() where installment_id=installment;
  if n<>2560000 then raise exception 'Refund did not reduce net balance'; end if;
  begin perform public.finance_allocate(payment,jsonb_build_array(jsonb_build_object('installment_id',installment,'amount_paise',200000)),'Refund reuse attempt'); raise exception 'Refund funds reused'; exception when invalid_parameter_value then null; end;
  res:=public.finance_allocate(payment,jsonb_build_array(jsonb_build_object('installment_id',installment,'amount_paise',100000)),'Manual reallocation of reversed credit');
  if res->>'status'<>'matched' then raise exception 'Reversed funds not reusable'; end if;
  select count(*) into n from public.finance_receipts where organization_id=org;
  if n<>2 then raise exception 'Original receipt lost'; end if;
  begin perform public.finance_request_adjustment(alloc,'reversal',2700000,'Over correction request'); raise exception 'Over adjustment accepted'; exception when invalid_parameter_value then null; end;
  raise exception using errcode='PZ001',message='rollback successful adjustment test';
 exception when sqlstate 'PZ001' then
  raise notice 'PASS: maker-checker, reference required, net ledger, reopened installment, no auto unenrollment, refund funds not reusable, reversal reallocation, immutable receipts';
 end;
end $test$;