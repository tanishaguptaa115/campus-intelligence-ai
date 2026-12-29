# ADR 0001 — Tenant identity, memberships and audit foundation

- Status: Accepted for the P0 starter build
- Date: 2026-12-29
- Scope: Supabase Auth + PostgreSQL foundation

## Context

Campus Intelligence is a multi-tenant institutional system. The PRD requires organization isolation, least-privilege roles, and an audit trail that application users cannot quietly rewrite. The active organization must never be accepted from an untrusted request body.

## Decision

1. Supabase Auth owns credentials and sessions. `user_profiles` stores the display name keyed to `auth.users`.
2. `organizations` is the tenant root. `organization_memberships` assigns one role and status per user/organization.
3. The active tenant is carried in the trusted JWT `app_metadata.active_organization_id` claim. A server-side organization switch must verify an active membership before issuing/refeshing a token with that claim. Never place this claim in user-editable `user_metadata`.
4. Tenant-owned business tables added later must include `organization_id`, enable RLS, and use the same membership/active-organization checks.
5. Membership and organization creation/role changes are server-controlled. The browser cannot grant itself a role.
6. `audit_events` is append-only. Authenticated users may read only when their active-organization role permits it; writes are service-side only. Record actor, action, object, timestamp and request ID, and mask sensitive values in before/after snapshots.
7. The service-role key stays server-side and out of source control.

## Initial role vocabulary

`admissions_officer`, `registrar`, `accounts_officer`, `finance_head`, `timetable_coordinator`, `head_of_department`, `teacher`, `campus_administrator`, `placement_officer`, `student`, `guardian`, `system_administrator`.

## Consequences and follow-up

- The first migration establishes identity, tenant membership, RLS and audit primitives; it does not yet implement the admissions or finance domain.
- A trusted onboarding/organization-switch API and custom-claim issuance flow must be implemented before multi-organization user switching is exposed.
- Every subsequent table requires explicit grants and RLS policies plus allow/deny tests.
- Run the Supabase database test suite and verify cross-tenant denial before connecting real records.
- Demo data must be synthetic. Do not use real student identity documents or payment records.
