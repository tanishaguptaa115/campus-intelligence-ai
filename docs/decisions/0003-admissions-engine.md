# P0 Admissions engine
This migration fixes profile updates, rejects suspended tenants, and adds the admissions workflow.

## Flow
1. Admissions officer or registrar creates an enquiry using create_admission.
2. advance_admission with action submit transitions the enquiry.
3. Upload PDF/JPEG/PNG to private admission-documents bucket at organization UUID/application UUID/unique filename (10 MB limit). Use the logged-in user's token; never expose a service role key.
4. Call register_admission_document to attach the uploaded object, then review_admission_document to explicitly verify or reject it. Rejected evidence may be replaced. Files cannot be overwritten by signed-in users.
5. advance_admission with action verify_documents requires at least one document and no pending/rejected documents; a programme-specific mandatory checklist is still needed.
6. Registrar approves only when the score meets the programme threshold, or rejects submitted/verified applications.
7. Registrar enrolls into a compatible section. A section row lock serializes seat allocation and the unique application constraint prevents duplicate enrollments.

Every transition requires the current version. The tenant comes from trusted app_metadata and active DB membership, not a user-supplied role. Read policies restrict applicant PII to admissions staff and system administrators. The RPC engine records audit events without applicant PII. No real applicant data is seeded.

## Remaining work
Trusted organization selection/onboarding and live authentication setup, required document checklist, eligibility correction workflow, browser UI, actual upload/verification end-to-end tests, student identity provisioning, and capacity-change guard. No email or payment integration yet. Verify against official PRD before marking P0 complete.
