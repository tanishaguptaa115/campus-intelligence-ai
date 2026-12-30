-- Narrow self-service read RPCs. No new table grants or financial writes.
create function public.applicant_fee_summary(p_application uuid)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog,public,auth as $$
declare org uuid:=public.current_organization_id(); result jsonb;
begin
 if not coalesce(public.applicant_has_access(org),false) then
  raise exception 'Verified applicant account required' using errcode='42501';
 end if;
 if not exists(select 1 from public.admission_applications a where a.organization_id=org and a.id=p_application and a.applicant_user_id=auth.uid()) then
  raise exception 'Application unavailable' using errcode='42501';
 end if;
 select jsonb_build_object('total_paise',p.total_paise,'installments',coalesce((
  select jsonb_agg(jsonb_build_object('number',i.installment_no,'due_on',i.due_on,'amount_paise',i.amount_paise,
   'paid_paise',coalesce((select sum(e.amount_paise) from public.finance_effective_allocations e where e.organization_id=org and e.installment_id=i.id),0),
   'receipts',coalesce((select jsonb_agg(jsonb_build_object('number',r.receipt_number,'issued_at',r.issued_at,'original_paise',a.amount_paise,'net_paise',e.amount_paise) order by r.issued_at,r.id)
    from public.finance_allocations a join public.finance_receipts r on r.organization_id=a.organization_id and r.allocation_id=a.id
    join public.finance_effective_allocations e on e.organization_id=a.organization_id and e.id=a.id
    where a.organization_id=org and a.installment_id=i.id),'[]'::jsonb)
  ) order by i.installment_no) from public.admission_fee_installments i where i.organization_id=org and i.fee_plan_id=p.id
 ),'[]'::jsonb)) into result from public.admission_fee_plans p where p.organization_id=org and p.application_id=p_application;
 return result;
end $$;

create function public.teacher_published_schedule()
returns jsonb language plpgsql stable security definer set search_path=pg_catalog,public,auth as $$
declare org uuid:=public.current_organization_id(); f public.faculty_profiles%rowtype;
begin
 if org is null or not public.has_org_role(org,array['teacher','head_of_department']) then
  raise exception 'Teacher account required' using errcode='42501';
 end if;
 select * into f from public.faculty_profiles where organization_id=org and user_id=auth.uid() and status='active';
 if not found then return jsonb_build_object('profile',null,'terms','[]'::jsonb); end if;
 return jsonb_build_object('profile',jsonb_build_object('employee_code',f.employee_code,'designation',f.designation,'max_weekly_hours',f.max_weekly_hours),
 'terms',coalesce((select jsonb_agg(jsonb_build_object('term',t.name,'term_id',t.id,'starts_on',t.starts_on,'ends_on',t.ends_on,
 'version',v.label,'published_at',v.published_at,'meetings',coalesce((
  select jsonb_agg(jsonb_build_object('id',m.id,'course',c.name,'section',s.name,'room',r.name,'group',m.group_key,'students',m.student_count,'duration',m.duration_minutes,
  'day',slots.day,'start',slots.start_minute,'end',slots.end_minute) order by slots.day,slots.start_minute,m.id)
  from public.timetable_meetings m
  join public.courses c on c.organization_id=m.organization_id and c.id=m.course_id
  join public.sections s on s.organization_id=m.organization_id and s.id=m.section_id
  join public.rooms r on r.organization_id=m.organization_id and r.id=m.room_id
  cross join lateral (select min(ts.day) as day,min(ts.start_minute) as start_minute,max(ts.end_minute) as end_minute from public.timetable_meeting_slots ms join public.timetable_slots ts on ts.organization_id=ms.organization_id and ts.id=ms.slot_id where ms.organization_id=org and ms.version_id=v.id and ms.meeting_id=m.id) slots
  where m.organization_id=org and m.version_id=v.id and m.faculty_profile_id=f.id
 ),'[]'::jsonb)) order by t.starts_on desc,t.id)
 from public.academic_terms t
 join lateral (select x.id,x.label,x.published_at from public.timetable_versions x where x.organization_id=org and x.academic_term_id=t.id and x.status='published' order by x.published_at desc nulls last,x.id limit 1) v on true
 where t.organization_id=org),'[]'::jsonb));
end $$;
revoke all on function public.applicant_fee_summary(uuid),public.teacher_published_schedule() from public,anon,service_role;
grant execute on function public.applicant_fee_summary(uuid),public.teacher_published_schedule() to authenticated;
