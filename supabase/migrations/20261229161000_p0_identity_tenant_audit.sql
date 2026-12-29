-- Campus Intelligence: tenant-aware identity and audit foundation.
-- Apply with Supabase migrations; never paste service-role credentials into the client.

create extension if not exists pgcrypto;

create table if not exists public.organizations (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(trim(name)) between 2 and 160),
  timezone text not null default 'Asia/Kolkata',
  settings jsonb not null default '{}'::jsonb,
  status text not null default 'active'
    check (status in ('active', 'suspended', 'closed')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid references auth.users(id) on delete set null,
  updated_by uuid references auth.users(id) on delete set null,
  version integer not null default 1 check (version > 0)
);

create table if not exists public.user_profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  full_name text not null check (char_length(trim(full_name)) between 1 and 120),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.organization_memberships (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete restrict,
  user_id uuid not null references auth.users(id) on delete cascade,
  role text not null check (role in (
    'admissions_officer', 'registrar', 'accounts_officer', 'finance_head',
    'timetable_coordinator', 'head_of_department', 'teacher',
    'campus_administrator', 'placement_officer', 'student', 'guardian',
    'system_administrator'
  )),
  status text not null default 'active'
    check (status in ('invited', 'active', 'disabled')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid references auth.users(id) on delete set null,
  updated_by uuid references auth.users(id) on delete set null,
  version integer not null default 1 check (version > 0),
  constraint organization_memberships_org_user_unique unique (organization_id, user_id)
);

create table if not exists public.audit_events (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete restrict,
  occurred_at timestamptz not null default now(),
  actor_id uuid not null,
  action text not null check (action ~ '^[a-z][a-z0-9_]*\\.[a-z][a-z0-9_]*$'),
  object_type text not null,
  object_id uuid,
  before_json jsonb,
  after_json jsonb,
  request_id text not null
);

create index if not exists organization_memberships_user_org_idx
  on public.organization_memberships (user_id, organization_id)
  where status = 'active';
create index if not exists audit_events_org_occurred_idx
  on public.audit_events (organization_id, occurred_at desc);
create index if not exists audit_events_object_idx
  on public.audit_events (organization_id, object_type, object_id);

create or replace function public.set_updated_at()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  new.updated_at := now();
  new.version := old.version + 1;
  return new;
end;
$$;

create or replace function public.current_organization_id()
returns uuid
language sql
stable
security definer
set search_path = public, auth
as $$
  select nullif(auth.jwt() -> 'app_metadata' ->> 'active_organization_id', '')::uuid
$$;

create or replace function public.is_active_org_member(target_org uuid)
returns boolean
language sql
stable
security definer
set search_path = public, auth
as $$
  select exists (
    select 1
    from public.organization_memberships m
    where m.organization_id = target_org
      and m.user_id = auth.uid()
      and m.status = 'active'
  )
$$;

create or replace function public.has_org_role(target_org uuid, allowed_roles text[])
returns boolean
language sql
stable
security definer
set search_path = public, auth
as $$
  select exists (
    select 1
    from public.organization_memberships m
    where m.organization_id = target_org
      and m.user_id = auth.uid()
      and m.status = 'active'
      and m.role = any(allowed_roles)
  )
$$;

create or replace function public.reject_audit_mutation()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  raise exception 'audit_events are append-only';
end;
$$;

drop trigger if exists organizations_set_updated_at on public.organizations;
create trigger organizations_set_updated_at before update on public.organizations
for each row execute function public.set_updated_at();

drop trigger if exists user_profiles_set_updated_at on public.user_profiles;
create trigger user_profiles_set_updated_at before update on public.user_profiles
for each row execute function public.set_updated_at();

drop trigger if exists memberships_set_updated_at on public.organization_memberships;
create trigger memberships_set_updated_at before update on public.organization_memberships
for each row execute function public.set_updated_at();

drop trigger if exists audit_events_immutable on public.audit_events;
create trigger audit_events_immutable before update or delete on public.audit_events
for each row execute function public.reject_audit_mutation();

alter table public.organizations enable row level security;
alter table public.user_profiles enable row level security;
alter table public.organization_memberships enable row level security;
alter table public.audit_events enable row level security;

-- Explicit grants: RLS and SQL privileges are both required for access.
revoke all on public.organizations, public.user_profiles,
  public.organization_memberships, public.audit_events from anon, authenticated;

grant select on public.organizations to authenticated;
grant select, update on public.user_profiles to authenticated;
grant select on public.organization_memberships to authenticated;
grant select on public.audit_events to authenticated;

grant all on public.organizations, public.user_profiles,
  public.organization_memberships, public.audit_events to service_role;

revoke all on function public.current_organization_id() from public, anon;
revoke all on function public.is_active_org_member(uuid) from public, anon;
revoke all on function public.has_org_role(uuid, text[]) from public, anon;
grant execute on function public.current_organization_id() to authenticated, service_role;
grant execute on function public.is_active_org_member(uuid) to authenticated, service_role;
grant execute on function public.has_org_role(uuid, text[]) to authenticated, service_role;

drop policy if exists organizations_member_read on public.organizations;
create policy organizations_member_read on public.organizations
for select to authenticated
using (
  id = (select public.current_organization_id())
  and (select public.is_active_org_member(id))
);

drop policy if exists profiles_read_self on public.user_profiles;
create policy profiles_read_self on public.user_profiles
for select to authenticated
using (id = (select auth.uid()));

drop policy if exists profiles_update_self on public.user_profiles;
create policy profiles_update_self on public.user_profiles
for update to authenticated
using (id = (select auth.uid()))
with check (id = (select auth.uid()));

drop policy if exists memberships_read_self_or_admin on public.organization_memberships;
create policy memberships_read_self_or_admin on public.organization_memberships
for select to authenticated
using (
  user_id = (select auth.uid())
  or (
    organization_id = (select public.current_organization_id())
    and (select public.has_org_role(
      organization_id, array['system_administrator']::text[]
    ))
  )
);

drop policy if exists audit_events_read_authorized on public.audit_events;
create policy audit_events_read_authorized on public.audit_events
for select to authenticated
using (
  organization_id = (select public.current_organization_id())
  and (select public.has_org_role(
    organization_id, array['system_administrator', 'registrar']::text[]
  ))
);

comment on table public.organizations is
  'Tenant root. Active tenant is selected by a trusted app_metadata JWT claim.';
comment on table public.organization_memberships is
  'User-to-organization membership and role assignments; writes are server-controlled.';
comment on table public.audit_events is
  'Append-only audit trail. Writes are service-side only; no client UPDATE or DELETE.';
comment on function public.current_organization_id() is
  'Reads active_organization_id from trusted auth app_metadata, never from request body.';
