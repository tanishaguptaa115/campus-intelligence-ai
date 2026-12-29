-- Run against the seeded demo tenant. All writes are rolled back.
do $test$
declare
 org uuid:='11111111-1111-4111-8111-111111111111'; dep uuid:='22222222-2222-4222-8222-222222222222'; term uuid:='44444444-4444-4444-8444-444444444444'; sec uuid:='66666666-6666-4666-8666-666666666666';
 reg uuid:=gen_random_uuid(); teacher uuid:=gen_random_uuid(); student uuid:=gen_random_uuid(); coordinator uuid:=gen_random_uuid();
 fac uuid:=gen_random_uuid(); course uuid:=gen_random_uuid(); slot uuid; ver int; denied bool;
begin
 begin
 insert into auth.users(id,email,aud,role) select uid,uid||'@example.invalid','authenticated','authenticated' from unnest(array[reg,teacher,student,coordinator]) uid;
 insert into public.organization_memberships(organization_id,user_id,role) values(org,reg,'registrar'),(org,teacher,'teacher'),(org,student,'student'),(org,coordinator,'timetable_coordinator');
 perform set_config('request.jwt.claims',jsonb_build_object('sub',reg,'role','authenticated','app_metadata',jsonb_build_object('active_organization_id',org))::text,true);
 execute 'set local role authenticated';
 if not exists(select 1 from public.academic_faculty_candidates() c where c.user_id=teacher) or exists(select 1 from public.academic_faculty_candidates() c where c.user_id=student) then raise exception 'Candidate filter failed'; end if;
 denied:=false;
 begin insert into public.faculty_profiles(organization_id,user_id,department_id,employee_code,designation) values(org,student,dep,'TEST-BAD','Lecturer'); exception when raise_exception then denied:=true; end;
 if not denied then raise exception 'Student faculty incorrectly accepted'; end if;
 insert into public.faculty_profiles(id,organization_id,user_id,department_id,employee_code,designation) values(fac,org,teacher,dep,'TEST-AC','Lecturer');
 insert into public.courses(id,organization_id,department_id,code,name,weekly_hours) values(course,org,dep,'TEST_AC','Temporary course',2);
 update public.courses set name='Temporary revised course' where id=course and version=1 returning version into ver;
 if ver<>2 then raise exception 'Version did not advance'; end if;
 insert into public.section_courses(organization_id,section_id,course_id,faculty_profile_id,weekly_hours) values(org,sec,course,fac,2);
 perform public.academic_set_schedule_input(fac,'qualification',course,true);
 if not exists(select 1 from public.timetable_qualifications where faculty_profile_id=fac and course_id=course) then raise exception 'Qualification missing'; end if;
 perform public.academic_set_schedule_input(fac,'qualification',course,false);
 if exists(select 1 from public.timetable_qualifications where faculty_profile_id=fac and course_id=course) then raise exception 'Qualification removal failed'; end if;
 if not exists(select 1 from public.timetable_slots where academic_term_id=term and organization_id=org) then perform public.timetable_initialize_slots(term); end if;
 select id into slot from public.timetable_slots where academic_term_id=term and organization_id=org limit 1;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',coordinator,'role','authenticated','app_metadata',jsonb_build_object('active_organization_id',org))::text,true);
 perform public.academic_set_schedule_input(fac,'unavailability',slot,true);
 if not exists(select 1 from public.timetable_unavailability where faculty_profile_id=fac and slot_id=slot) then raise exception 'Availability missing'; end if;
 denied:=false; begin perform public.academic_set_schedule_input(fac,'qualification',course,true); exception when insufficient_privilege then denied:=true; end;
 if not denied then raise exception 'Coordinator qualification permission too broad'; end if;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',student,'role','authenticated','app_metadata',jsonb_build_object('active_organization_id',org))::text,true);
 denied:=false; begin insert into public.courses(organization_id,department_id,code,name) values(org,dep,'TEST_DENY','Denied course'); exception when insufficient_privilege then denied:=true; end;
 if not denied then raise exception 'Student course write incorrectly allowed'; end if;
 execute 'reset role';
 if not exists(select 1 from public.audit_events where object_id=course and actor_id=reg and action='academic.update') then raise exception 'Audit event missing'; end if;
 raise exception using errcode='PZ002',message='Rollback successful academic fixture';
 exception when sqlstate 'PZ002' then null;
 end;
end $test$;
select 'PASS: candidate role filter, identity guard, RLS, version advance, assignment, qualification add/remove, unavailable slot, coordinator restriction, audit; fixture rolled back' as result;
