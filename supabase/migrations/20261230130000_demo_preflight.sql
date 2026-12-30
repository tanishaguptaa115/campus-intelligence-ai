-- Narrow service-only inspection for the single fictional demo tenant.
-- No direct grants on protected timetable/finance/guardian tables are widened.
create function public.demo_preflight() returns jsonb
language plpgsql stable security definer set search_path=pg_catalog,public,auth as $$
declare org uuid:='11111111-1111-4111-8111-111111111111'; result jsonb;
begin
 if not exists(select 1 from public.organizations where id=org and name='Aster Demo University' and status='active') then raise exception 'Dedicated fictional demo campus unavailable' using errcode='42501';end if;
 select jsonb_build_object(
 'organization_memberships',(select count(*) from public.organization_memberships where organization_id=org),
 'admission_applications',(select count(*) from public.admission_applications where organization_id=org),
 'student_enrollments',(select count(*) from public.student_enrollments where organization_id=org),
 'faculty_profiles',(select count(*) from public.faculty_profiles where organization_id=org),
 'timetable_versions',(select count(*) from public.timetable_versions where organization_id=org),
 'timetable_slots',(select count(*) from public.timetable_slots where organization_id=org),
 'finance_payments',(select count(*) from public.finance_payments where organization_id=org),
 'parent_notices',(select count(*) from public.parent_notices where organization_id=org)) into result;
 return result;
end $$;
revoke all on function public.demo_preflight() from public,anon,authenticated;
grant execute on function public.demo_preflight() to service_role;
