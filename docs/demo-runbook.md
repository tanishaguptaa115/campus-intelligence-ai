# Multi-role demonstration runbook

## Prerequisites
Use the configured **Aster Demo University** tenant only, not a real university. Open the repository in VS Code, install frontend packages, fill frontend/.env.local with the project URL and public key, then run `npm run dev`. No service-role or secret key belongs in any VITE_ variable.

The synthetic catalog has a 30-seat laboratory, 40-seat lecture room, and demo database/Python courses. Faculty, student applications and guardian links are intentionally not pre-created. Do not import real student files or bank records.

## One-command persistent synthetic demo (new)
The new runner provisions **seven** distinct demo roles, signs in through the actual Auth API, uploads four real generated synthetic PDFs through Storage, checks downloaded bytes and Accounts-role denial, reviews and accepts an offer, imports an invented credit, creates a receipt/enrollment, publishes a timetable, and queues a guardian notice. It **persists** a single synthetic demo in the dedicated empty Aster tenant. Do not run it on a real campus or after creating accounts manually; it refuses an occupied tenant and stops on the first error rather than automatically retrying.

Use Node.js 22+ in VS Code. From the frontend directory, create a private file named `.env.demo.local` (already ignored by Git):
```dotenv
SUPABASE_URL=
SUPABASE_ANON_KEY=
SUPABASE_SERVICE_ROLE_KEY=
DEMO_CONFIRM=RUN_PERSISTENT_SYNTHETIC_DEMO
```
Fill the URL, public anon/publishable key and the private service-role key from your own Supabase project dashboard. Never put the privileged key in a VITE_ variable, a public repository, a screenshot, or a chat. Then run:

```bash
node --env-file=.env.demo.local scripts/demo-e2e.mjs
```

The script writes generated demo account credentials to a unique local `.env.demo-accounts-*.json` file (Git-ignored, owner-only permissions where supported). Use these credentials privately when opening each role in the frontend. Do not share the file. If an error stops the script, inspect the partially provisioned synthetic data; do not rerun automatically. The runner honours campus quiet hours, so guardian delivery may be deferred rather than delivered. No external messages or real payments are sent.

**Verification:** runner syntax and its PDF/key-validation unit tests pass. The full real-network runner was executed by the owner on 30 December against the persistent synthetic demo; the connected management service does not expose private user login/provisioning. The separate `supabase/tests/vertical_slice_smoke.sql` completed against the actual hosted database using synthetic metadata and rolled back every record. Browser UI interaction remains a separate test.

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

### Optional concurrent last-seat test
Set `DEMO_RACE_CONFIRM=RUN_SYNTHETIC_LAST_SEAT_RACE` in the private demo environment file before the first run. After the vertical slice, the runner creates a separately labeled synthetic one-seat section and two eligible applications using the normal staff workflow and real synthetic PDFs and launches both real authenticated offer RPCs concurrently. It asserts exactly one success, a capacity-specific rejection, one hold, and one fee plan. These intentional synthetic fixtures persist in the demo tenant; do not use on a real campus. The actual primary workflow still uploads real synthetic PDFs. This optional race passed against the live API in the owner-run persistent demo on 30 December; the validator is also unit-tested.

The runner uses a service-only `demo_preflight()` RPC to read counts from the fixed fictional Aster campus. It never needs direct service-role access to protected timetable/finance/guardian tables. If the older runner stops with `Preflight timetable_versions:`, replace only `frontend/scripts/demo-e2e.mjs` with the latest committed version and retry after confirming no accounts were created.


## Follow-up security verification on the existing demo (do not rerun provisioning)
Update the source from GitHub without replacing private local environment/account files. From frontend, run in PowerShell:

    $env:DEMO_VERIFY_CONFIRM="VERIFY_EXISTING_ASTER_DEMO"
    node --env-file=.env.demo.local scripts/verify-existing-demo.mjs

If more than one .env.demo-accounts-*.json file exists, set DEMO_ACCOUNTS_FILE to the exact basename of the original synthetic account file. The script never prints credentials. It signs in to existing roles, checks the enrolled applicant receipt and teacher schedule, and creates one labelled second synthetic applicant with an invisible-instruction PDF. It confirms actual cross-applicant signed URL denial, denial audit, and that the upload does not make the application eligible. The synthetic fixture persists; run once, do not reset or rerun automatic provisioning. If it stops partway, inspect synthetic records and do not repeat blindly. No real email or payment is sent. The in-app queue is now checked by a five-minute database job during permitted hours; actual delivery at 08:00 IST on 31 December was verified in the database and guardian inbox. Email remains separate. The new audit view is available to registrar/system administrator.
