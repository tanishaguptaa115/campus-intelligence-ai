# Campus Knowledge — retrieval preview

The CI-M6 P1 retrieval foundation uses Postgres full-text search, not generative AI. A security-definer RPC resolves the active membership and materializes the authorized, currently valid published policy set before ranking exact source excerpts. It returns at most five passages with title, version, section, effective date and contact office. Unknown or weak keyword matches abstain. Tables have RLS enabled with no direct authenticated access.

After applying the migration, optionally run `supabase/seed/demo_knowledge.sql` against the fictional Aster Demo University catalog. The three policies are synthetic, not real institutional rules. Try tuition refund with a student, staff workload with a registrar, then the same staff search with a student; helicopter parking should return no result.

Not implemented: editor upload and extraction, governed publication workflow, version overlap enforcement, semantic embeddings, LLM generation, source file links, emergency contact rules, feedback and reporting. Do not use actual policies until these are addressed and approved by the institution.

Admissions staff may explicitly release overdue unaccepted offers using the application queue action. The RPC locks applications, releases holds, increments application versions and records audit events. It is idempotent. Accepted holds are not modified; payment deadline handling and automatic scheduling are separate tasks.
