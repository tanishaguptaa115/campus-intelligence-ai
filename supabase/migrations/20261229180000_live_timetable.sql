-- P0 live timetable: authoritative snapshot, normalized occupancy and versioned approval.
create table public.timetable_slots (
 id uuid primary key default gen_random_uuid(),organization_id uuid not null,academic_term_id uuid not null,
 day smallint not null check(day between 1 and 7),start_minute smallint not null check(start_minute between 0 and 1439),
 end_minute smallint not null check(end_minute between 1 and 1440 and end_minute>start_minute),
 unique(organization_id,id),unique(organization_id,academic_term_id,day,start_minute),
 foreign key(organization_id,academic_term_id) references public.academic_terms(organization_id,id)
);
create table public.timetable_qualifications (
 organization_id uuid not null,faculty_profile_id uuid not null,course_id uuid not null,
 primary key(organization_id,faculty_profile_id,course_id),
 foreign key(organization_id,faculty_profile_id) references public.faculty_profiles(organization_id,id),
 foreign key(organization_id,course_id) references public.courses(organization_id,id)
);
create table public.timetable_unavailability (
 organization_id uuid not null,faculty_profile_id uuid not null,slot_id uuid not null,
 primary key(organization_id,faculty_profile_id,slot_id),
 foreign key(organization_id,faculty_profile_id) references public.faculty_profiles(organization_id,id),
 foreign key(organization_id,slot_id) references public.timetable_slots(organization_id,id)
);
create table public.timetable_versions (
 id uuid primary key default gen_random_uuid(),organization_id uuid not null,academic_term_id uuid not null,
 label text not null check(length(trim(label)) between 2 and 100),capacity_mode text not null check(capacity_mode in ('enrolled','planned')),
 status text not null default 'draft' check(status in ('draft','submitted','published','archived','rejected')),
 revision integer not null default 1 check(revision>0),source_snapshot jsonb not null,
 created_by uuid not null references auth.users(id),created_at timestamptz not null default now(),
 submitted_by uuid references auth.users(id),submitted_at timestamptz,published_by uuid references auth.users(id),published_at timestamptz,decision_reason text,
 unique(organization_id,id),foreign key(organization_id,academic_term_id) references public.academic_terms(organization_id,id)
);
create unique index timetable_one_published_per_term on public.timetable_versions(organization_id,academic_term_id) where status='published';
create table public.timetable_meetings (
 id uuid primary key default gen_random_uuid(),organization_id uuid not null,version_id uuid not null,requirement_key text not null,
 section_id uuid not null,course_id uuid not null,room_id uuid not null,faculty_profile_id uuid not null,
 group_key text,partition_key text,student_count integer not null check(student_count>0),duration_minutes integer not null check(duration_minutes>0),
 slot_ids uuid[] not null check(cardinality(slot_ids)>0),locked boolean not null default false,
 unique(organization_id,id),unique(organization_id,version_id,requirement_key),
 foreign key(organization_id,version_id) references public.timetable_versions(organization_id,id),
 foreign key(organization_id,section_id) references public.sections(organization_id,id),
 foreign key(organization_id,course_id) references public.courses(organization_id,id),
 foreign key(organization_id,room_id) references public.rooms(organization_id,id),
 foreign key(organization_id,faculty_profile_id) references public.faculty_profiles(organization_id,id)
);
create table public.timetable_meeting_slots (
 organization_id uuid not null,version_id uuid not null,meeting_id uuid not null,slot_id uuid not null,
 room_id uuid not null,faculty_profile_id uuid not null,
 primary key(organization_id,meeting_id,slot_id),
 unique(organization_id,version_id,slot_id,room_id),unique(organization_id,version_id,slot_id,faculty_profile_id),
 foreign key(organization_id,version_id) references public.timetable_versions(organization_id,id),
 foreign key(organization_id,meeting_id) references public.timetable_meetings(organization_id,id) on delete cascade,
 foreign key(organization_id,slot_id) references public.timetable_slots(organization_id,id),
 foreign key(organization_id,room_id) references public.rooms(organization_id,id),
 foreign key(organization_id,faculty_profile_id) references public.faculty_profiles(organization_id,id)
);
do $$
declare t text;
begin
 foreach t in array array['timetable_slots','timetable_qualifications','timetable_unavailability','timetable_versions','timetable_meetings','timetable_meeting_slots'] loop
 execute format('alter table public.%I enable row level security',t);
 execute format('revoke all on public.%I from anon,authenticated',t);
 execute format('grant select on public.%I to authenticated',t);
 execute format('create policy timetable_staff_read on public.%I for select to authenticated using (organization_id=(select public.current_organization_id()) and public.has_org_role(organization_id,array[''timetable_coordinator'',''registrar'',''head_of_department'',''system_administrator'']))',t);
 end loop;
end $$;
-- Prevent overlapping slots regardless of insertion path. The term row serializes changes.
create function public.timetable_slot_guard() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 perform 1 from public.academic_terms where organization_id=new.organization_id and id=new.academic_term_id for update;
 if exists(select 1 from public.timetable_slots s where s.organization_id=new.organization_id and s.academic_term_id=new.academic_term_id and s.day=new.day and s.id<>new.id and s.start_minute<new.end_minute and new.start_minute<s.end_minute) then raise exception 'Overlapping timetable slots'; end if;
 return new;
end $$;
create trigger timetable_slot_no_overlap before insert or update on public.timetable_slots for each row execute function public.timetable_slot_guard();
revoke all on function public.timetable_slot_guard() from public,anon,authenticated,service_role;
create function public.timetable_initialize_slots(p_term uuid)
returns integer language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare org uuid:=public.current_organization_id(); n integer;
begin
 if org is null or not public.has_org_role(org,array['timetable_coordinator','registrar']) then raise exception 'Timetable role required' using errcode='42501'; end if;
 perform 1 from public.academic_terms where organization_id=org and id=p_term and status in ('planned','active') for update;
 if not found then raise exception 'Term unavailable'; end if;
 if exists(select 1 from public.timetable_slots where organization_id=org and academic_term_id=p_term) then raise exception 'Slots already configured'; end if;
 insert into public.timetable_slots(organization_id,academic_term_id,day,start_minute,end_minute)
 select org,p_term,d,s,s+60 from generate_series(1,5) d cross join unnest(array[540,600,660,720,840,900]) s;
 get diagnostics n=row_count;
 insert into public.audit_events(organization_id,actor_id,action,object_type,object_id,request_id) values(org,auth.uid(),'timetable.slots_initialized','academic_term',p_term,gen_random_uuid()::text);
 return n;
end $$;
-- Authoritative snapshot. The caller cannot supply capacities, qualifications or requirements.
create function public.timetable_snapshot(p_term uuid,p_capacity_mode text default 'enrolled')
returns jsonb language plpgsql stable security definer set search_path=pg_catalog,public,auth as $$
declare org uuid:=public.current_organization_id(); result jsonb;
begin
 if org is null or not public.has_org_role(org,array['timetable_coordinator','registrar','head_of_department','system_administrator']) then raise exception 'Timetable role required' using errcode='42501'; end if;
 if p_capacity_mode is null or p_capacity_mode not in ('enrolled','planned') then raise exception 'Invalid capacity mode'; end if;
 if not exists(select 1 from public.academic_terms where organization_id=org and id=p_term and status in ('planned','active')) then raise exception 'Term unavailable'; end if;
 with section_sizes as (
 select s.id,s.name,s.capacity,(select count(*) from public.student_enrollments e where e.organization_id=org and e.section_id=s.id)::int as enrolled
 from public.sections s where s.organization_id=org and s.academic_term_id=p_term and s.status in ('planned','active')
 ), base as (
 select a.id as assignment_id,s.id section_id,s.name section_name,s.enrolled,
 case when p_capacity_mode='planned' then greatest(s.capacity,s.enrolled) else s.enrolled end as size,
 c.id course_id,c.name course_name,case when c.requires_lab then 'lab' else 'classroom' end as room_type,
 (a.weekly_hours*60)::int as weekly_minutes,case when c.requires_lab then 120 else 60 end as block_minutes,
 case when c.requires_lab then coalesce((select max(r.capacity) from public.rooms r where r.organization_id=org and r.status='available' and r.room_type='laboratory'),0) else 0 end as max_lab
 from public.section_courses a join section_sizes s on s.id=a.section_id join public.courses c on c.organization_id=a.organization_id and c.id=a.course_id
 where a.organization_id=org and c.status='active'
 ), grouped as (
 select *,case when room_type='lab' and max_lab>0 and size>max_lab then ceil(size::numeric/max_lab)::int else 1 end as group_count from base where size>0
 ), req as (
 select assignment_id::text||':'||m||':'||g as id,section_id,section_name,course_id,course_name,room_type,
 case when group_count>1 then section_id::text||':'||group_count||':'||g end as group_id,
 case when group_count>1 then section_id::text||':'||group_count end as partition_id,
 size/group_count+case when g<=size%group_count then 1 else 0 end as group_size,
 least(block_minutes,weekly_minutes-(m-1)*block_minutes) as minutes
 from grouped cross join lateral generate_series(1,ceil(weekly_minutes::numeric/block_minutes)::int) m cross join lateral generate_series(1,group_count) g
 ), qual as (
 select faculty_profile_id,course_id from public.timetable_qualifications where organization_id=org
 union select faculty_profile_id,course_id from public.section_courses where organization_id=org and faculty_profile_id is not null
 )
 select jsonb_build_object(
 'slots',coalesce((select jsonb_agg(jsonb_build_object('id',id,'day',day,'start',start_minute,'end',end_minute) order by day,start_minute) from public.timetable_slots where organization_id=org and academic_term_id=p_term),'[]'::jsonb),
 'rooms',coalesce((select jsonb_agg(jsonb_build_object('id',id,'label',name,'type',case when room_type='laboratory' then 'lab' else room_type end,'capacity',capacity) order by id) from public.rooms where organization_id=org and status='available'),'[]'::jsonb),
 'teachers',coalesce((select jsonb_agg(jsonb_build_object('id',f.id,'label',f.employee_code||' · '||f.designation,'maxMinutes',(f.max_weekly_hours*60)::int,
 'qualifiedCourseIds',coalesce((select jsonb_agg(q.course_id order by q.course_id) from qual q where q.faculty_profile_id=f.id),'[]'::jsonb),
 'unavailableSlotIds',coalesce((select jsonb_agg(u.slot_id order by u.slot_id) from public.timetable_unavailability u join public.timetable_slots x on x.organization_id=u.organization_id and x.id=u.slot_id where u.organization_id=org and u.faculty_profile_id=f.id and x.academic_term_id=p_term),'[]'::jsonb)) order by f.id)
 from public.faculty_profiles f join public.organization_memberships m on m.organization_id=f.organization_id and m.user_id=f.user_id where f.organization_id=org and f.status='active' and m.status='active' and m.role in ('teacher','head_of_department')),'[]'::jsonb),
 'requirements',coalesce((select jsonb_agg(jsonb_build_object('id',id,'sectionId',section_id,'sectionLabel',section_name,'courseId',course_id,'courseLabel',course_name,'roomType',room_type,'groupId',group_id,'partitionId',partition_id,'size',group_size,'minutes',minutes) order by id) from req),'[]'::jsonb),
 'sectionSizes',coalesce((select jsonb_agg(jsonb_build_object('id',id,'label',name,'enrolled',enrolled,'capacity',capacity) order by id) from section_sizes),'[]'::jsonb),
 'capacityMode',p_capacity_mode,
 'omittedEmptySections',coalesce((select jsonb_agg(id order by id) from section_sizes where enrolled=0 and p_capacity_mode='enrolled'),'[]'::jsonb)
 ) into result;
 if jsonb_array_length(result->'requirements')>1000 then raise exception 'Snapshot exceeds 1000 meetings; split the scheduling scope'; end if;
 return result;
end $$;
-- Independent server-side checker. The browser cannot override academic constraints.
create function public.timetable_check(p_snapshot jsonb,p_placements jsonb,p_require_all boolean default true)
returns jsonb language sql stable set search_path=pg_catalog,public as $$
 with r as (select * from jsonb_to_recordset(p_snapshot->'requirements') as x(id text,"sectionId" text,"courseId" text,"roomType" text,"groupId" text,"partitionId" text,size int,minutes int)),
 t as (select * from jsonb_to_recordset(p_snapshot->'teachers') as x(id text,"maxMinutes" int,"qualifiedCourseIds" jsonb,"unavailableSlotIds" jsonb)),
 room as (select * from jsonb_to_recordset(p_snapshot->'rooms') as x(id text,type text,capacity int)),
 slots as (select * from jsonb_to_recordset(p_snapshot->'slots') as x(id text,day int,start int,"end" int)),
 p as (select * from jsonb_to_recordset(p_placements) as x("requirementId" text,"roomId" text,"teacherId" text,"slotIds" jsonb,locked boolean)),
 cells as (select p."requirementId" as rid,p."roomId" room_id,p."teacherId" teacher_id,x.value as slot_id,s.day,s.start,s."end"
 from p cross join lateral jsonb_array_elements_text(coalesce(p."slotIds",'[]'::jsonb)) x left join slots s on s.id=x.value),
 duration as (select rid,count(*) cnt,count(distinct slot_id) distinct_cnt,count(day) valid_cnt,count(distinct day) days,sum("end"-start) minutes,max("end")-min(start) span from cells group by rid),
 violations as (
 select 'DUPLICATE_MEETING' code,array[p."requirementId"] ids,'Meeting placed more than once' message from p group by p."requirementId" having count(*)>1
 union all select 'UNKNOWN_RESOURCE',array[p."requirementId"],'Unknown meeting, teacher or room' from p left join r on r.id=p."requirementId" left join t on t.id=p."teacherId" left join room on room.id=p."roomId" where r.id is null or t.id is null or room.id is null
 union all select 'INVALID_DURATION',array[p."requirementId"],'Slots must be contiguous and equal required duration' from p join r on r.id=p."requirementId" left join duration d on d.rid=r.id where d.cnt is null or d.cnt<>d.distinct_cnt or d.cnt<>d.valid_cnt or d.days<>1 or d.minutes<>r.minutes or d.span<>r.minutes
 union all select 'ROOM_CAPACITY',array[r.id],r.size||' students in '||room.capacity||' seats' from p join r on r.id=p."requirementId" join room on room.id=p."roomId" where room.capacity<r.size
 union all select 'ROOM_TYPE',array[r.id],'Wrong room type' from p join r on r.id=p."requirementId" join room on room.id=p."roomId" where room.type<>r."roomType"
 union all select 'TEACHER_QUALIFICATION',array[r.id],'Teacher not qualified' from p join r on r.id=p."requirementId" join t on t.id=p."teacherId" where not (t."qualifiedCourseIds" ? r."courseId")
 union all select 'TEACHER_UNAVAILABLE',array[c.rid],'Teacher unavailable' from cells c join t on t.id=c.teacher_id where t."unavailableSlotIds" ? c.slot_id
 union all select 'TEACHER_WORKLOAD',array_agg(r.id),'Teacher workload exceeds limit' from p join r on r.id=p."requirementId" join t on t.id=p."teacherId" group by t.id,t."maxMinutes" having sum(r.minutes)>t."maxMinutes"
 union all select 'ROOM_CLASH',array[a.rid,b.rid],'Room double-booked' from cells a join cells b on a.rid<b.rid and a.slot_id=b.slot_id and a.room_id=b.room_id
 union all select 'TEACHER_CLASH',array[a.rid,b.rid],'Teacher double-booked' from cells a join cells b on a.rid<b.rid and a.slot_id=b.slot_id and a.teacher_id=b.teacher_id
 union all select 'SECTION_CLASH',array[a.rid,b.rid],'Overlapping student groups' from cells a join cells b on a.rid<b.rid and a.slot_id=b.slot_id join r ra on ra.id=a.rid join r rb on rb.id=b.rid where ra."sectionId"=rb."sectionId" and (ra."groupId" is null or rb."groupId" is null or ra."partitionId" is distinct from rb."partitionId" or ra."groupId"=rb."groupId")
 union all select 'UNPLACED',array[r.id],'Required meeting not placed' from r where p_require_all and not exists(select 1 from p where p."requirementId"=r.id)
 )
 select coalesce(jsonb_agg(jsonb_build_object('code',code,'requirementIds',ids,'message',message) order by code,ids::text),'[]'::jsonb) from (select distinct * from violations) v
$$;
create function public.timetable_read_placements(p_version uuid,p_org uuid)
returns jsonb language sql stable set search_path=pg_catalog,public as $$
 select coalesce(jsonb_agg(jsonb_build_object('requirementId',requirement_key,'roomId',room_id,'teacherId',faculty_profile_id,'slotIds',slot_ids,'locked',locked) order by requirement_key),'[]'::jsonb)
 from public.timetable_meetings where organization_id=p_org and version_id=p_version
$$;
create function public.timetable_create_draft(p_term uuid,p_label text,p_capacity_mode text)
returns uuid language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare org uuid:=public.current_organization_id(); snapshot jsonb; vid uuid;
begin
 if org is null or not public.has_org_role(org,array['timetable_coordinator']) then raise exception 'Coordinator role required' using errcode='42501'; end if;
 perform 1 from public.academic_terms where organization_id=org and id=p_term for update;
 if not found then raise exception 'Term unavailable'; end if;
 snapshot:=public.timetable_snapshot(p_term,p_capacity_mode);
 insert into public.timetable_versions(organization_id,academic_term_id,label,capacity_mode,source_snapshot,created_by) values(org,p_term,trim(p_label),p_capacity_mode,snapshot,auth.uid()) returning id into vid;
 insert into public.audit_events(organization_id,actor_id,action,object_type,object_id,request_id) values(org,auth.uid(),'timetable.draft_created','timetable_version',vid,gen_random_uuid()::text);
 return vid;
end $$;
create function public.timetable_save_draft(p_version uuid,p_revision integer,p_placements jsonb)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare org uuid:=public.current_organization_id(); v public.timetable_versions%rowtype; snap jsonb; problems jsonb; item record; r jsonb; mid uuid;
begin
 if org is null or not public.has_org_role(org,array['timetable_coordinator']) then raise exception 'Coordinator role required' using errcode='42501'; end if;
 if jsonb_typeof(p_placements) is distinct from 'array' or jsonb_array_length(p_placements)>1000 then raise exception 'Invalid placement array'; end if;
 select * into v from public.timetable_versions where organization_id=org and id=p_version for update;
 if not found or v.status<>'draft' then raise exception 'Editable draft required'; end if;
 if v.revision is distinct from p_revision then raise exception 'STALE_VERSION: reload draft' using errcode='40001'; end if;
 snap:=public.timetable_snapshot(v.academic_term_id,v.capacity_mode);
 if snap is distinct from v.source_snapshot then raise exception 'STALE_INPUTS: academic records changed, create new draft'; end if;
 problems:=public.timetable_check(snap,p_placements,false);
 if jsonb_array_length(problems)>0 then return jsonb_build_object('saved',false,'conflicts',problems); end if;
 if exists(select 1 from public.timetable_meetings m where m.organization_id=org and m.version_id=v.id and m.locked and not exists(
 select 1 from jsonb_to_recordset(p_placements) x("requirementId" text,"roomId" uuid,"teacherId" uuid,"slotIds" uuid[],locked boolean) where x."requirementId"=m.requirement_key and x."roomId"=m.room_id and x."teacherId"=m.faculty_profile_id and x."slotIds"=m.slot_ids))
 then raise exception 'Locked meeting cannot be moved or removed in the same save; unlock first'; end if;
 delete from public.timetable_meetings where organization_id=org and version_id=v.id;
 for item in select * from jsonb_to_recordset(p_placements) x("requirementId" text,"roomId" uuid,"teacherId" uuid,"slotIds" uuid[],locked boolean) loop
 select value into r from jsonb_array_elements(snap->'requirements') where value->>'id'=item."requirementId";
 insert into public.timetable_meetings(organization_id,version_id,requirement_key,section_id,course_id,room_id,faculty_profile_id,group_key,partition_key,student_count,duration_minutes,slot_ids,locked)
 values(org,v.id,item."requirementId",(r->>'sectionId')::uuid,(r->>'courseId')::uuid,item."roomId",item."teacherId",r->>'groupId',r->>'partitionId',(r->>'size')::int,(r->>'minutes')::int,item."slotIds",coalesce(item.locked,false)) returning id into mid;
 insert into public.timetable_meeting_slots(organization_id,version_id,meeting_id,slot_id,room_id,faculty_profile_id)
 select org,v.id,mid,s,item."roomId",item."teacherId" from unnest(item."slotIds") s;
 end loop;
 update public.timetable_versions set revision=revision+1 where id=v.id;
 insert into public.audit_events(organization_id,actor_id,action,object_type,object_id,after_json,request_id) values(org,auth.uid(),'timetable.draft_saved','timetable_version',v.id,jsonb_build_object('revision',v.revision+1,'meetings',jsonb_array_length(p_placements)),gen_random_uuid()::text);
 return jsonb_build_object('saved',true,'revision',v.revision+1,'conflicts',public.timetable_check(snap,p_placements,true));
end $$;
create function public.timetable_submit(p_version uuid,p_revision integer)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare org uuid:=public.current_organization_id(); v public.timetable_versions%rowtype; snap jsonb; problems jsonb;
begin
 if org is null or not public.has_org_role(org,array['timetable_coordinator']) then raise exception 'Coordinator role required' using errcode='42501'; end if;
 select * into v from public.timetable_versions where organization_id=org and id=p_version for update;
 if not found or v.status<>'draft' then raise exception 'Editable draft required'; end if;
 if v.revision is distinct from p_revision then raise exception 'STALE_VERSION' using errcode='40001'; end if;
 snap:=public.timetable_snapshot(v.academic_term_id,v.capacity_mode);
 if snap is distinct from v.source_snapshot then raise exception 'STALE_INPUTS: create new draft'; end if;
 if jsonb_array_length(snap->'requirements')=0 then raise exception 'No academic meeting requirements'; end if;
 problems:=public.timetable_check(snap,public.timetable_read_placements(v.id,org),true);
 if jsonb_array_length(problems)>0 then return jsonb_build_object('submitted',false,'conflicts',problems); end if;
 update public.timetable_versions set status='submitted',revision=revision+1,submitted_by=auth.uid(),submitted_at=now() where id=v.id;
 insert into public.audit_events(organization_id,actor_id,action,object_type,object_id,request_id) values(org,auth.uid(),'timetable.submitted','timetable_version',v.id,gen_random_uuid()::text);
 return jsonb_build_object('submitted',true,'revision',v.revision+1);
end $$;
create function public.timetable_decide(p_version uuid,p_revision integer,p_publish boolean,p_reason text)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare org uuid:=public.current_organization_id(); v public.timetable_versions%rowtype; snap jsonb; problems jsonb; target_term uuid;
begin
 if org is null or not public.has_org_role(org,array['registrar']) then raise exception 'Registrar role required' using errcode='42501'; end if;
 if p_publish is null or length(trim(coalesce(p_reason,''))) not between 3 and 500 then raise exception 'Decision reason required'; end if;
 select academic_term_id into target_term from public.timetable_versions where organization_id=org and id=p_version;
 if not found then raise exception 'Version unavailable'; end if;
 perform 1 from public.academic_terms where organization_id=org and id=target_term for update;
 select * into v from public.timetable_versions where organization_id=org and id=p_version for update;
 if not found or v.status<>'submitted' then raise exception 'Submitted version required'; end if;
 if v.revision is distinct from p_revision then raise exception 'STALE_VERSION' using errcode='40001'; end if;
 if v.submitted_by=auth.uid() then raise exception 'Registrar must be independent of coordinator' using errcode='42501'; end if;
 if p_publish then
 snap:=public.timetable_snapshot(v.academic_term_id,v.capacity_mode);
 if snap is distinct from v.source_snapshot then raise exception 'STALE_INPUTS: create new draft'; end if;
 if jsonb_array_length(snap->'requirements')=0 then raise exception 'No academic meeting requirements'; end if;
 problems:=public.timetable_check(snap,public.timetable_read_placements(v.id,org),true);
 if jsonb_array_length(problems)>0 then return jsonb_build_object('published',false,'conflicts',problems); end if;
 update public.timetable_versions set status='archived',revision=revision+1 where organization_id=org and academic_term_id=v.academic_term_id and status='published';
 update public.timetable_versions set status='published',revision=revision+1,published_by=auth.uid(),published_at=now(),decision_reason=trim(p_reason) where id=v.id;
 else update public.timetable_versions set status='rejected',revision=revision+1,decision_reason=trim(p_reason) where id=v.id; end if;
 insert into public.audit_events(organization_id,actor_id,action,object_type,object_id,request_id) values(org,auth.uid(),case when p_publish then 'timetable.published' else 'timetable.rejected' end,'timetable_version',v.id,gen_random_uuid()::text);
 return jsonb_build_object('published',p_publish,'status',case when p_publish then 'published' else 'rejected' end,'revision',v.revision+1);
end $$;
create function public.timetable_workload(p_term uuid)
returns table(faculty_id uuid,employee_code text,designation text,allocated_minutes bigint,max_minutes integer)
language plpgsql stable security definer set search_path=pg_catalog,public,auth as $$
declare org uuid:=public.current_organization_id();
begin
 if org is null or not public.has_org_role(org,array['timetable_coordinator','registrar','head_of_department','system_administrator']) then raise exception 'Timetable role required' using errcode='42501'; end if;
 return query select f.id,f.employee_code,f.designation,coalesce((select sum(m.duration_minutes) from public.timetable_meetings m join public.timetable_versions v on v.organization_id=m.organization_id and v.id=m.version_id where m.organization_id=org and m.faculty_profile_id=f.id and v.academic_term_id=p_term and v.status='published'),0)::bigint,(f.max_weekly_hours*60)::int
 from public.faculty_profiles f where f.organization_id=org and f.status='active' order by f.employee_code;
end $$;
revoke all on function public.timetable_check(jsonb,jsonb,boolean),public.timetable_read_placements(uuid,uuid) from public,anon,authenticated,service_role;
revoke all on function public.timetable_initialize_slots(uuid),public.timetable_snapshot(uuid,text),public.timetable_create_draft(uuid,text,text),public.timetable_save_draft(uuid,integer,jsonb),public.timetable_submit(uuid,integer),public.timetable_decide(uuid,integer,boolean,text),public.timetable_workload(uuid) from public,anon,service_role;
grant execute on function public.timetable_initialize_slots(uuid),public.timetable_snapshot(uuid,text),public.timetable_create_draft(uuid,text,text),public.timetable_save_draft(uuid,integer,jsonb),public.timetable_submit(uuid,integer),public.timetable_decide(uuid,integer,boolean,text),public.timetable_workload(uuid) to authenticated;
