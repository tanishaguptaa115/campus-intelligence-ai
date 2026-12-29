-- P0 ParentConnect: institution-verified, expiring link; guardian-controlled topic consent.
alter table public.student_enrollments add constraint student_enrollments_org_id_unique unique(organization_id,id);
create table public.guardian_links (
 id uuid primary key default gen_random_uuid(),organization_id uuid not null,enrollment_id uuid not null,guardian_id uuid not null,
 status text not null default 'pending' check(status in ('pending','verified','revoked')),
 authorized_until date not null, verification_basis text not null check(length(trim(verification_basis)) between 8 and 240),
 created_by uuid not null references auth.users(id),verified_by uuid references auth.users(id),created_at timestamptz not null default now(),
 unique(organization_id,id),unique(organization_id,enrollment_id,guardian_id),
 foreign key(organization_id,enrollment_id) references public.student_enrollments(organization_id,id),
 foreign key(organization_id,guardian_id) references public.organization_memberships(organization_id,user_id)
);
create table public.guardian_consents (
 id bigint generated always as identity primary key,organization_id uuid not null,link_id uuid not null,
 topic text not null check(topic in ('timetable','attendance','fees','notices')),granted boolean not null,
 notice_version text not null default 'privacy-1',recorded_at timestamptz not null default now(),actor_id uuid not null references auth.users(id),
 foreign key(organization_id,link_id) references public.guardian_links(organization_id,id)
);
create index guardian_consent_latest on public.guardian_consents(organization_id,link_id,topic,id desc);
create table public.parent_notices (
 id uuid primary key default gen_random_uuid(),organization_id uuid not null,section_id uuid not null,
 topic text not null check(topic='timetable'),template_version text not null default 'TT-CHANGE-01',
 created_by uuid not null references auth.users(id),created_at timestamptz not null default now(),
 not_before timestamptz not null,unique(organization_id,id),
 foreign key(organization_id,section_id) references public.sections(organization_id,id)
);
create table public.parent_deliveries (
 id uuid primary key default gen_random_uuid(),organization_id uuid not null,notice_id uuid not null,link_id uuid not null,
 status text not null check(status in ('queued','delivered','skipped_consent','skipped_link','skipped_limit')),
 processed_at timestamptz,unique(organization_id,notice_id,link_id),
 foreign key(organization_id,notice_id) references public.parent_notices(organization_id,id),
 foreign key(organization_id,link_id) references public.guardian_links(organization_id,id)
);
do $$ declare t text; begin
 foreach t in array array['guardian_links','guardian_consents','parent_notices','parent_deliveries'] loop
 execute format('alter table public.%I enable row level security',t); execute format('revoke all on public.%I from public,anon,authenticated',t);
 end loop;
end $$;
-- No direct client reads/writes: all access through scoped RPCs, including inbox.
create function public.parent_staff(p_org uuid) returns boolean language sql stable security definer set search_path=pg_catalog,public as $$
 select p_org=public.current_organization_id() and public.has_org_role(p_org,array['registrar','system_administrator','admissions_officer'])
$$;
create function public.parent_guardian_valid(p_org uuid,p_link uuid)
returns boolean language sql stable security definer set search_path=pg_catalog,public as $$
 select exists(select 1 from public.guardian_links l join public.organization_memberships m on m.organization_id=l.organization_id and m.user_id=l.guardian_id join public.organizations o on o.id=l.organization_id
 where l.organization_id=p_org and l.id=p_link and l.status='verified' and l.authorized_until>=(now() at time zone o.timezone)::date and m.status='active' and m.role='guardian' and o.status='active')
$$;
create function public.parent_consent(p_org uuid,p_link uuid,p_topic text) returns boolean language sql stable security definer set search_path=pg_catalog,public as $$
 select coalesce((select granted from public.guardian_consents where organization_id=p_org and link_id=p_link and topic=p_topic order by id desc limit 1),false)
$$;
create function public.parent_staff_data() returns jsonb language plpgsql stable security definer set search_path=pg_catalog,public,auth as $$
declare org uuid:=public.current_organization_id();
begin
 if not coalesce(public.parent_staff(org),false) then raise exception 'ParentConnect staff role required' using errcode='42501'; end if;
 return jsonb_build_object(
 'students',coalesce((select jsonb_agg(jsonb_build_object('id',e.id,'name',a.applicant_name,'number',e.enrollment_number,'section_id',e.section_id) order by e.enrollment_number) from public.student_enrollments e join public.admission_applications a on a.organization_id=e.organization_id and a.id=e.application_id where e.organization_id=org),'[]'::jsonb),
 'guardians',coalesce((select jsonb_agg(jsonb_build_object('id',m.user_id,'name',coalesce(nullif(u.full_name,''),'Guardian '||left(m.user_id::text,8)))) from public.organization_memberships m left join public.user_profiles u on u.id=m.user_id where m.organization_id=org and m.role='guardian' and m.status='active'),'[]'::jsonb),
 'links',coalesce((select jsonb_agg(jsonb_build_object('id',l.id,'enrollment_id',l.enrollment_id,'guardian_id',l.guardian_id,'status',l.status,'authorized_until',l.authorized_until,'valid',public.parent_guardian_valid(org,l.id),'consent',public.parent_consent(org,l.id,'timetable')) order by l.created_at desc) from public.guardian_links l where l.organization_id=org),'[]'::jsonb),
 'sections',coalesce((select jsonb_agg(jsonb_build_object('id',id,'name',name) order by name) from public.sections where organization_id=org),'[]'::jsonb),
 'notices',coalesce((select jsonb_agg(jsonb_build_object('id',n.id,'section_id',n.section_id,'not_before',n.not_before,'created_at',n.created_at,'counts',(select coalesce(jsonb_object_agg(q.status,q.n),'{}'::jsonb) from (select d.status,count(*) n from public.parent_deliveries d where d.organization_id=org and d.notice_id=n.id group by d.status) q)) order by n.created_at desc) from public.parent_notices n where n.organization_id=org),'[]'::jsonb));
end $$;
create function public.parent_create_link(p_enrollment uuid,p_guardian uuid,p_until date,p_basis text) returns uuid language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare org uuid:=public.current_organization_id(); lid uuid;
begin
 if not coalesce(public.parent_staff(org),false) then raise exception 'Staff only' using errcode='42501'; end if;
 if p_until is null or p_until<=current_date or p_until>current_date+365 then raise exception 'Authorization must expire within one year'; end if;
 if not exists(select 1 from public.organization_memberships where organization_id=org and user_id=p_guardian and role='guardian' and status='active') then raise exception 'Guardian account unavailable'; end if;
 insert into public.guardian_links(organization_id,enrollment_id,guardian_id,authorized_until,verification_basis,created_by) values(org,p_enrollment,p_guardian,p_until,trim(p_basis),auth.uid()) returning id into lid;
 insert into public.audit_events(organization_id,actor_id,action,object_type,object_id,request_id) values(org,auth.uid(),'parent.link_created','guardian_link',lid,gen_random_uuid()::text);
 return lid;
end $$;
create function public.parent_verify_link(p_link uuid,p_verify boolean) returns void language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare org uuid:=public.current_organization_id(); l public.guardian_links%rowtype;
begin
 if org is null or not public.has_org_role(org,array['registrar','system_administrator']) then raise exception 'Registrar approval required' using errcode='42501'; end if;
 select * into l from public.guardian_links where organization_id=org and id=p_link for update;
 if not found then raise exception 'Link unavailable'; end if;
 if p_verify is null then raise exception 'Decision required'; end if;
 if p_verify and (l.status<>'pending' or l.created_by=auth.uid() or l.authorized_until<=current_date) then raise exception 'Independent verifier and unexpired pending link required'; end if;
 update public.guardian_links set status=case when p_verify then 'verified' else 'revoked' end,verified_by=auth.uid() where id=l.id;
 insert into public.audit_events(organization_id,actor_id,action,object_type,object_id,request_id) values(org,auth.uid(),case when p_verify then 'parent.link_verified' else 'parent.link_revoked' end,'guardian_link',l.id,gen_random_uuid()::text);
end $$;
create function public.parent_set_consent(p_link uuid,p_granted boolean) returns void language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare org uuid:=public.current_organization_id(); l public.guardian_links%rowtype;
begin
 if org is null or not public.has_org_role(org,array['guardian']) or p_granted is null then raise exception 'Guardian only' using errcode='42501'; end if;
 select * into l from public.guardian_links where organization_id=org and id=p_link and guardian_id=auth.uid() for update;
 if not found or (p_granted and not public.parent_guardian_valid(org,l.id)) then raise exception 'Link unavailable'; end if;
 insert into public.guardian_consents(organization_id,link_id,topic,granted,actor_id) values(org,l.id,'timetable',p_granted,auth.uid());
 insert into public.audit_events(organization_id,actor_id,action,object_type,object_id,after_json,request_id) values(org,auth.uid(),'parent.consent_changed','guardian_link',l.id,jsonb_build_object('granted',p_granted,'topic','timetable'),gen_random_uuid()::text);
end $$;
create function public.parent_preview(p_section uuid) returns jsonb language plpgsql stable security definer set search_path=pg_catalog,public as $$
declare org uuid:=public.current_organization_id(); result jsonb;
begin
 if not coalesce(public.parent_staff(org),false) then raise exception 'Staff only' using errcode='42501'; end if;
 if not exists(select 1 from public.sections where organization_id=org and id=p_section) then raise exception 'Section unavailable'; end if;
 with targets as(select e.id,l.id link_id,case when l.id is null then 'no_link' when not public.parent_guardian_valid(org,l.id) then 'unverified_or_expired' when not public.parent_consent(org,l.id,'timetable') then 'no_consent' else 'eligible' end reason from public.student_enrollments e left join public.guardian_links l on l.organization_id=e.organization_id and l.enrollment_id=e.id where e.organization_id=org and e.section_id=p_section)
 select jsonb_build_object('students',count(distinct id),'eligible',count(*) filter(where reason='eligible'),'no_consent',count(*) filter(where reason='no_consent'),'unverified_or_expired',count(*) filter(where reason='unverified_or_expired'),'no_link',count(*) filter(where reason='no_link')) into result from targets;
 return result;
end $$;
create function public.parent_next_window(p_now timestamptz,p_timezone text) returns timestamptz language sql stable set search_path=pg_catalog as $$
 select case when (p_now at time zone p_timezone)::time>=time '20:00' then (((p_now at time zone p_timezone)::date+1)+time '08:00') at time zone p_timezone when (p_now at time zone p_timezone)::time<time '08:00' then (((p_now at time zone p_timezone)::date)+time '08:00') at time zone p_timezone else p_now end
$$;
create function public.parent_queue(p_section uuid) returns uuid language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare org uuid:=public.current_organization_id(); nid uuid; preview jsonb; tz text;
begin
 if not coalesce(public.parent_staff(org),false) then raise exception 'Staff only' using errcode='42501'; end if;
 perform 1 from public.sections where organization_id=org and id=p_section for update;
 if exists(select 1 from public.parent_notices where organization_id=org and section_id=p_section and created_at>now()-interval '24 hours') then raise exception 'A timetable notice was already queued for this section in the last 24 hours'; end if;
 preview:=public.parent_preview(p_section);
 if (preview->>'eligible')::int=0 then raise exception 'No permitted guardian recipients'; end if;
 if (preview->>'eligible')::int>100 then raise exception 'Bulk approval not implemented; limit 100 recipients'; end if;
 select timezone into tz from public.organizations where id=org;
 insert into public.parent_notices(organization_id,section_id,topic,created_by,not_before) values(org,p_section,'timetable',auth.uid(),public.parent_next_window(now(),tz)) returning id into nid;
 insert into public.parent_deliveries(organization_id,notice_id,link_id,status)
 select org,nid,l.id,case when not public.parent_guardian_valid(org,l.id) then 'skipped_link' when not public.parent_consent(org,l.id,'timetable') then 'skipped_consent' else 'queued' end
 from public.guardian_links l join public.student_enrollments e on e.organization_id=l.organization_id and e.id=l.enrollment_id where l.organization_id=org and e.section_id=p_section;
 if (select count(*) from public.parent_deliveries where notice_id=nid and status='queued')>100 then raise exception 'Recipient limit exceeded'; end if;
 insert into public.audit_events(organization_id,actor_id,action,object_type,object_id,request_id) values(org,auth.uid(),'parent.notice_queued','parent_notice',nid,gen_random_uuid()::text);
 return nid;
end $$;
create function public.parent_process(p_notice uuid) returns jsonb language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare org uuid:=public.current_organization_id(); n public.parent_notices%rowtype; d record; l public.guardian_links%rowtype; next_status text; tz text; delivered int:=0; skipped int:=0;
begin
 if not coalesce(public.parent_staff(org),false) then raise exception 'Staff only' using errcode='42501'; end if;
 -- Serialize delivery limits across notices in the same organization.
 perform 1 from public.organizations where id=org for update;
 select * into n from public.parent_notices where organization_id=org and id=p_notice for update;
 if not found then raise exception 'Notice unavailable'; end if;
 select timezone into tz from public.organizations where id=org;
 if now()<n.not_before or public.parent_next_window(now(),tz)>now() then return jsonb_build_object('deferred',true,'not_before',greatest(n.not_before,public.parent_next_window(now(),tz))); end if;
 for d in select * from public.parent_deliveries where organization_id=org and notice_id=n.id and status='queued' order by id for update loop
 select * into l from public.guardian_links where organization_id=org and id=d.link_id for update;
 if not public.parent_guardian_valid(org,l.id) then next_status:='skipped_link';
 elsif not public.parent_consent(org,l.id,n.topic) then next_status:='skipped_consent';
 elsif (select count(*) from public.parent_deliveries x join public.guardian_links y on y.organization_id=x.organization_id and y.id=x.link_id where x.organization_id=org and y.guardian_id=l.guardian_id and x.status='delivered' and x.processed_at>=now()-interval '7 days')>=3 then next_status:='skipped_limit';
 else next_status:='delivered'; end if;
 update public.parent_deliveries set status=next_status,processed_at=now() where id=d.id;
 if next_status='delivered' then delivered:=delivered+1; else skipped:=skipped+1; end if;
 end loop;
 return jsonb_build_object('delivered',delivered,'skipped',skipped,'deferred',false);
end $$;
create function public.parent_inbox() returns jsonb language plpgsql stable security definer set search_path=pg_catalog,public,auth as $$
declare org uuid:=public.current_organization_id();
begin
 if org is null or not public.has_org_role(org,array['guardian']) then raise exception 'Guardian only' using errcode='42501'; end if;
 return jsonb_build_object(
 'links',coalesce((select jsonb_agg(jsonb_build_object('id',l.id,'name',case when public.parent_guardian_valid(org,l.id) then a.applicant_name else 'Unverified or expired link' end,'valid',public.parent_guardian_valid(org,l.id),'consent',public.parent_consent(org,l.id,'timetable'))) from public.guardian_links l join public.student_enrollments e on e.organization_id=l.organization_id and e.id=l.enrollment_id join public.admission_applications a on a.organization_id=e.organization_id and a.id=e.application_id where l.organization_id=org and l.guardian_id=auth.uid()),'[]'::jsonb),
 'notices',coalesce((select jsonb_agg(jsonb_build_object('id',d.id,'delivered_at',d.processed_at,'message','A timetable update is available. Please contact the academic office for details.') order by d.processed_at desc) from public.parent_deliveries d join public.guardian_links l on l.organization_id=d.organization_id and l.id=d.link_id where d.organization_id=org and l.guardian_id=auth.uid() and d.status='delivered' and public.parent_guardian_valid(org,l.id) and public.parent_consent(org,l.id,'timetable')),'[]'::jsonb));
end $$;
revoke all on function public.parent_staff(uuid),public.parent_guardian_valid(uuid,uuid),public.parent_consent(uuid,uuid,text),public.parent_next_window(timestamptz,text) from public,anon,authenticated,service_role;
revoke all on function public.parent_staff_data(),public.parent_create_link(uuid,uuid,date,text),public.parent_verify_link(uuid,boolean),public.parent_set_consent(uuid,boolean),public.parent_preview(uuid),public.parent_queue(uuid),public.parent_process(uuid),public.parent_inbox() from public,anon,service_role;
grant execute on function public.parent_staff_data(),public.parent_create_link(uuid,uuid,date,text),public.parent_verify_link(uuid,boolean),public.parent_set_consent(uuid,boolean),public.parent_preview(uuid),public.parent_queue(uuid),public.parent_process(uuid),public.parent_inbox() to authenticated;
