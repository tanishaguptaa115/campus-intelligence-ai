-- Synthetic sample policies, not Bennett University rules.
insert into public.knowledge_policies(id,organization_id,policy_key,title,version_no,valid_from,audience,owner_office,state,approved_at,is_demo) values
 ('e0000001-0000-4000-8000-000000000001','11111111-1111-4111-8111-111111111111','demo-fees','Demo fee policy',1,'2026-01-01',array['student','guardian','staff','applicant'],'Accounts office','published',now(),true),
 ('e0000001-0000-4000-8000-000000000002','11111111-1111-4111-8111-111111111111','demo-library','Demo library policy',1,'2026-01-01',array['student','guardian','staff'],'Library office','published',now(),true),
 ('e0000001-0000-4000-8000-000000000003','11111111-1111-4111-8111-111111111111','demo-staff','Demo staff workload policy',1,'2026-01-01',array['staff'],'Academic office','published',now(),true);
insert into public.knowledge_passages(policy_id,section_label,body) values
 ('e0000001-0000-4000-8000-000000000001','4.2 Tuition refund','Tuition refund requests must be submitted in writing to the Accounts office. Eligibility depends on the date of the request and the applicable fee schedule. No amount is guaranteed before review.'),
 ('e0000001-0000-4000-8000-000000000002','3.1 Library deposit','Library deposit refund requests can be reviewed after all borrowed items are returned and outstanding library dues are cleared. Contact the Library office for review.'),
 ('e0000001-0000-4000-8000-000000000003','2.1 Staff workload','Faculty workload allocation is reviewed by the Academic office. Staff workload exceptions require documented approval from the registrar.');
