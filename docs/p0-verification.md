# P0 verification matrix — 31 December 2026

Backend regression fixture scripts were rerun against the connected hosted demo database, then rolled back. Latest frontend production build and 20 tests passed. This is evidence of tested scenarios, not a claim that every P0 item has passed.

| PRD test | Evidence / status |
|---|---|
| T-01 last seat concurrent offers | Actual simultaneous hosted API requests passed in persistent synthetic demo: one offer and one seat rejection |
| T-02 fee plan | Admissions and finance rollback workflow checked |
| T-03 returned required document | Applicant rollback test passed |
| T-04 expired hold frees capacity | Hosted rollback: past deadline, worker expires hold, next eligible applicant successfully takes the only seat; scheduler registered |
| T-05 match scores 68/59/50 | Finance rollback script passed |
| T-06 duplicate statement | Finance rollback script passed |
| T-07 own refund approval denied | Adjustment rollback script passed |
| T-08 34 students in 30-seat lab | Local constraint test passed |
| T-09 repair | Local solver test, live 17+17 split fixture passed |
| T-10 consent withdrawn | ParentConnect 34-student test passed |
| T-11 34 lab hours vs 30 supply | Local preflight test passed |
| T-12 another applicant's file | Hosted Storage RLS on real demo object and cross-applicant authorization/denial audit passed with simulated JWT; owner-run actual second-client Storage denial and denial audit subsequently passed |
| T-13 accounts opens mark sheet | Actual authenticated Accounts client denied signed evidence URL; audit RPC denied and logged in hosted rollback test |
| T-16 hidden certificate instructions | No OCR/LLM interpretation; invisible instruction PDF generation unit test passed; owner-run actual adversarial upload passed (application submitted, document pending) |
| T-18 16+4 against 18 hours | Faculty allocation trigger and rollback test |
| T-20 incorrect statement total | Finance rollback script passed |
| T-21 split over-allocation | Finance rollback script passed |

## Integrated vertical slice

The cross-module rollback test `supabase/tests/vertical_slice_smoke.sql` passed: seven roles, four document metadata records, eligibility, registrar offer, accepted offer, ₹28,600 synthetic first installment, receipt and enrollment, enrolled-size timetable and registrar publication, workload, verified guardian link, consent and portal delivery. The Accounts role could not read applicant storage metadata. No permanent test records remained. The local Auth/Storage runner was subsequently executed successfully against the hosted API on 30 December; see follow-up below.

## Known limitations
- Some browser journeys and fresh database migration replay remain pending; actual Auth sign-in, Storage upload/read and simultaneous seat requests passed for the persistent synthetic demo.
- Real email delivery, self-service signup/OTP and complete guardian age-based consent renewal pending. Automatic seat expiry and in-app guardian delivery were implemented subsequently (see closure/recheck below).
- Allocation guard enforces base planned teaching hours per term. Laboratory-group workload is checked again by timetable constraints; other non-teaching duties, qualifications-only allocation and exceptions need more work.
- Attendance, RAG, placement and advanced AI features not yet implemented.

## December 30 follow-up
A temporary service-role-only hosted Auth/Storage smoke endpoint was deployed and called via the connector. The strict service credential check returned HTTP 403 twice (including a diagnostic build). No authentication or storage checks ran and no fixture creation was attempted. The temporary function was deleted. Do not relax its authorization; run the existing private VS Code demo runner with the owner-supplied local service role and public key instead. No credentials were printed or committed.

A separate email-preference and outbox workflow was added. It never sends email; a verified sender/provider and authorized end-to-end dispatch test are still outstanding.

Hosted email rollback test passed: four consent/recipient cases, 28 portal deliveries, two eligible email intents, duplicate preparation prevented, withdrawal skipped and no external delivery. Seven-role integrated vertical slice passed again; frontend build and 14 unit tests passed. Database confirmed 41/41 public tables protected by RLS, zero users, applications, uploaded admission files and outbox rows after cleanup/rollback.

### Controlled sender and concurrent seat test
The hosted dispatch migration and service-only claim/finish SQL test passed: verified consent and allowlist checked, unauthorized direct claim denied, provider result recorded correctly, duplicate claim/finish blocked. Deployed `parent-email-dispatch` with JWT verification; anonymous invocation returned 403. Four local mocked provider tests and a last-seat result-validator test passed (19 total frontend/runner tests; production build passed). No external email was sent. No verified sender or allowlisted recipient is configured here.

The live offer function was inspected: it locks the application and section row before reading occupied capacity and creating the hold/fee plan. The optional real simultaneous last-seat test is part of the private demo runner (see demo runbook) and subsequently passed in the user-run persistent synthetic demo.

## Persistent demo and follow-up — 31 December 2026
Evidence from the user-run terminal log and screenshots, cross-checked with read-only hosted SQL:
- Seven real Auth sign-ins and active memberships; four actual synthetic PDF uploads, byte-exact own download, Accounts signed-evidence denial, applicant approval denial.
- Human verification, offer, acceptance, no premature enrollment; invented ₹28,600 credit and one receipt; enrolled applicant linked to Section B. Total plan ₹57,200; outstanding ₹28,600.
- Enrolled-size timetable published; two one-hour meetings, lecturer load 2 of 18 hours. Local browser synthetic scenario: two conflicts repaired to zero, two 17-student groups, locked class retained. Impossible demand reports 34 hours needed vs 30 available.
- Academic master data displayed: 3 courses, 2 rooms, 1 faculty, 1 assignment. Accounts dashboard displayed reconciled payment and receipt. Knowledge retrieval correctly selected two separate synthetic policies and declined an unsupported question.
- Guardian link verified with consent; one in-app notice queued until 08:00 IST, 31 December. Actual inbox delivery was subsequently verified at 08:00 IST (see recheck below); real email remains unverified. No real messages or payment were sent.
- Actual simultaneous last-seat offer requests: exactly one successful offer, one capacity rejection, one hold and one fee plan.

### Self-service portal release
Added narrow authenticated RPCs for applicant-owned reconciled installments and original/net receipt amounts, and teacher-owned latest published timetable per term and workload. No new table grants or financial writes. The existing teacher account previously had no dedicated workspace; the applicant screen previously only displayed the planned fee installments. New frontend surfaces and checkbox/warning styling resolve these gaps.
- Hosted additive migration applied. Permission metadata confirms authenticated execute, anonymous/service-role execute denied on both functions.
- Hosted synthetic-fixture SQL role assertions passed: applicant-owned fee ledger, unrelated application denied, applicant denied teacher RPC, staff-only policy omitted for applicant, teacher two meetings / 120 minutes, teacher denied applicant finance, guardian verified/consented link and denied teacher RPC, Accounts denied applicant-only RPC. This test simulates authenticated claims in SQL; it is not a new actual browser login or UI test.
- Frontend 19 existing unit tests and production TypeScript/Vite build passed. New UI visual checks remain pending on the downloaded local project.
- Remaining P0 gaps include configured/verified email delivery, actual cross-applicant Storage URL denial and denial audit, time-based seat expiry, full clean setup replay and explicitly adversarial PDF content test. No claim of 100% P0 completion.

### Document access audit and expiry refresh
- Added a hosted authenticated RPC to authorize requests for registered document links. It restricts access to registrar/admissions staff in the selected campus or the verified owning applicant. Allowed requests record a document ID; denied requests record no document ID, path or private evidence. Direct Storage RLS remains authoritative. Existing clients now call the RPC before creating a 60-second signed link.
- Hosted rollback test on the synthetic demo passed: owner and registrar allowed, unrelated applicant and accounts officer denied, invalid path denied, two allow audit rows and three denial audit rows with no denied object IDs. Anonymous and service-role RPC execute denied. This is SQL role simulation, not an actual cross-applicant signed URL test. It records link authorization attempts via the app, not raw Storage API attempts or actual file downloads.
- Registrar/admissions screen automatically invokes the existing scoped expiry cleanup before refreshing records, in addition to the manual control. Database offer issuance already excludes time-expired reservations when calculating capacity. Accepted overdue records are preserved for human review rather than silently changed to expired. At that stage a staff refresh was required; a dedicated pg_cron worker was subsequently added and verified (see closure/recheck below).
- No synthetic demo data reset and no external email or payment initiated.
- Dedicated seat-expiry hosted rollback test also passed: expired unaccepted hold released, application transitioned to expired, second invocation returns zero, accepted overdue hold unchanged, student invocation denied.


## P0 closure iteration
- Added a database-owner-only bounded expiry worker; it closes overdue unaccepted offers, attributes events to a system actor rather than impersonating staff, and skips locks. Accepted overdue records remain for staff review. Job registered in pg_cron every five minutes.
- Hosted rollback capacity test passed using the existing synthetic one-seat race: move winning hold deadline into past, invoke worker, observe expired/released status and system audit; issue the other eligible applicant's offer into the newly free seat; exactly one active hold remains. Authenticated worker invocation denied. Registrar audit feed allowed, Accounts audit feed denied.
- Registrar/system administrator now have a read-only campus audit history view (latest 200 metadata rows; no private before/after payload).
- Extended hosted test verified Storage RLS against an actual existing synthetic object: owner can see it, unrelated applicant and Accounts cannot see it, denial events have no object ID. SQL-simulated JWT does not replace actual signed-URL API verification for a second applicant.
- Parent portal worker processes only already-queued in-app notices in an active campus during allowed hours. It reuses the same consent, link and rate-limit logic and lock order as the staff process action. Job registered every five minutes; hosted rollback test delivered existing synthetic notice to guardian inbox in a simulated eligible time window and denied guardian worker execution. Original queued notice and timezone preserved by rollback.
- Both cron jobs are registered and active. Hosted cron history confirms both succeeded at 01:05 IST on 31 December 2026. Worker effects were tested with rollback; actual delivery after the quiet-hour window opened was verified in the recheck below. All 41 public tables still have RLS enabled.
- 20 unit tests and production build passed. Browser automation could not start in this execution environment (Chromium binary missing); real visual verification at 390/768/1440 px remains outstanding.
- A follow-up runner, frontend/scripts/verify-existing-demo.mjs, checks actual Auth portal access, applicant receipt, teacher schedule, cross-applicant signed URL denial, denial audit and invisible-instruction PDF upload in a new synthetic applicant fixture. Syntax validated, not run remotely: private local credentials are required. Does not reset data or send any external email/payment.
- Email sender integration is implemented and mock-tested, but provider configuration, an authorized opted-in test recipient, and actual delivery proof are not available. Fresh database replay, complete responsive visual verification, literal PRD HTTP codes and setup-under-30-minutes proof remain unverified. P0 cannot honestly be declared fully acceptance-tested yet.

## Independent hosted recheck — 31 December 2026, 11:40–11:45 IST
- Both five-minute cron jobs are active and their 11:40 IST runs succeeded.
- Actual persistent ParentConnect delivery: eligible at 08:00:00 IST and delivered at 08:00:00.039098 IST, without manual processing. Guardian inbox returned exactly one delivered notice using the existing guardian identity in a SQL-simulated authenticated JWT context; guardian worker execution and Accounts inbox access were denied. No real email was sent.
- Re-executed the self-service portal, document-link audit / Storage RLS, and expiry-worker capacity rollback scripts successfully against the persistent synthetic demo. No fixture changes retained.
- Read-only counts: 41/41 public tables have RLS enabled; seven active role memberships; three synthetic applications (one enrolled, one offered, one documents verified); 12 synthetic stored documents.
- Local frontend tests: 20 passed, zero failed/skipped. TypeScript/Vite production build succeeded. The private environment and account file are unavailable in this workspace; the connected browser could not attach to the originating Windows localhost session. Actual second-applicant API sign-in/URL denial and invisible PDF upload were not certified by this recheck but subsequently passed in the owner-run follow-up below. Fresh database setup replay, responsive browser checks and authorized email delivery remain unverified. The existing private follow-up command is in the demo runbook. Do not share credentials or reset the demo.

## Owner-run authenticated follow-up — 31 December 2026, approximately 12:20 IST
The owner restored the original private demo environment and account file into a fresh GitHub ZIP and ran `npm.cmd ci` (79 packages installed, zero vulnerabilities reported by that installation's audit). npm warned about pending esbuild postinstall script approval; no security policy change was required to run the independent verification script. In the local Windows frontend terminal, `node --env-file=.env.demo.local scripts/verify-existing-demo.mjs` exited successfully, with the following results supplied by the owner:

- PASS: actual Auth, own signed link, Accounts denial, applicant receipt balance, teacher schedule and role isolation.
- PASS: guardian inbox contains a consented portal notice.
- PASS: actual cross-applicant Storage denial; denial audit; hidden certificate instruction left application submitted and document pending.
- SUCCESS: verification fixture retained in synthetic campus. No external email or real payment was sent.

This closes the previously pending actual authenticated cross-applicant and adversarial certificate upload scenarios (T-12 and T-16); the runner also reconfirmed T-13 and the guardian inbox. These results are from the owner's reported local terminal, not from a new remote browser run. Do not rerun the fixture script or delete its records blindly. No credentials are included. Remaining acceptance gaps: externally delivered authorized test email, clean database setup/migration replay, responsive visual checks, literal PRD HTTP codes and complete setup timing. Local npm dependency installation alone is not a clean database setup or new production-build proof.

## Owner-run frontend build and responsive Overview evidence — 31 December 2026, approximately 12:25–12:49 IST

- Windows frontend `npm.cmd test`: 20 passed, zero failed/skipped. `npm.cmd run build`: TypeScript/Vite production build succeeded in 3.41 seconds. Vite development server started on localhost:5173 and the registrar signed in successfully.
- Owner-supplied screenshots show the registrar Overview at 390×844 and 424×768 (mobile), 768×1024 (tablet), and 1458×900 (desktop; fit-to-window preview). Navigation and cards are visible without apparent overlap; the tablet applicant table has its own horizontal scroll; the desktop shows all table columns. The mobile navigation occupies substantial vertical space, a possible usability improvement. These screenshots validate the visible Overview only; other modules, keyboard accessibility and exactly 1440 px have not been independently verified.
- Network screenshots filtered for Supabase show visible API requests (membership, offer expiry, admissions, programmes, terms, sections, document requirements/documents, seat holds, fee plans and installments) returning HTTP 200, with an earlier cached script returning 304. Dashboard displays four synthetic enquiries, one document review, one offer/accepted and one enrolled student. Some repeated development requests are consistent with the application's React StrictMode; this is not a production load test.
- Console screenshots show recurring CORS/DNS/fetch failures involving filtering.adblock360.com, rate-us, settings-manager and in-browser-notifications. Prior source/build search found no matching application references, so third-party browser or system injection is suspected, not conclusively identified. The app's visible Supabase calls succeeded despite these errors. No CORS or browser security settings were weakened. The genuine missing favicon was fixed in repository commit 9ae146c4fad2efc837a9589ea022c76b2c8e7519 and verified in a production build; whether the owner copied the fix into the local ZIP has not been confirmed.
- Evidence scope: owner-provided terminal logs/screenshots, not direct remote control of the Windows browser. Remaining gaps: authorized external test email, isolated fresh database migration/setup replay and setup timing, literal full PRD HTTP acceptance, and broader module-by-module responsive checks. No real payment/email sent; no credentials recorded.
