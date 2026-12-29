-- Prevent overload at assignment time, not merely at timetable publication.
create or replace function public.academic_assignment_guard() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
declare term uuid; weekly_limit numeric; existing_hours numeric; total_hours numeric;
begin
 -- Serialize assignments to the same faculty member so simultaneous inserts cannot oversubscribe.
 select f.max_weekly_hours into weekly_limit from public.faculty_profiles f join public.organization_memberships m on m.organization_id=f.organization_id and m.user_id=f.user_id
 where f.organization_id=new.organization_id and f.id=new.faculty_profile_id and f.status='active' and m.status='active' and m.role in ('teacher','head_of_department') for update of f;
 if not found then raise exception 'Assignment requires active faculty'; end if;
 if not exists(select 1 from public.courses c where c.organization_id=new.organization_id and c.id=new.course_id and c.status='active') then raise exception 'Assignment requires active course'; end if;
 select s.academic_term_id into term from public.sections s where s.organization_id=new.organization_id and s.id=new.section_id and s.status in ('planned','active');
 if not found then raise exception 'Assignment requires active or planned section'; end if;
 select coalesce(sum(a.weekly_hours),0) into existing_hours from public.section_courses a join public.sections s on s.organization_id=a.organization_id and s.id=a.section_id join public.courses c on c.organization_id=a.organization_id and c.id=a.course_id
 where a.organization_id=new.organization_id and a.faculty_profile_id=new.faculty_profile_id and a.id is distinct from new.id and s.academic_term_id=term and s.status in ('planned','active') and c.status='active';
 total_hours:=existing_hours+new.weekly_hours;
 if total_hours>weekly_limit then raise exception 'LOAD_LIMIT: % planned teaching hours exceeds % weekly hours',total_hours,weekly_limit using errcode='22023'; end if;
 return new;
end $$;
