-- Broader lexical retrieval with explicit term coverage; never ranks unauthorized passages.
create function public.knowledge_retrieve(p_question text)
returns table(policy_title text,version_no integer,section_label text,valid_from date,owner_office text,excerpt text,is_demo boolean,source_label text,coverage numeric)
language plpgsql stable security definer set search_path=pg_catalog,public,auth as $$
declare org uuid:=public.current_organization_id(); r text; audience_key text; question text; terms text[];
begin
 select m.role into r from public.organization_memberships m where m.organization_id=org and m.user_id=auth.uid() and m.status='active';
 if r is null or not public.has_org_role(org,array[r]) then raise insufficient_privilege;end if;
 if p_question is null or length(trim(p_question)) not between 3 and 500 then raise invalid_parameter_value;end if;
 audience_key:=case when r in ('student','guardian','applicant') then r else 'staff' end;
 question:=lower(p_question);
 question:=regexp_replace(question,'\m(reimbursements?|reimburse[ds]?|repayments?|money back)\M','refund','g');
 question:=regexp_replace(question,'\mtuition back\M','tuition refund','g');
 question:=regexp_replace(question,'\m(lecturers?|professors?|instructors?)\M','faculty','g');
 select array_agg(t) into terms from unnest(tsvector_to_array(to_tsvector('english',question))) t
 where t<>all(array['get','know','want','need','tell','would','could','pleas','help','find','ask','explain','campus','univers','polici','rule','detail','inform','happen']);
 if coalesce(cardinality(terms),0)=0 then return;end if;
 return query with allowed as materialized (
 select p.id,p.title,p.version_no,p.valid_from,p.owner_office,p.is_demo,p.source_label
 from public.knowledge_policies p where p.organization_id=org and p.state='published' and p.valid_from<=current_date
 and (p.valid_to is null or p.valid_to>current_date) and audience_key=any(p.audience)
 ), ranked as (
 select a.*,x.section_label,x.body,x.id as passage_id,(select count(*) from unnest(terms) t where t=any(tsvector_to_array(x.search_vector||to_tsvector('english',a.title)))) as hits
 from allowed a join public.knowledge_passages x on x.policy_id=a.id
 )
 select a.title,a.version_no,a.section_label,a.valid_from,a.owner_office,a.body,a.is_demo,a.source_label,
 round(a.hits::numeric/cardinality(terms),2)
 from ranked a where a.hits>=case when cardinality(terms)=1 then 1 else greatest(2,ceil(cardinality(terms)*2.0/3)::int) end
 order by a.hits desc,a.passage_id limit 5;
end $$;
revoke all on function public.knowledge_retrieve(text) from public,anon;
grant execute on function public.knowledge_retrieve(text) to authenticated;

-- Optional external model quota. No questions or policy content are logged.
create table public.knowledge_model_quota(
 organization_id uuid not null references public.organizations(id),user_id uuid not null,
 usage_day date not null,requests integer not null check(requests between 1 and 5),
 primary key(organization_id,user_id,usage_day)
);
alter table public.knowledge_model_quota enable row level security;
revoke all on public.knowledge_model_quota from anon,authenticated;
create function public.knowledge_reserve_model_call() returns boolean
language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare org uuid:=public.current_organization_id(); uid uuid:=auth.uid(); r text; n int;
begin
 select m.role into r from public.organization_memberships m where m.organization_id=org and m.user_id=uid and m.status='active';
 if r is null or not public.has_org_role(org,array[r]) then raise insufficient_privilege;end if;
 perform pg_advisory_xact_lock(hashtextextended('knowledge-model:'||org::text,0));
 if (select coalesce(sum(requests),0) from public.knowledge_model_quota where organization_id=org and usage_day=current_date)>=40 then return false;end if;
 insert into public.knowledge_model_quota(organization_id,user_id,usage_day,requests) values(org,uid,current_date,1)
 on conflict(organization_id,user_id,usage_day) do update set requests=public.knowledge_model_quota.requests+1 where public.knowledge_model_quota.requests<5 returning requests into n;
 return n is not null;
end $$;
revoke all on function public.knowledge_reserve_model_call() from public,anon;
grant execute on function public.knowledge_reserve_model_call() to authenticated;
