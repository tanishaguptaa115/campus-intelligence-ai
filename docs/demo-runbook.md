# Five-role demonstration runbook

## Prerequisites
Use the configured **Aster Demo University** tenant only, not a real university. Open the repository in VS Code, install frontend packages, fill frontend/.env.local with the project URL and public key, then run `npm run dev`. No service-role or secret key belongs in any VITE_ variable.

The synthetic catalog has a 30-seat laboratory, 40-seat lecture room, and demo database/Python courses. Faculty, student applications and guardian links are intentionally not pre-created. Do not import real student files or bank records.

## Provision private demo accounts
Use Supabase Auth and tenant memberships or run `frontend/scripts/provision-demo.mjs` locally in a private terminal with a service-role key. The script requires:
- SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY (private; never share in chat or commit)
- DEMO_CONFIRM=ASTER_SYNTHETIC_ONLY
- DEMO_EMAIL (synthetic @example.invalid), DEMO_PASSWORD (unique password, 14+ characters)
- DEMO_ROLE: applicant, admissions_officer, registrar, accounts_officer, finance_head, timetable_coordinator, teacher, guardian, or other explicitly supported roles.

Run `node scripts/provision-demo.mjs` from frontend. Set a unique email and password for each role; passwords are not printed. Do not paste credentials into a public terminal recording. The script uses the Auth admin API to create confirmed demo accounts, without sending email. It verifies the intended synthetic tenant before creation. It is not an end-user signup flow; if a partial provisioning error occurs, inspect the account in your dashboard before retrying.

For a full multi-module demonstration use distinct admissions officer, registrar, accounts officer, timetable coordinator, teacher and guardian/applicant accounts; a single role cannot perform every step. Do not reuse a registrar's credentials for other users.

## Demo sequence
1. Applicant: choose DCA January 2027, submit a fictional name/date/score and four **invented** PDF or image files marked SYNTHETIC. Verify an applicant cannot access another user's records.
2. Admissions officer: return one checklist document, then let the applicant replace it. Verify all documents and run the eligibility rule.
3. Registrar: issue offer into Section B, review generated fee plan. Applicant accepts before deadline.
4. Accounts officer: import the synthetic bank statement (adapt a fictional row to your application/instalment reference), inspect score explanations, and allocate verified funds. A receipt and enrollment are tied to the accepted offer and first instalment. No real transfer occurs.
5. Registrar/head: create a faculty profile linked to a teacher account, configure course assignments and availability; ensure weekly load remains within the maximum.
6. Coordinator: initialize standard slots, use planned or enrolled capacity, generate, save and submit. Separately sign in as registrar to publish. Synthetic preview offers the 34-in-30 lab example without altering live versions.
7. Admissions staff: create a guardian relationship for the enrolled demo student, independent registrar verifies it, guardian enables timetable consent. Staff preview and queue the notice and manually process it during campus permitted hours. Guardian opens the portal. No external email is sent.

## Verification limits
The SQL fixture tests use rolled-back synthetic identities and metadata, not actual uploaded bytes. The Auth provisioning helper has not been executed against the hosted project. A human must create private demonstration credentials, then perform browser sign-in, actual file upload, signed URL and cross-role tests. No student payments, guardian email, external messages or real records were created during automated checks.
