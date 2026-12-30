# Campus Intelligence
AI Mill Internship Program 2027 · AIC-2027-P03

An individual, AI-assisted institutional operations project. It connects applicant admissions, document review, fee reconciliation, academic master records, timetable generation, faculty workload and guardian communication. The priority is reliable P0 workflows rather than claiming unfinished advanced features.

## Run locally
1. Clone this repository and open it in VS Code.
2. In `frontend`, run `npm ci`.
3. Copy `.env.example` to `.env.local`. Set the Supabase project URL and public anon/publishable key only.
4. Run `npm run dev`, then open the URL printed by Vite.
5. Use a provisioned demo account for the intended role. See [demo runbook](docs/demo-runbook.md) for the optional one-command synthetic Auth/Storage demo runner, required private local configuration and demo sequence.
6. Verify with `npm test` and `npm run build`.

The already-configured Supabase project has applied its hosted migrations. Do **not** blindly run database migration replay or reset against it. For a new empty project see [migration order](docs/migration-order.md).

## Architecture
- React + TypeScript + Vite frontend; Supabase Auth, Postgres, RLS, Storage and RPCs form the currently functional backend.
- Python/FastAPI scaffold exists for future server-side integrations; it is not required to run current P0 modules.
- SQL migrations, synthetic seeds, rollback tests and module documentation are in `supabase/` and `docs/`.
- Timetable generation uses a deterministic bounded constraint solver with independent server checks, not an LLM. Financial matching uses deterministic explainable rules, not automated discretionary approval.

## Current implementation
| Module | Status |
|---|---|
| Tenant/role access and audit | Implemented; security fixtures exercised |
| Applicant portal and staff admissions | Implemented for pre-provisioned confirmed-email accounts; applicant-owned reconciled fee and receipt view |
| Fee plans, CSV reconciliation and adjustment records | Implemented; rollback workflow tests passed |
| Academic data and faculty assignment | Implemented; active faculty validation and load check |
| Timetable generation, saved versions and registrar approval | Implemented; constraint solver and database fixtures passed; teacher-owned published schedule |
| ParentConnect | Consent-filtered in-app notice, email outbox and guarded optional test dispatch |
| Campus Knowledge | Natural-language lexical retrieval, independent policy approval and optional model evidence selection; synthetic sources |
| Email/SMS, public signup, generative AI assistant and placement | Pending |

See the [P0 verification matrix](docs/p0-verification.md) for current evidence and remaining gaps. User-run persistent synthetic demo verified real Auth sign-ins, real Storage transfer, reconciliation and simultaneous seat requests; remaining browser checks and live email still pending. No real student or guardian data is included.

## Important data safety
Never commit API keys, service-role keys, DB passwords, actual identity documents or bank records. Use synthetic records only. Keep privileged credentials server-side and human approval for sensitive institutional decisions. No real payment is made by this demo.
