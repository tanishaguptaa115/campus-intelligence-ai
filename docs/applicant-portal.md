# Applicant portal (P0 increment)

A pre-provisioned, active campus membership with role `applicant` and a confirmed Supabase Auth email can use the applicant portal. It cannot read internal academic tables or staff admissions records. Applicant signup and SMS OTP are not provided; an administrator provisions accounts using the project's Auth and membership workflow.

1. Applicant signs in, selects the campus, chooses an active programme and intake with an active/planned section, and enters name, date of birth and self-reported qualifying score.
2. A submitted application is created with the confirmed email, linked to the authenticated account. The unique index prevents a second application from the same account for programme/intake.
3. The portal displays the programme checklist. PDF/JPEG/PNG uploads (maximum 10 MB) go to the private document bucket under the tenant/application/random object path. The registration RPC verifies the owner, file metadata, checklist type and applicant ownership. Rejected files can be replaced; pending and verified evidence cannot be overwritten.
4. Staff review evidence and evaluate eligibility using the existing admissions workflow. A registrar issues the offer and fee plan. Applicant can accept an unexpired offer or withdraw before acceptance. Finance still gates real enrollment.
5. The portal shows the fee plan (not a statement of amounts actually paid) and enrollment confirmation when available.

Known dates of birth now pause guardian access for links created before age 18 once the student reaches 18. Existing records without DOB still rely on expiry and independent authorization verification. Adult student-specific consent renewal remains incomplete.

## Verification and limitations
The rollback database test uses synthetic identities and simulated storage metadata, not actual object bytes or browser sessions. Real upload/sign-in and signed URL interaction still require authenticated browser testing. No production identities or documents are created. Mobile OTP, address/PIN, duplicate detection across different accounts, public signup, intake-open configuration beyond active terms/sections, re-linking pre-existing staff-created applications, and fully automated age/consent renewal are not implemented. Applicant-reported score must be checked by staff against submitted evidence; no AI document reading or automatic rejection.
