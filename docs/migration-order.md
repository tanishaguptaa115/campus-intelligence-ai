# Migration ordering and hosted history

Repository SQL filenames have been normalized to unique, dependency-ordered versions. This is a source-file rename only for the four already-applied modules; their contents are unchanged. The live Supabase migration history uses API-generated version values. Do not run `supabase db push`, repair history, or reset against the configured live project based on local filenames.

For an entirely new empty Supabase database, apply the files in lexical order:
1. 20261229161000_p0_identity_tenant_audit.sql
2. 20261229162000_fix_audit_action_constraint.sql
3. 20261229170000_p0_academic_master_data.sql
4. 20261229180000_p0_admissions.sql
5. 20261229190000_p0_campus_access_and_offers.sql
6. 20261229200000_p0_finance.sql
7. 20261229210000_p0_finance_adjustments.sql
8. 20261229211000_live_timetable.sql
9. 20261229212000_academic_admin.sql
10. 20261229213000_parentconnect.sql
11. 20261229214000_applicant_portal.sql
12. 20261229215000_faculty_load_guard.sql
13. 20261229220000_seat_expiry_and_knowledge.sql
14. 20261230090000_knowledge_governance.sql
15. 20261230100000_knowledge_retrieval.sql
16. 20261230110000_parent_email_outbox.sql
17. 20261230120000_parent_email_dispatch.sql
18. 20261230130000_demo_preflight.sql
19. 20261230140000_self_service_portals.sql
20. 20261230150000_document_link_audit.sql
21. 20261230160000_expiry_worker_and_audit_feed.sql
22. 20261230161000_schedule_admission_expiry.sql
23. 20261230162000_parent_portal_worker.sql

After the full schema, apply `supabase/seed/demo_academic.sql`, `supabase/seed/demo_finance.sql`, and optionally `supabase/seed/demo_catalog.sql` and `supabase/seed/demo_knowledge.sql`. Full clean-project replay has not been performed in this environment: fresh setup instructions are an ordered plan, not proof of a clean-room installation.

Hosted database: the self-service portal migration has been applied and both new read RPCs verified; repository filenames are dependency-ordered labels, not hosted migration IDs.

Document link audit migration was applied and rollback smoke assertions passed on the hosted synthetic demo. The frontend requires this migration before updated admissions/applicant document links can be opened.

The final two scheduler migrations require Supabase PostgreSQL pg_cron support; both jobs are registered on the hosted project. Fresh replay remains unverified.
