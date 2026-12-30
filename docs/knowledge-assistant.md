# Campus Knowledge — retrieval preview

The CI-M6 P1 retrieval foundation uses Postgres full-text search, not generative AI. A security-definer RPC resolves the active membership and materializes the authorized, currently valid published policy set before ranking exact source excerpts. It returns at most five passages with title, version, section, effective date and contact office. Queries without a full-text match abstain. Tables have RLS enabled with no direct authenticated access.

After applying the migration, optionally run `supabase/seed/demo_knowledge.sql` against the fictional Aster Demo University catalog. The three policies are synthetic, not real institutional rules. Try tuition refund with a student, staff workload with a registrar, then the same staff search with a student; helicopter parking should return no result.

Not implemented: editor file upload and extraction, semantic embeddings, LLM generation, source file links, emergency contact rules, feedback and reporting. Do not use actual policies until these are addressed and approved by the institution.

Admissions staff may explicitly release overdue unaccepted offers using the application queue action. The RPC locks applications, releases holds, increments application versions and records audit events. It is idempotent. Accepted holds are not modified; payment deadline handling and automatic scheduling are separate tasks.

## Governed version register
Campus administrators and registrars submit structured synthetic policy excerpts. A different registrar approves or rejects the draft; the server enforces separation of duties, one pending draft per policy key, strictly increasing effective dates for approved versions, and an exclusive end date on the preceding version. Future policies remain unsearchable until their effective date. Rejected versions remain in the review register; all review operations are audited. The register is paginated, scoped to the active organization, and inaccessible to students and guardians. No public direct table grants were added.

This is manual text entry with source-document labels, not PDF/Word ingestion or source-file storage. The demo UI submits synthetic policies only. The semantic/LLM layer, source links, feedback, conflict reporting, and emergency-contact workflow remain pending.

## Natural-language source answers and optional model
The new `knowledge_retrieve` RPC filters permitted current versions before scoring stemmed term coverage and a small controlled synonym vocabulary. Up to five matched passages carry policy/version/section/effective date/source label. Coverage is lexical evidence, not probability or a semantic embedding score.

The optional Supabase Edge Function `knowledge-answer` uses the caller JWT for retrieval and quota. With explicit user opt-in, synthetic passages only, and server configuration, the OpenAI Responses API selects at most three numbered citations using structured output. The server validates all IDs, renders only unchanged excerpts, and falls back to local retrieval on refusal, malformed output, missing configuration, quota exhaustion, or provider errors. No free-text policy claim is generated. The application does not store questions or send access tokens to the provider. The simple personal-information heuristic is not comprehensive; do not enter private information. A quota of five requests per user and forty per campus per day limits calls; it does not guarantee a monetary limit.

Configuration (server-side Supabase Edge Function secrets only): `OPENAI_API_KEY`, `CAMPUS_OPENAI_MODEL` (a supported structured-output model), and `CAMPUS_ENABLE_EXTERNAL_AI=true`. Leave disabled unless explicitly approved. Never put the key in Vite environment files or GitHub. No model API call is required for the local retrieval workflow. Model tests use mocked responses; live model inference requires separately configured credentials and an authorized test account. Automatic PDF ingestion, vector embeddings and open-ended text generation are still pending.
