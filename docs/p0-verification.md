# P0 verification matrix — 29 December 2026

Backend regression fixture scripts were rerun against the connected hosted demo database, then rolled back. Frontend production build and 10 tests passed (including two demo runner unit tests). This is evidence of tested scenarios, not a claim that every P0 item has passed.

| PRD test | Evidence / status |
|---|---|
| T-01 last seat concurrent offers | Sequential capacity gate tested; simultaneous transactions not yet tested |
| T-02 fee plan | Admissions and finance rollback workflow checked |
| T-03 returned required document | Applicant rollback test passed |
| T-04 expired hold frees capacity | Expiry filtering implemented; scheduled cleanup and time-based end-to-end test pending |
| T-05 match scores 68/59/50 | Finance rollback script passed |
| T-06 duplicate statement | Finance rollback script passed |
| T-07 own refund approval denied | Adjustment rollback script passed |
| T-08 34 students in 30-seat lab | Local constraint test passed |
| T-09 repair | Local solver test, live 17+17 split fixture passed |
| T-10 consent withdrawn | ParentConnect 34-student test passed |
| T-11 34 lab hours vs 30 supply | Local preflight test passed |
| T-12 another applicant's file | RLS metadata fixture passed; real URL test pending |
| T-13 accounts opens mark sheet | Existing staff storage policy scopes read; actual authenticated browser and denial-audit verification pending |
| T-16 hidden certificate instructions | No OCR/LLM document interpretation; explicit adversarial file test pending |
| T-18 16+4 against 18 hours | Faculty allocation trigger and rollback test |
| T-20 incorrect statement total | Finance rollback script passed |
| T-21 split over-allocation | Finance rollback script passed |

## Integrated vertical slice

The cross-module rollback test `supabase/tests/vertical_slice_smoke.sql` passed: seven roles, four document metadata records, eligibility, registrar offer, accepted offer, ₹28,600 synthetic first installment, receipt and enrollment, enrolled-size timetable and registrar publication, workload, verified guardian link, consent and portal delivery. The Accounts role could not read applicant storage metadata. No permanent test records remained. The local Auth/Storage runner is available but has not been executed against the hosted API.

## Known limitations
- Full browser end-to-end demo, actual Storage upload/read, concurrent requests and fresh database migration replay pending.
- Email delivery/worker, automated seat-expiry status cleanup, self-service signup/OTP, complete guardian age-based consent renewal pending.
- Allocation guard enforces base planned teaching hours per term. Laboratory-group workload is checked again by timetable constraints; other non-teaching duties, qualifications-only allocation and exceptions need more work.
- Attendance, RAG, placement and advanced AI features not yet implemented.

## December 30 follow-up
A temporary service-role-only hosted Auth/Storage smoke endpoint was deployed and called via the connector. The strict service credential check returned HTTP 403 twice (including a diagnostic build). No authentication or storage checks ran and no fixture creation was attempted. The temporary function was deleted. Do not relax its authorization; run the existing private VS Code demo runner with the owner-supplied local service role and public key instead. No credentials were printed or committed.

A separate email-preference and outbox workflow was added. It never sends email; a verified sender/provider and authorized end-to-end dispatch test are still outstanding.

Hosted email rollback test passed: four consent/recipient cases, 28 portal deliveries, two eligible email intents, duplicate preparation prevented, withdrawal skipped and no external delivery. Seven-role integrated vertical slice passed again; frontend build and 14 unit tests passed. Database confirmed 41/41 public tables protected by RLS, zero users, applications, uploaded admission files and outbox rows after cleanup/rollback.

### Controlled sender and concurrent seat test
The hosted dispatch migration and service-only claim/finish SQL test passed: verified consent and allowlist checked, unauthorized direct claim denied, provider result recorded correctly, duplicate claim/finish blocked. Deployed `parent-email-dispatch` with JWT verification; anonymous invocation returned 403. Four local mocked provider tests and a last-seat result-validator test passed (19 total frontend/runner tests; production build passed). No external email was sent. No verified sender or allowlisted recipient is configured here.

The live offer function was inspected: it locks the application and section row before reading occupied capacity and creating the hold/fee plan. The optional real simultaneous last-seat test is now part of the private demo runner (see demo runbook); it has not been executed in the hosted API because local demo credentials remain unconfigured. Do not count it as a passed concurrency test. All actual Auth, Storage and browser tests still require the private local run.
