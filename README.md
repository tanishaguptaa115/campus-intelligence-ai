# Campus Intelligence

**AI-powered Institutional Management System**  
AI Mill Internship Program 2027 — Problem Statement AIC-2027-P03

Campus Intelligence is an individual project to build a unified institutional platform connecting admissions, finance, academic scheduling, faculty operations, guardian communication, institutional knowledge and placement workflows.

## Delivery principle

**P0 functionality first.** Complete and test the required P0 workflows before investing in advanced P1/P2 features. Prefer a small, reliable end-to-end product over a large collection of incomplete screens.

## Current implementation status

### Completed foundation
- Supabase project connected and healthy.
- Tenant identity foundation deployed: organizations, user profiles, memberships and append-only audit events.
- RLS enabled and baseline policies installed for the identity foundation.
- Academic master-data migration prepared/deployed separately: departments, academic terms, programmes, courses, rooms, faculty profiles, sections and section-course assignments.

### In progress
- Authenticated onboarding and trusted active-organization claim issuance.
- Admissions enquiry-to-enrollment vertical slice.
- Automated security and workflow tests.

### Planned P0
- Authentication, role-based access, tenant isolation and audit history.
- Academic master data.
- Enquiry-to-enrollment with document checklist and seat control.
- Fee plans, instalments, invented bank CSV import and explainable payment reconciliation.
- Timetable clash checks and simple repair proposals.
- Faculty workload calculation.
- Guardian linking, consent and one notice type.

## Architecture

Modular monolith:
- `frontend/` — React + TypeScript + Vite.
- `backend/` — Python + FastAPI.
- `supabase/` — PostgreSQL migrations and database checks.
- `docs/` — architecture, requirements traceability and decisions.

## Data and safety

- Use synthetic/demo records only.
- Never commit API keys, database passwords, service-role keys, real student identity documents or payment records.
- Keep service-role credentials server-side.
- Enforce tenant isolation and least privilege with database RLS.
- Require human approval for sensitive institutional decisions.
- AI-generated suggestions are advisory and never authoritative decisions.

## Local development

Setup instructions will be maintained in `docs/` as the frontend and backend scaffolding is inspected and verified.
