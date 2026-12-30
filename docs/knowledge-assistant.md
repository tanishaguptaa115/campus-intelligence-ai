# Campus Knowledge — retrieval preview

The CI-M6 P1 retrieval foundation uses Postgres full-text search, not generative AI. A security-definer RPC resolves the active membership and materializes the authorized, currently valid published policy set before ranking exact source excerpts. It returns at most five passages with title, version, section, effective date and contact office. Queries without a full-text match abstain. Tables have RLS enabled with no direct authenticated access.

After applying the migration, optionally run `supabase/seed/demo_knowledge.sql` against the fictional Aster Demo University catalog. The three policies are synthetic, not real institutional rules. Try tuition refund with a student, staff workload with a registrar, then the same staff search with a student; helicopter parking should return no result.

Not implemented: editor file upload and extraction, semantic embeddings, LLM generation, source file links, emergency contact rules, feedback and reporting. Do not use actual policies until these are addressed and approved by the institution.

Admissions staff may explicitly release overdue unaccepted offers using the application queue action. The RPC locks applications, releases holds, increments application versions and records audit events. It is idempotent. Accepted holds are not modified; payment deadline handling and automatic scheduling are separate tasks.

## Governed version register
Campus administrators and registrars submit structured synthetic policy excerpts. A different registrar approves or rejects the draft; the server enforces separation of duties, one pending draft per policy key, strictly increasing effective dates for approved versions, and an exclusive end date on the preceding version. Future policies remain unsearchable until their effective date. Rejected versions remain in the review register; all review operations are audited. The register is paginated, scoped to the active organization, and inaccessible to students and guardians. No public direct table grants were added.

This is manual text entry with source-document labels, not PDF/Word ingestion or source-file storage. The demo UI submits synthetic policies only. The semantic/LLM layer, source links, feedback, conflict reporting, and emergency-contact workflow remain pending.
