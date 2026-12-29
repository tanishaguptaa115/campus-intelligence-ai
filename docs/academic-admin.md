# Academic setup
Role-aware, organization-scoped master data: departments, programmes, terms, sections, courses, rooms, faculty and course assignments. Existing PostgreSQL RLS controls are authoritative. The UI uses optimistic version matching on edits; changes append an audit event with record identity, version and status. Head-of-department permissions retain the existing organization-wide scope, not department-level scope.

Faculty profiles require an existing active teacher or head-of-department membership; no accounts are provisioned in the frontend. Administrators provision authentication and memberships separately. Additional scheduling qualifications and unavailable slots are guarded RPCs; assigned courses are automatically qualifying. Changing source inputs makes old timetable drafts stale. Standard slots are initialized from Timetable studio.

Use Academic setup in the staff sidebar. Add departments/programmes/terms/sections first, then rooms/courses, faculty profiles and course assignments. Updates are supported; no destructive delete button is exposed. The current browser list is capped at 1,000 per table. Use the status field to deactivate supported records. Course assignments can be edited, but removing an assignment still requires a separate controlled operation.

Smoke test: supabase/tests/academic_admin_smoke.sql uses temporary identities and rolls back all writes. The frontend requires the Supabase URL and public anon key, a real staff account, campus membership, and active organization selection. Do not use service-role credentials in the frontend.
