-- Audit link requests, not actual downloads. Storage RLS remains authoritative.
create function public.request_admission_document_link(p_path text)
returns boolean language plpgsql security definer
set search_path=pg_catalog,public,auth as $$
declare org uuid:=public.current_organization_id(); actor uuid:=auth.uid(); doc uuid; allowed boolean:=false;
begin
 if actor is null or not exists(select 1 from public.organization_memberships m
   join public.organizations o on o.id=m.organization_id
   where m.organization_id=org and m.user_id=actor and m.status='active' and o.status='active') then
   raise insufficient_privilege;
 end if;
 if p_path is not null and length(p_path)<=200 then
   select d.id into doc from public.admission_documents d
    where d.organization_id=org and d.object_path=p_path
      and (public.has_org_role(org,array['registrar','admissions_officer'])
       or public.applicant_object_access(p_path,false)) limit 1;
   allowed:=doc is not null;
 end if;
 insert into public.audit_events(organization_id,actor_id,action,object_type,object_id,after_json,request_id)
 values(org,actor,case when allowed then 'admission.document_link_requested' else 'admission.document_link_denied' end,
 'admission_document',doc,jsonb_build_object('authorized',allowed),gen_random_uuid()::text);
 return allowed;
end $$;
revoke all on function public.request_admission_document_link(text) from public,anon,authenticated,service_role;
grant execute on function public.request_admission_document_link(text) to authenticated;
