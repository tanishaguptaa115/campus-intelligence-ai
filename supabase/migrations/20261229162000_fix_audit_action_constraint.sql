-- Correct the action-name delimiter check from the identity/audit foundation.
alter table public.audit_events
  drop constraint if exists audit_events_action_check;

alter table public.audit_events
  add constraint audit_events_action_check
  check (action ~ '^[a-z][a-z0-9_]*[.][a-z][a-z0-9_]*$');
