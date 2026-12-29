-- Extend the existing role enumeration without granting applicant staff permissions.
alter table public.organization_memberships drop constraint organization_memberships_role_check;
alter table public.organization_memberships add constraint organization_memberships_role_check check(role in ('admissions_officer','registrar','accounts_officer','finance_head','timetable_coordinator','head_of_department','teacher','campus_administrator','placement_officer','student','guardian','system_administrator','applicant'));
alter table public.admission_applications add column applicant_user_id uuid,
 add column date_of_birth date,
 add constraint admission_applicant_membership foreign key(organization_id,applicant_user_id) references public.organization_memberships(organization_id,user_id),
 add constraint application_dob_past check(date_of_birth is null or date_of_birth<current_date);
create unique index applicant_one_per_intake on public.admission_applications(organization_id,applicant_user_id,programme_id,academic_term_id) where applicant_user_id is not null;
-- Applicants use curated RPCs, not internal academic/organization records.
do $$ declare t text; begin
 foreach t in array array['academic_terms','courses','departments','faculty_profiles','programmes','rooms','section_courses','sections'] loop
 execute format('create policy applicant_no_internal_read on public.%I as restrictive for select to authenticated using (not public.has_org_role(organization_id,array[''applicant'']))',t);
 end loop;
end $$;
create policy applicant_no_org_settings on public.organizations as restrictive for select to authenticated using (not public.has_org_role(id,array['applicant']));
create function public.applicant_has_access(p_org uuid) returns boolean language sql stable security definer set search_path=pg_catalog,public,auth as $$
 select p_org=public.current_organization_id() and public.has_org_role(p_org,array['applicant']) and exists(select 1 from auth.users where id=auth.uid() and email_confirmed_at is not null and email is not null)
$$;
create function public.applicant_portal_data() returns jsonb language plpgsql stable security definer set search_path=pg_catalog,public,auth as $$
declare org uuid:=public.current_organization_id();
begin
 if not coalesce(public.applicant_has_access(org),false) then raise exception 'Verified applicant account required' using errcode='42501'; end if;
 return jsonb_build_object(
 'email',(select email from auth.users where id=auth.uid()),
 'intakes',coalesce((select jsonb_agg(jsonb_build_object('programme_id',p.id,'programme',p.name,'term_id',t.id,'term',t.name,'minimum',p.minimum_eligibility_percent) order by p.name,t.starts_on)
 from public.programmes p join public.academic_terms t on t.organization_id=p.organization_id where p.organization_id=org and p.status='active' and t.status in ('planned','active') and t.ends_on>=current_date
 and exists(select 1 from public.sections s where s.organization_id=org and s.programme_id=p.id and s.academic_term_id=t.id and s.status in ('planned','active'))),'[]'::jsonb),
 'applications',coalesce((select jsonb_agg(jsonb_build_object('id',a.id,'number',a.application_number,'name',a.applicant_name,'status',a.status,'version',a.version,'score',a.eligibility_percent,'eligibility',a.eligibility_result,
 'programme',p.name,'term',t.name,'documents',coalesce((select jsonb_agg(jsonb_build_object('type',r.document_type,'label',r.label,'status',coalesce(d.status,'missing'),'return_reason',d.return_reason,'object_path',d.object_path) order by r.document_type)
 from public.programme_document_requirements r left join public.admission_documents d on d.organization_id=r.organization_id and d.application_id=a.id and d.document_type=r.document_type where r.organization_id=org and r.programme_id=a.programme_id),'[]'::jsonb),
 'offer',(select jsonb_build_object('reply_by',h.reply_by,'status',h.status,'section',s.name,'expired',h.reply_by<=now()) from public.admission_seat_holds h join public.sections s on s.organization_id=h.organization_id and s.id=h.section_id where h.organization_id=org and h.application_id=a.id limit 1),
 'fee_plan',(select jsonb_build_object('total_paise',f.total_paise,'installments',coalesce((select jsonb_agg(jsonb_build_object('number',i.installment_no,'amount_paise',i.amount_paise,'due_on',i.due_on) order by i.installment_no) from public.admission_fee_installments i where i.organization_id=org and i.fee_plan_id=f.id),'[]'::jsonb)) from public.admission_fee_plans f where f.organization_id=org and f.application_id=a.id limit 1),
 'enrollment',(select jsonb_build_object('number',e.enrollment_number,'section',s.name) from public.student_enrollments e join public.sections s on s.organization_id=e.organization_id and s.id=e.section_id where e.organization_id=org and e.application_id=a.id limit 1)) order by a.created_at desc)
 from public.admission_applications a join public.programmes p on p.organization_id=a.organization_id and p.id=a.programme_id join public.academic_terms t on t.organization_id=a.organization_id and t.id=a.academic_term_id where a.organization_id=org and a.applicant_user_id=auth.uid()),'[]'::jsonb));
end $$;
create function public.applicant_create(p_programme uuid,p_term uuid,p_name text,p_dob date,p_score numeric) returns uuid language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare org uuid:=public.current_organization_id(); aid uuid; email text;
begin
 if not coalesce(public.applicant_has_access(org),false) then raise exception 'Verified applicant account required' using errcode='42501'; end if;
 if p_name is null or length(trim(p_name)) not between 2 and 120 or p_dob is null or p_dob>=current_date or p_dob<current_date-interval '120 years' or p_score is null or p_score<0 or p_score>100 then raise exception 'Invalid applicant details'; end if;
 if not exists(select 1 from public.programmes p join public.academic_terms t on t.organization_id=p.organization_id join public.sections s on s.organization_id=p.organization_id and s.programme_id=p.id and s.academic_term_id=t.id where p.organization_id=org and p.id=p_programme and t.id=p_term and p.status='active' and t.status in ('planned','active') and t.ends_on>=current_date and s.status in ('planned','active')) then raise exception 'Intake unavailable'; end if;
 select u.email into email from auth.users u where u.id=auth.uid();
 insert into public.admission_applications(organization_id,programme_id,academic_term_id,applicant_name,contact_email,eligibility_percent,date_of_birth,applicant_user_id,created_by,updated_by,status)
 values(org,p_programme,p_term,trim(p_name),lower(email),p_score,p_dob,auth.uid(),auth.uid(),auth.uid(),'submitted') returning id into aid;
 insert into public.audit_events(organization_id,actor_id,action,object_type,object_id,request_id) values(org,auth.uid(),'admission.applicant_submitted','admission_application',aid,gen_random_uuid()::text);
 return aid;
end $$;
create function public.applicant_object_access(p_path text,p_write boolean) returns boolean language sql stable security definer set search_path=pg_catalog,public,auth as $$
 select p_path ~ '^[0-9a-f-]{36}/[0-9a-f-]{36}/[0-9a-f-]{36}\.(pdf|jpg|jpeg|png)$'
 and exists(select 1 from public.admission_applications a where a.organization_id::text=split_part(p_path,'/',1) and a.id::text=split_part(p_path,'/',2) and a.applicant_user_id=auth.uid() and public.applicant_has_access(a.organization_id)
 and (case when p_write then a.status='submitted' else exists(select 1 from public.admission_documents d where d.organization_id=a.organization_id and d.application_id=a.id and d.object_path=p_path) end))
$$;
create policy applicant_document_upload on storage.objects for insert to authenticated with check(bucket_id='admission-documents' and public.applicant_object_access(name,true) and coalesce(owner_id,owner::text)=auth.uid()::text);
create policy applicant_document_read on storage.objects for select to authenticated using(bucket_id='admission-documents' and public.applicant_object_access(name,false));
create function public.applicant_register_document(p_application uuid,p_type text,p_path text) returns uuid language plpgsql security definer set search_path=pg_catalog,public,auth,storage as $$
declare org uuid:=public.current_organization_id(); a public.admission_applications%rowtype; did uuid; obj storage.objects%rowtype;
begin
 if not coalesce(public.applicant_has_access(org),false) then raise exception 'Verified applicant account required' using errcode='42501'; end if;
 select * into a from public.admission_applications where organization_id=org and id=p_application and applicant_user_id=auth.uid() for update;
 if not found or a.status<>'submitted' then raise exception 'Application unavailable'; end if;
 if not public.applicant_object_access(p_path,true) or split_part(p_path,'/',2)<>a.id::text then raise exception 'Object unavailable'; end if;
 select * into obj from storage.objects where bucket_id='admission-documents' and name=p_path and coalesce(owner_id,owner::text)=auth.uid()::text;
 if not found then raise exception 'Uploaded object unavailable'; end if;
 if coalesce(obj.metadata->>'mimetype','') not in ('application/pdf','image/jpeg','image/png') or coalesce(obj.metadata->>'size','') !~ '^[0-9]+$' or (obj.metadata->>'size')::numeric not between 1 and 10485760 then raise exception 'Invalid document file type or size'; end if;
 if not exists(select 1 from public.programme_document_requirements where organization_id=org and programme_id=a.programme_id and document_type=p_type) then raise exception 'Document not required for this programme'; end if;
 if exists(select 1 from public.admission_documents where organization_id=org and object_path=p_path) then raise exception 'Use a new object for replacement'; end if;
 insert into public.admission_documents(organization_id,application_id,document_type,object_path,uploaded_by) values(org,a.id,p_type,p_path,auth.uid())
 on conflict(organization_id,application_id,document_type) do update set object_path=excluded.object_path,uploaded_by=auth.uid(),status='pending',verified_by=null,verified_at=null,return_reason=null
 where admission_documents.status='rejected' returning id into did;
 if did is null then raise exception 'Document already exists; review first'; end if;
 insert into public.audit_events(organization_id,actor_id,action,object_type,object_id,request_id) values(org,auth.uid(),'admission.applicant_document','admission_document',did,gen_random_uuid()::text);
 return did;
end $$;
create function public.applicant_decide_offer(p_application uuid,p_version integer,p_accept boolean) returns jsonb language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare org uuid:=public.current_organization_id(); a public.admission_applications%rowtype; next_status text;
begin
 if not coalesce(public.applicant_has_access(org),false) then raise exception 'Verified applicant account required' using errcode='42501'; end if;
 select * into a from public.admission_applications where organization_id=org and id=p_application and applicant_user_id=auth.uid() for update;
 if not found then raise exception 'Application unavailable'; end if;
 if a.version is distinct from p_version then raise exception 'Stale application version' using errcode='40001'; end if;
 if p_accept is null then raise exception 'Decision required'; end if;
 if p_accept then
 if a.status<>'offered' then raise exception 'Offer unavailable'; end if;
 update public.admission_seat_holds set status='accepted' where organization_id=org and application_id=a.id and status='held' and reply_by>now();
 if not found then raise exception 'Offer expired'; end if;
 next_status:='accepted';
 else
 if a.status not in ('submitted','documents_verified','not_eligible','offered') then raise exception 'Cannot withdraw in this status; contact admissions'; end if;
 update public.admission_seat_holds set status='released' where organization_id=org and application_id=a.id and status='held';
 next_status:='withdrawn';
 end if;
 update public.admission_applications set status=next_status,updated_by=auth.uid() where id=a.id;
 insert into public.audit_events(organization_id,actor_id,action,object_type,object_id,after_json,request_id) values(org,auth.uid(),'admission.applicant_decision','admission_application',a.id,jsonb_build_object('status',next_status),gen_random_uuid()::text);
 return jsonb_build_object('status',next_status,'version',a.version+1);
end $$;
-- Existing links are automatically paused at a known 18th birthday if created before adulthood.
create or replace function public.parent_guardian_valid(p_org uuid,p_link uuid)
returns boolean language sql stable security definer set search_path=pg_catalog,public as $$
 select exists(select 1 from public.guardian_links l join public.organization_memberships m on m.organization_id=l.organization_id and m.user_id=l.guardian_id join public.organizations o on o.id=l.organization_id join public.student_enrollments e on e.organization_id=l.organization_id and e.id=l.enrollment_id join public.admission_applications a on a.organization_id=e.organization_id and a.id=e.application_id
 where l.organization_id=p_org and l.id=p_link and l.status='verified' and l.authorized_until>=(now() at time zone o.timezone)::date and m.status='active' and m.role='guardian' and o.status='active'
 and (a.date_of_birth is null or (now() at time zone o.timezone)::date<(a.date_of_birth+interval '18 years')::date or (l.created_at at time zone o.timezone)::date>=(a.date_of_birth+interval '18 years')::date))
$$;
revoke all on function public.applicant_has_access(uuid) from public,anon,authenticated,service_role;
revoke all on function public.applicant_object_access(text,boolean),public.applicant_portal_data(),public.applicant_create(uuid,uuid,text,date,numeric),public.applicant_register_document(uuid,text,text),public.applicant_decide_offer(uuid,integer,boolean) from public,anon,service_role;
grant execute on function public.applicant_object_access(text,boolean),public.applicant_portal_data(),public.applicant_create(uuid,uuid,text,date,numeric),public.applicant_register_document(uuid,text,text),public.applicant_decide_offer(uuid,integer,boolean) to authenticated;
