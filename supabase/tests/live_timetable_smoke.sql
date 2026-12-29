-- Run only on the seeded demo project with no timetable slots, section-course assignments or faculty. All temporary changes are rolled back.
do $test$
declare
 org uuid:='11111111-1111-4111-8111-111111111111'; dep uuid:='22222222-2222-4222-8222-222222222222'; term uuid:='44444444-4444-4444-8444-444444444444'; sec uuid:='66666666-6666-4666-8666-666666666666';
 coordinator uuid:=gen_random_uuid(); registrar uuid:=gen_random_uuid(); teacher uuid:=gen_random_uuid(); faculty uuid:=gen_random_uuid(); course uuid:=gen_random_uuid(); room uuid:=gen_random_uuid(); v uuid; snap jsonb; bad jsonb; good jsonb; res jsonb; slot1 uuid[]; slot2 uuid[]; ids text[]; denied bool:=false;
begin
 begin
 insert into auth.users(id,email,aud,role) values(coordinator,'timetable-coordinator-'||coordinator||'@example.invalid','authenticated','authenticated'),(registrar,'timetable-registrar-'||registrar||'@example.invalid','authenticated','authenticated'),(teacher,'timetable-teacher-'||teacher||'@example.invalid','authenticated','authenticated');
 insert into public.organization_memberships(organization_id,user_id,role) values(org,coordinator,'timetable_coordinator'),(org,registrar,'registrar'),(org,teacher,'teacher');
 insert into public.faculty_profiles(id,organization_id,user_id,department_id,employee_code,designation,max_weekly_hours) values(faculty,org,teacher,dep,'TT-TEST','Lecturer',8);
 insert into public.courses(id,organization_id,department_id,code,name,requires_lab,weekly_hours) values(course,org,dep,'TT_TEST','Demo laboratory',true,2);
 insert into public.rooms(id,organization_id,code,name,capacity,room_type) values(room,org,'TT_TEST','Demo laboratory room',30,'laboratory');
 update public.sections set capacity=34 where id=sec;
 insert into public.section_courses(organization_id,section_id,course_id,faculty_profile_id,weekly_hours) values(org,sec,course,faculty,2);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',coordinator,'role','authenticated','app_metadata',jsonb_build_object('active_organization_id',org))::text,true);
 if public.timetable_initialize_slots(term)<>30 then raise exception 'Slot count wrong'; end if;
 snap:=public.timetable_snapshot(term,'planned');
 if jsonb_array_length(snap->'requirements')<>2 or exists(select 1 from jsonb_array_elements(snap->'requirements') r where (r->>'size')::int<>17) then raise exception 'Expected 17+17 split: %',snap->'requirements'; end if;
 select array_agg(x->>'id' order by x->>'id') into ids from jsonb_array_elements(snap->'requirements') x;
 select array_agg(id order by start_minute) into slot1 from public.timetable_slots where organization_id=org and academic_term_id=term and day=1 and start_minute in(540,600);
 select array_agg(id order by start_minute) into slot2 from public.timetable_slots where organization_id=org and academic_term_id=term and day=2 and start_minute in(540,600);
 bad:=jsonb_build_array(jsonb_build_object('requirementId',ids[1],'roomId',room,'teacherId',faculty,'slotIds',slot1),jsonb_build_object('requirementId',ids[2],'roomId',room,'teacherId',faculty,'slotIds',slot1));
 good:=jsonb_set(bad,'{1,slotIds}',to_jsonb(slot2));
 v:=public.timetable_create_draft(term,'Rollback smoke test','planned');
 res:=public.timetable_save_draft(v,1,bad);
 if (res->>'saved')::boolean or not exists(select 1 from jsonb_array_elements(res->'conflicts') x where x->>'code'='TEACHER_CLASH') or exists(select 1 from public.timetable_meetings where version_id=v) then raise exception 'Invalid draft not rejected: %',res; end if;
 res:=public.timetable_save_draft(v,1,good);
 if not (res->>'saved')::boolean or (res->>'revision')::int<>2 then raise exception 'Save failed: %',res; end if;
 begin perform public.timetable_save_draft(v,1,good); exception when serialization_failure then denied:=true; end;
 if not denied then raise exception 'Stale revision not denied'; end if;
 res:=public.timetable_submit(v,2); if not (res->>'submitted')::boolean then raise exception 'Submit failed: %',res; end if;
 denied:=false; begin perform public.timetable_decide(v,3,true,'Invalid role'); exception when insufficient_privilege then denied:=true; end;
 if not denied then raise exception 'Coordinator publish allowed'; end if;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',registrar,'role','authenticated','app_metadata',jsonb_build_object('active_organization_id',org))::text,true);
 res:=public.timetable_decide(v,3,true,'Smoke test approval'); if not (res->>'published')::boolean then raise exception 'Publish failed: %',res; end if;
 if not exists(select 1 from public.timetable_workload(term) w where w.faculty_id=faculty and w.allocated_minutes=240 and w.max_minutes=480) then raise exception 'Published workload mismatch'; end if;
 raise exception using errcode='PZ001',message='Rollback successful test fixture';
 exception when sqlstate 'PZ001' then null;
 end;
end
$test$;
select 'PASS: split 34 into 17+17, clash rejection, save, stale-revision denial, submit, coordinator publish denial, registrar publish, workload; fixture rolled back' as result;