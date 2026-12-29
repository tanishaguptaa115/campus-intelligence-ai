# ADR 0002 — Academic master-data foundation

- Status: Accepted
- Scope: P0 academic reference data

## Decision

Build the minimum shared academic catalogue required by admissions, enrollment, timetable and faculty workload:

- Departments
- Academic terms
- Programmes
- Courses
- Rooms
- Faculty profiles
- Sections
- Section-course-faculty assignments

Every table is tenant-scoped, carries creation/update metadata and a version, and has RLS enabled. Composite foreign keys include `organization_id` so a record in one institution cannot reference a department, programme, room, faculty member or section belonging to another institution.

Writes are restricted by role:
- Registrar/system administrator: terms and programme catalogue.
- Head of department: department/course/programme and faculty master data.
- Campus administrator/timetable coordinator: room management.
- Timetable coordinator/registrar: section creation and section-course assignments.

The faculty profile must point to a membership in the same organization. Faculty qualifications and specializations are descriptive metadata; the timetable engine must still validate course eligibility and weekly load.

## Scope boundary

This migration does not create student or applicant records, seat holds, fee plans, payment data, timetable slots or guardian contacts. Those are separate workflow migrations with their own business invariants and tests.

## Validation

Verify all eight tables exist, RLS is enabled, read/write policies are present, and same-tenant composite foreign keys exist. Then add transactional workflow tests before UI integration.
