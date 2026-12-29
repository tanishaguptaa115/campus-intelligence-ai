# Architecture Overview

## Architectural style

Start with a modular monolith to keep deployment, debugging and integration manageable for an individual project. Keep clear module boundaries so components can be separated later if justified.

## Logical layers

1. React + TypeScript client
2. FastAPI routes and request validation
3. Application services / workflow orchestration
4. Domain modules (identity, admissions, finance, timetable, faculty, guardian communication)
5. PostgreSQL persistence
6. Optional integration adapters (OCR/LLM, email, payment sandbox)

## Core design principles

- PostgreSQL is the source of truth for institutional records.
- Enforce authorization on the server, not only in the UI.
- Use transactions for consequential multi-record updates.
- Use deterministic rules for financial calculations and hard scheduling constraints.
- Use AI for extraction, retrieval and suggestions where appropriate; require human approval for sensitive decisions.
- Record actor, action, timestamp and relevant entity in audit history.
- Use synthetic data in development and demo environments.

## Initial workflow boundaries

- Admissions: application -> document review -> approval -> enrollment.
- Finance: fee plan -> instalment ledger -> bank CSV import -> candidate matching -> authorized confirmation.
- Timetable: input validation -> conflict detection -> proposed repair -> authorized publication.
- Guardian communication: verified guardian -> recorded consent -> approved notification -> delivery status.

## Open decisions

- Confirm exact P0 acceptance criteria against the official guidebook.
- Finalize role matrix and entity relationships.
- Select authentication and hosting configuration.
- Confirm which external integrations may be simulated.
