# Live timetable studio

The coordinator creates an immutable input snapshot, runs the bounded deterministic constraint solver, saves a revision, and submits it. An independent registrar can publish only a fully valid submitted version; the database independently revalidates room, teacher, group, duration, workload and freshness constraints. A newer publication archives the previous version. Faculty workload reflects the published version only.

## Setup

1. Sign in with a staff account that has an active campus membership and an active-organization JWT claim. The coordinator creates drafts; registrar reviews them.
2. Configure available rooms, active faculty profiles with active teacher memberships, courses and section-course assignments. Teacher qualification defaults to assigned courses; additional qualifications and unavailable slots are stored separately.
3. Open Timetable studio and select an academic term. Initialize standard slots (5 days x 6 hours) if none exist.
4. Choose enrolled or planned capacity. Planned uses the greater of section capacity and enrolled count. Empty enrolled sections are omitted. This choice is persisted per version.
5. Create draft, generate, review validation, lock meetings if needed, save, submit. Registrar enters a reason and publishes or rejects.

The separate synthetic demo is local-only; it is not a campus publication. The seeded campus does not yet contain real staff identities or assigned courses. No invented enrollment is used.

## Verification and limitations

- `npm run build` and `npm test` pass (8 tests).
- `supabase/tests/live_timetable_smoke.sql` was executed against the seeded demo project with all temporary writes rolled back. It verified lab split, clash rejection, saved revision, optimistic concurrency, independent registrar role and published workload.
- Slot initialization is 60-minute-based; durations not representable in slots may remain unplaced. The solver is bounded and cannot guarantee an optimal solution. Faculty setup, custom slot editing, notifications, individual student group assignment, attendance and end-to-end browser login are not complete.
- The backend rejects stale input snapshots, and direct app writes to timetable tables are not allowed.
