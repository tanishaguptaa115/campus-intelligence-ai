-- Policy publishing: only approved versions enter retrieval.
alter table public.knowledge_policies add column source_label text check(length(trim(source_label)) between 1 and 200),
 add column rejection_reason text check(length(trim(rejection_reason)) between 3 and 500),
 add column reviewed_by uuid, add column reviewed_at timestamptz;
alter table public.knowledge_policies drop constraint knowledge_policies_state_check;
alter table public.knowledge_policies drop constraint knowledge_policies_check1;
alter table public.knowledge_policies add constraint knowledge_policy_state check(state in ('draft','published','rejected')),
 add constraint knowledge_policy_review check(state<>'published' or approved_at is not null);
create unique index knowledge_single_draft on public.knowledge_policies(organization_id,policy_key) where state='draft';

create function public.knowledge_submit(p_key text,p_title text,p_source text,p_office text,p_valid_from date,p_audience text[],p_sections jsonb,p_demo boolean)
returns uuid language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare org uuid:=public.current_organization_id(); k text:=lower(trim(p_key)); pid uuid; v int; s jsonb;
begin
 if not public.has_org_role(org,array['campus_administrator','registrar']) then raise insufficient_privilege; end if;
 if k is null or k !~ '^[a-z0-9][a-z0-9-]{0,99}$' or p_source is null or length(trim(p_source)) not between 1 and 200 or p_valid_from is null or p_valid_from<current_date or p_demo is null
 or jsonb_typeof(p_sections) is distinct from 'array' then raise invalid_parameter_value; end if;
 if jsonb_array_length(p_sections) not between 1 and 30 then raise invalid_parameter_value; end if;
 perform pg_advisory_xact_lock(hashtextextended(org::text||':'||k,0));
 if exists(select 1 from public.knowledge_policies where organization_id=org and policy_key=k and state='draft') then raise exception 'A draft already awaits review' using errcode='22023'; end if;
 select coalesce(max(version_no),0)+1 into v from public.knowledge_policies where organization_id=org and policy_key=k;
 insert into public.knowledge_policies(organization_id,policy_key,title,version_no,valid_from,audience,owner_office,created_by,is_demo,source_label)
 values(org,k,trim(p_title),v,p_valid_from,p_audience,trim(p_office),auth.uid(),p_demo,trim(p_source)) returning id into pid;
 for s in select value from jsonb_array_elements(p_sections) loop
  if jsonb_typeof(s->'section') is distinct from 'string' or jsonb_typeof(s->'body') is distinct from 'string' then raise invalid_parameter_value; end if;
  insert into public.knowledge_passages(policy_id,section_label,body) values(pid,trim(s->>'section'),trim(s->>'body'));
 end loop;
 insert into public.audit_events(organization_id,actor_id,action,object_type,object_id,after_json,request_id)
 values(org,auth.uid(),'knowledge.draft_submitted','knowledge_policy',pid,jsonb_build_object('version',v,'state','draft'),gen_random_uuid()::text);
 return pid;
end $$;

create function public.knowledge_review(p_policy uuid,p_approve boolean,p_reason text default null)
returns void language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare org uuid:=public.current_organization_id(); draft public.knowledge_policies%rowtype; prev public.knowledge_policies%rowtype;
begin
 if not public.has_org_role(org,array['registrar']) then raise insufficient_privilege; end if;
 select * into draft from public.knowledge_policies where organization_id=org and id=p_policy;
 if not found then raise insufficient_privilege; end if;
 perform pg_advisory_xact_lock(hashtextextended(org::text||':'||draft.policy_key,0));
 select * into draft from public.knowledge_policies where organization_id=org and id=p_policy for update;
 if draft.state<>'draft' or draft.created_by is null or draft.created_by=auth.uid() or p_approve is null then raise exception 'Independent review of a pending draft is required' using errcode='22023'; end if;
 if p_approve then
  if draft.valid_from<current_date then raise exception 'Start date is past; reject and resubmit' using errcode='22023'; end if;
  select * into prev from public.knowledge_policies where organization_id=org and policy_key=draft.policy_key and state='published' order by valid_from desc limit 1 for update;
  if found then
   if draft.valid_from<=prev.valid_from then raise exception 'New version must start after the latest published version' using errcode='22023'; end if;
   if prev.valid_to is null or prev.valid_to>draft.valid_from then
    update public.knowledge_policies set valid_to=draft.valid_from where id=prev.id;
   end if;
  end if;
  update public.knowledge_policies set state='published',approved_at=now(),approved_by=auth.uid(),reviewed_at=now(),reviewed_by=auth.uid() where id=draft.id;
 else
  if p_reason is null or length(trim(p_reason)) not between 3 and 500 then raise invalid_parameter_value; end if;
  update public.knowledge_policies set state='rejected',rejection_reason=trim(p_reason),reviewed_at=now(),reviewed_by=auth.uid() where id=draft.id;
 end if;
 insert into public.audit_events(organization_id,actor_id,action,object_type,object_id,after_json,request_id)
 values(org,auth.uid(),case when p_approve then 'knowledge.published' else 'knowledge.rejected' end,'knowledge_policy',draft.id,jsonb_build_object('version',draft.version_no,'state',case when p_approve then 'published' else 'rejected' end),gen_random_uuid()::text);
end $$;

create function public.knowledge_admin_list(p_offset integer default 0)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog,public,auth as $$
declare org uuid:=public.current_organization_id();
begin
 if not public.has_org_role(org,array['campus_administrator','registrar']) then raise insufficient_privilege; end if;
 if p_offset is null or p_offset<0 or p_offset>100000 then raise invalid_parameter_value; end if;
 return coalesce((select jsonb_agg(to_jsonb(p)||jsonb_build_object('can_review',p.state='draft' and p.created_by<>auth.uid() and public.has_org_role(org,array['registrar']),'sections',(select jsonb_agg(jsonb_build_object('section',s.section_label,'body',s.body) order by s.section_label) from public.knowledge_passages s where s.policy_id=p.id))) from (select id,policy_key,title,version_no,state,valid_from,valid_to,audience,owner_office,source_label,is_demo,rejection_reason,created_by from public.knowledge_policies where organization_id=org order by (state='draft') desc,policy_key,version_no desc limit 25 offset p_offset) p),'[]'::jsonb);
end $$;
revoke all on function public.knowledge_submit(text,text,text,text,date,text[],jsonb,boolean), public.knowledge_review(uuid,boolean,text),public.knowledge_admin_list(integer) from public,anon;
grant execute on function public.knowledge_submit(text,text,text,text,date,text[],jsonb,boolean),public.knowledge_review(uuid,boolean,text),public.knowledge_admin_list(integer) to authenticated;
