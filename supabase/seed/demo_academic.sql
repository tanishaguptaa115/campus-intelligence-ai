-- Synthetic reference data for a dedicated demonstration project only.
-- No real students, login identities or payment records.
insert into public.organizations(id,name,timezone,status) values
('11111111-1111-4111-8111-111111111111','Aster Demo University','Asia/Kolkata','active')
on conflict(id) do nothing;
insert into public.departments(id,organization_id,code,name,status) values
('22222222-2222-4222-8222-222222222222','11111111-1111-4111-8111-111111111111','CSE','Computer Science','active') on conflict(id) do nothing;
insert into public.programmes(id,organization_id,department_id,code,name,qualification_level,duration_semesters,minimum_eligibility_percent,status) values
('33333333-3333-4333-8333-333333333333','11111111-1111-4111-8111-111111111111','22222222-2222-4222-8222-222222222222','DCA','Diploma in Computer Applications','diploma',2,50,'active') on conflict(id) do nothing;
insert into public.academic_terms(id,organization_id,code,name,starts_on,ends_on,status) values
('44444444-4444-4444-8444-444444444444','11111111-1111-4111-8111-111111111111','JAN2027','January 2027','2027-01-01','2027-06-30','active') on conflict(id) do nothing;
insert into public.sections(id,organization_id,programme_id,academic_term_id,code,name,capacity,status) values
('55555555-5555-4555-8555-555555555555','11111111-1111-4111-8111-111111111111','33333333-3333-4333-8333-333333333333','44444444-4444-4444-8444-444444444444','A','Section A',40,'planned'),
('66666666-6666-4666-8666-666666666666','11111111-1111-4111-8111-111111111111','33333333-3333-4333-8333-333333333333','44444444-4444-4444-8444-444444444444','B','Section B',40,'planned') on conflict(id) do nothing;
insert into public.programme_document_requirements(organization_id,programme_id,document_type,label) values
('11111111-1111-4111-8111-111111111111','33333333-3333-4333-8333-333333333333','mark_sheet','Qualifying mark sheet'),
('11111111-1111-4111-8111-111111111111','33333333-3333-4333-8333-333333333333','photo','Passport-size photograph'),
('11111111-1111-4111-8111-111111111111','33333333-3333-4333-8333-333333333333','identity','Identity evidence (redact full number)'),
('11111111-1111-4111-8111-111111111111','33333333-3333-4333-8333-333333333333','transfer_certificate','Transfer certificate') on conflict do nothing;
insert into public.programme_fee_templates(organization_id,programme_id,academic_term_id,total_paise,installment_1_paise,installment_2_paise,installment_3_paise,installment_2_day_offset,installment_3_day_offset,source,approved_on) values
('11111111-1111-4111-8111-111111111111','33333333-3333-4333-8333-333333333333','44444444-4444-4444-8444-444444444444',5720000,2860000,1430000,1430000,30,60,'Synthetic demo configuration based on PRD example; offsets are illustrative','2026-12-29') on conflict do nothing;