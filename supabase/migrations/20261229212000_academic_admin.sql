-- Academic setup uses existing RLS policies. Add auditable edits and guarded scheduling controls.
create function public.academic_change_audit() returns trigger language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare a jsonb; b jsonb; row_data jsonb;
begin
 if tg_op<>'INSERT' then a:=to_jsonb(old); end if;
 if tg_op<>'DELETE' then b:=to_jsonb(new); end if;
 row_data:=coalesce(b,a);
 if auth.uid() is not null then
 insert into public.audit_events(organization_id,actor_id,action,object_type,object_id,before_json,after_json,request_id)
 values((row_data->>'organization_id')::uuid,auth.uid(),'academic.'||lower(tg_op),tg_table_name,(row_data->>'id')::uuid,
 case when a is not null then jsonb_build_object('version',a->'version','status',a->'status') end,
 case when b is not null then jsonb_build_object('version',b->'version','status',b->'status') end,gen_random_uuid()::text);
 end if;
 if tg_op='DELETE' then return old; end if; return new;
end $$;
do $$ declare t text; begin
 foreach t in array array['departments','programmes','academic_terms','sections','courses','rooms','faculty_profiles','section_courses'] loop
 execute format('create trigger academic_change_audit after insert or update or delete on public.%I for each row execute function public.academic_change_audit()',t);
 end loop;
end $$;
create function public.academic_faculty_guard() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 if new.status='active' and not exists(select 1 from public.organization_memberships m where m.organization_id=new.organization_id and m.user_id=new.user_id and m.status='active' and m.role in ('teacher','head_of_department')) then
 raise exception 'Active teacher or department head membership required';
 end if;
 if tg_op='UPDATE' and (new.organization_id<>old.organization_id or new.user_id<>old.user_id) then raise exception 'Faculty identity cannot be reassigned'; end if;
 return new;
end $$;
create trigger academic_faculty_guard before insert or update on public.faculty_profiles for each row execute function public.academic_faculty_guard();
create function public.academic_assignment_guard() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 if not exists(select 1 from public.faculty_profiles f join public.organization_memberships m on m.organization_id=f.organization_id and m.user_id=f.user_id where f.organization_id=new.organization_id and f.id=new.faculty_profile_id and f.status='active' and m.status='active' and m.role in ('teacher','head_of_department')) then raise exception 'Assignment requires active faculty'; end if;
 if not exists(select 1 from public.courses c where c.organization_id=new.organization_id and c.id=new.course_id and c.status='active') then raise exception 'Assignment requires active course'; end if;
 if not exists(select 1 from public.sections s where s.organization_id=new.organization_id and s.id=new.section_id and s.status in ('planned','active')) then raise exception 'Assignment requires active or planned section'; end if;
 return new;
end $$;
create trigger academic_assignment_guard before insert or update on public.section_courses for each row execute function public.academic_assignment_guard();
create function public.academic_faculty_candidates()
returns table(user_id uuid,display_name text,role text)
language plpgsql stable security definer set search_path=pg_catalog,public,auth as $$
declare org uuid:=public.current_organization_id();
begin
 if org is null or not public.has_org_role(org,array['registrar','system_administrator','head_of_department']) then raise exception 'Faculty administrator required' using errcode='42501'; end if;
 return query select m.user_id,coalesce(nullif(trim(u.full_name),''),'Staff '||left(m.user_id::text,8)),m.role from public.organization_memberships m left join public.user_profiles u on u.id=m.user_id where m.organization_id=org and m.status='active' and m.role in ('teacher','head_of_department') and not exists(select 1 from public.faculty_profiles f where f.organization_id=org and f.user_id=m.user_id) order by 2;
end $$;
create function public.academic_set_schedule_input(p_faculty uuid,p_kind text,p_target uuid,p_enabled boolean)
returns void language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare org uuid:=public.current_organization_id(); role_ok boolean; touched integer;
begin
 if p_kind='qualification' then role_ok:=public.has_org_role(org,array['registrar','system_administrator','head_of_department']);
 elsif p_kind='unavailability' then role_ok:=public.has_org_role(org,array['registrar','system_administrator','head_of_department','timetable_coordinator']);
 else raise exception 'Invalid schedule input kind'; end if;
 if org is null or not coalesce(role_ok,false) or p_enabled is null then raise exception 'Schedule input permission required' using errcode='42501'; end if;
 if not exists(select 1 from public.faculty_profiles f where f.organization_id=org and f.id=p_faculty) then raise exception 'Faculty unavailable'; end if;
 if p_kind='qualification' then
 if not exists(select 1 from public.courses c where c.organization_id=org and c.id=p_target and (not p_enabled or c.status='active')) then raise exception 'Course unavailable'; end if;
 if p_enabled then insert into public.timetable_qualifications(organization_id,faculty_profile_id,course_id) values(org,p_faculty,p_target) on conflict do nothing;
 else delete from public.timetable_qualifications where organization_id=org and faculty_profile_id=p_faculty and course_id=p_target; end if;
 else
 if not exists(select 1 from public.timetable_slots s where s.organization_id=org and s.id=p_target) then raise exception 'Slot unavailable'; end if;
 if p_enabled then insert into public.timetable_unavailability(organization_id,faculty_profile_id,slot_id) values(org,p_faculty,p_target) on conflict do nothing;
 else delete from public.timetable_unavailability where organization_id=org and faculty_profile_id=p_faculty and slot_id=p_target; end if;
 end if;
 get diagnostics touched=row_count;
 if touched>0 then insert into public.audit_events(organization_id,actor_id,action,object_type,object_id,after_json,request_id)
 values(org,auth.uid(),'academic.'||p_kind,'faculty_profile',p_faculty,jsonb_build_object('target',p_target,'enabled',p_enabled),gen_random_uuid()::text); end if;
end $$;
revoke all on function public.academic_change_audit(),public.academic_faculty_guard(),public.academic_assignment_guard() from public,anon,authenticated,service_role;
revoke all on function public.academic_faculty_candidates(),public.academic_set_schedule_input(uuid,text,uuid,boolean) from public,anon,service_role;
grant execute on function public.academic_faculty_candidates(),public.academic_set_schedule_input(uuid,text,uuid,boolean) to authenticated;
