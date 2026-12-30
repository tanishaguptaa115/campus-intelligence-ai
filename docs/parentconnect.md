# ParentConnect — P0 scoped implementation
The official PRD names guardian links, topic consent and one notice type as P0. This increment implements the timetable template in English and a consent-filtered in-app portal. Standalone attendance analytics is deferred until P0 is complete. Actual email delivery and automated worker are not implemented.

## Workflow
1. Provision active guardian accounts with campus memberships in Supabase outside the browser app.
2. Admissions staff create links from actual enrolled students to those accounts. Record an institutional verification reference and the last authorized date (at most 365 days out). The registrar must independently verify. Revocation is supported.
3. A guardian signs in, selects the campus, and explicitly enables timetable notices. Default is no consent; each change appends a consent-history event.
4. Staff choose a section and preview eligible, missing consent, unverified/expired and no-link counts. Queue the fixed neutral template (100 eligible recipients max; one notice per section per 24 hours).
5. Staff process eligible notices manually. The server rechecks live link and consent, defers normal notices during 20:00–08:00 campus time, and skips guardians with three deliveries in the previous rolling seven days.
6. Guardians see only their own currently permitted in-app notices. No real email/SMS is sent. Explicit consent changes or revocation hide notices when access is no longer permitted.

## Limitations
No actual guardians or students are seeded. Student DOB and adult-consent tracking do not exist in the current enrollment schema, so staff must set the authorization expiry before any required age-based transition; automatic birthday pause remains pending. Language is English only, no conversation/reply or large-group approval, no weekly digest, no student portal, no external email transport. Manually composed notices are generic and not automatically triggered by timetable publication. The project must implement these missing capabilities as applicable; do not claim full ParentConnect or all P0 complete. Direct browser database access to guardian tables is revoked; RPCs enforce tenant and object permissions.

## P0 email preparation
Guardians independently opt in to email using a confirmed Auth address. Staff prepare an idempotent outbox only after the portal notice passes its consent, quiet-hour and delivery-limit checks. Preparation rechecks link validity, topic consent, email opt-in and verified email. Revoking email consent immediately skips pending email intents. No email addresses are copied to the outbox or returned to staff. Outbox statuses never pretend to be sent. No external mail provider has been configured; actual email delivery, retry/provider response validation and final pre-send recheck remain required.
