do $test$
declare org uuid:='11111111-1111-4111-8111-111111111111'; dep uuid:='22222222-2222-4222-8222-222222222222'; sec uuid:='66666666-6666-4666-8666-666666666666';
 coordinator uuid:=gen_random_uuid(); teacher uuid:=gen_random_uuid(); fac uuid:=gen_random_uuid(); c1 uuid:=gen_random_uuid(); c2 uuid:=gen_random_uuid(); denied bool:=false; aid uuid;
begin
 begin
 insert into auth.users(id,email,aud,role) select x,x||'@example.invalid','authenticated','authenticated' from unnest(array[coordinator,teacher]) x;
 insert into public.organization_memberships(organization_id,user_id,role) values(org,coordinator,'timetable_coordinator'),(org,teacher,'teacher');
 insert into public.faculty_profiles(id,organization_id,user_id,department_id,employee_code,designation,max_weekly_hours) values(fac,org,teacher,dep,'LOAD-TEST','Lecturer',18);
 insert into public.courses(id,organization_id,department_id,code,name,weekly_hours) values(c1,org,dep,'LOAD_TEST_1','Test course one',16),(c2,org,dep,'LOAD_TEST_2','Test course two',4);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',coordinator,'role','authenticated','app_metadata',jsonb_build_object('active_organization_id',org))::text,true);
 execute 'set local role authenticated';
 insert into public.section_courses(organization_id,section_id,course_id,faculty_profile_id,weekly_hours) values(org,sec,c1,fac,16) returning id into aid;
 begin insert into public.section_courses(organization_id,section_id,course_id,faculty_profile_id,weekly_hours) values(org,sec,c2,fac,4);exception when invalid_parameter_value then if sqlerrm like 'LOAD_LIMIT:%20%18%' then denied:=true;else raise;end if;end;
 if not denied then raise exception '20 hours accepted against 18 hour limit';end if;
 insert into public.section_courses(organization_id,section_id,course_id,faculty_profile_id,weekly_hours) values(org,sec,c2,fac,2);
 update public.section_courses set weekly_hours=15 where id=aid;
 if (select sum(weekly_hours) from public.section_courses where faculty_profile_id=fac)<>17 then raise exception 'Edited load wrong';end if;
 execute 'reset role';
 raise exception using errcode='PZ005',message='Rollback successful load fixture';
 exception when sqlstate 'PZ005' then null;
 end;
end $test$;
select 'PASS: 16 + 4 rejected against 18 hours, 16 + 2 accepted, update excludes old row; fixture rolled back' as result;
