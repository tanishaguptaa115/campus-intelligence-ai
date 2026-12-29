-- P0 academic master data: tenant-scoped reference records for the campus workflows.
-- Depends on 20261229161000_p0_identity_tenant_audit.sql.

create table if not exists public.departments (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete restrict,
  code text not null check (code ~ '^[A-Z0-9_-]{2,20}$'),
  name text not null check (char_length(trim(name)) between 2 and 120),
  description text,
  status text not null default 'active' check (status in ('active','inactive')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid references auth.users(id) on delete set null,
  updated_by uuid references auth.users(id) on delete set null,
  version integer not null default 1 check (version > 0),
  constraint departments_org_id_id_unique unique (organization_id,id),
  constraint departments_org_code_unique unique (organization_id,code)
);

create table if not exists public.academic_terms (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete restrict,
  code text not null check (char_length(trim(code)) between 2 and 30),
  name text not null check (char_length(trim(name)) between 2 and 100),
  starts_on date not null,
  ends_on date not null,
  status text not null default 'planned' check (status in ('planned','active','completed','cancelled')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid references auth.users(id) on delete set null,
  updated_by uuid references auth.users(id) on delete set null,
  version integer not null default 1 check (version > 0),
  constraint academic_terms_dates_valid check (ends_on >= starts_on),
  constraint academic_terms_org_id_id_unique unique (organization_id,id),
  constraint academic_terms_org_code_unique unique (organization_id,code)
);

create table if not exists public.programmes (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete restrict,
  department_id uuid not null,
  code text not null check (code ~ '^[A-Z0-9_-]{2,24}$'),
  name text not null check (char_length(trim(name)) between 2 and 160),
  qualification_level text not null check (qualification_level in ('certificate','diploma','undergraduate','postgraduate','doctoral','other')),
  duration_semesters smallint not null check (duration_semesters between 1 and 20),
  minimum_eligibility_percent numeric(5,2) check (minimum_eligibility_percent between 0 and 100),
  status text not null default 'active' check (status in ('draft','active','inactive','archived')),
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid references auth.users(id) on delete set null,
  updated_by uuid references auth.users(id) on delete set null,
  version integer not null default 1 check (version > 0),
  constraint programmes_department_same_org_fk foreign key (organization_id,department_id)
    references public.departments(organization_id,id) on delete restrict,
  constraint programmes_org_id_id_unique unique (organization_id,id),
  constraint programmes_org_code_unique unique (organization_id,code)
);

create table if not exists public.courses (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete restrict,
  department_id uuid not null,
  code text not null check (code ~ '^[A-Z0-9_-]{2,24}$'),
  name text not null check (char_length(trim(name)) between 2 and 160),
  credits numeric(4,1) not null default 0 check (credits between 0 and 60),
  weekly_hours numeric(4,1) not null default 0 check (weekly_hours between 0 and 60),
  requires_lab boolean not null default false,
  status text not null default 'active' check (status in ('active','inactive','archived')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid references auth.users(id) on delete set null,
  updated_by uuid references auth.users(id) on delete set null,
  version integer not null default 1 check (version > 0),
  constraint courses_department_same_org_fk foreign key (organization_id,department_id)
    references public.departments(organization_id,id) on delete restrict,
  constraint courses_org_id_id_unique unique (organization_id,id),
  constraint courses_org_code_unique unique (organization_id,code)
);

create table if not exists public.rooms (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete restrict,
  code text not null check (char_length(trim(code)) between 1 and 30),
  name text not null check (char_length(trim(name)) between 2 and 120),
  building text,
  floor_label text,
  capacity integer not null check (capacity between 1 and 10000),
  room_type text not null default 'classroom' check (room_type in ('classroom','laboratory','auditorium','meeting_room','other')),
  equipment jsonb not null default '[]'::jsonb check (jsonb_typeof(equipment) = 'array'),
  status text not null default 'available' check (status in ('available','maintenance','inactive')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid references auth.users(id) on delete set null,
  updated_by uuid references auth.users(id) on delete set null,
  version integer not null default 1 check (version > 0),
  constraint rooms_org_id_id_unique unique (organization_id,id),
  constraint rooms_org_code_unique unique (organization_id,code)
);

create table if not exists public.faculty_profiles (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete restrict,
  user_id uuid not null,
  department_id uuid not null,
  employee_code text not null check (char_length(trim(employee_code)) between 2 and 30),
  designation text not null check (char_length(trim(designation)) between 2 and 100),
  max_weekly_hours numeric(5,2) not null default 18 check (max_weekly_hours > 0 and max_weekly_hours <= 80),
  qualifications text[] not null default '{}',
  specializations text[] not null default '{}',
  status text not null default 'active' check (status in ('active','inactive','on_leave')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid references auth.users(id) on delete set null,
  updated_by uuid references auth.users(id) on delete set null,
  version integer not null default 1 check (version > 0),
  constraint faculty_membership_same_org_fk foreign key (organization_id,user_id)
    references public.organization_memberships(organization_id,user_id) on delete restrict,
  constraint faculty_department_same_org_fk foreign key (organization_id,department_id)
    references public.departments(organization_id,id) on delete restrict,
  constraint faculty_org_id_id_unique unique (organization_id,id),
  constraint faculty_org_employee_code_unique unique (organization_id,employee_code),
  constraint faculty_org_user_unique unique (organization_id,user_id)
);

create table if not exists public.sections (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete restrict,
  programme_id uuid not null,
  academic_term_id uuid not null,
  code text not null check (char_length(trim(code)) between 1 and 30),
  name text not null check (char_length(trim(name)) between 1 and 100),
  capacity integer not null check (capacity between 1 and 1000),
  status text not null default 'planned' check (status in ('planned','active','completed','cancelled')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid references auth.users(id) on delete set null,
  updated_by uuid references auth.users(id) on delete set null,
  version integer not null default 1 check (version > 0),
  constraint sections_programme_same_org_fk foreign key (organization_id,programme_id)
    references public.programmes(organization_id,id) on delete restrict,
  constraint sections_term_same_org_fk foreign key (organization_id,academic_term_id)
    references public.academic_terms(organization_id,id) on delete restrict,
  constraint sections_org_id_id_unique unique (organization_id,id),
  constraint sections_org_term_code_unique unique (organization_id,academic_term_id,code)
);

create table if not exists public.section_courses (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete restrict,
  section_id uuid not null,
  course_id uuid not null,
  faculty_profile_id uuid not null,
  weekly_hours numeric(4,1) not null check (weekly_hours > 0 and weekly_hours <= 40),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid references auth.users(id) on delete set null,
  updated_by uuid references auth.users(id) on delete set null,
  version integer not null default 1 check (version > 0),
  constraint section_courses_section_same_org_fk foreign key (organization_id,section_id)
    references public.sections(organization_id,id) on delete cascade,
  constraint section_courses_course_same_org_fk foreign key (organization_id,course_id)
    references public.courses(organization_id,id) on delete restrict,
  constraint section_courses_faculty_same_org_fk foreign key (organization_id,faculty_profile_id)
    references public.faculty_profiles(organization_id,id) on delete restrict,
  constraint section_courses_unique unique (organization_id,section_id,course_id)
);

create index if not exists programmes_org_department_idx on public.programmes(organization_id,department_id,status);
create index if not exists courses_org_department_idx on public.courses(organization_id,department_id,status);
create index if not exists rooms_org_type_capacity_idx on public.rooms(organization_id,room_type,capacity) where status='available';
create index if not exists faculty_org_department_idx on public.faculty_profiles(organization_id,department_id,status);
create index if not exists sections_org_term_idx on public.sections(organization_id,academic_term_id,status);
create index if not exists section_courses_org_section_idx on public.section_courses(organization_id,section_id);

drop trigger if exists departments_set_updated_at on public.departments;
create trigger departments_set_updated_at before update on public.departments for each row execute function public.set_updated_at();
drop trigger if exists academic_terms_set_updated_at on public.academic_terms;
create trigger academic_terms_set_updated_at before update on public.academic_terms for each row execute function public.set_updated_at();
drop trigger if exists programmes_set_updated_at on public.programmes;
create trigger programmes_set_updated_at before update on public.programmes for each row execute function public.set_updated_at();
drop trigger if exists courses_set_updated_at on public.courses;
create trigger courses_set_updated_at before update on public.courses for each row execute function public.set_updated_at();
drop trigger if exists rooms_set_updated_at on public.rooms;
create trigger rooms_set_updated_at before update on public.rooms for each row execute function public.set_updated_at();
drop trigger if exists faculty_profiles_set_updated_at on public.faculty_profiles;
create trigger faculty_profiles_set_updated_at before update on public.faculty_profiles for each row execute function public.set_updated_at();
drop trigger if exists sections_set_updated_at on public.sections;
create trigger sections_set_updated_at before update on public.sections for each row execute function public.set_updated_at();
drop trigger if exists section_courses_set_updated_at on public.section_courses;
create trigger section_courses_set_updated_at before update on public.section_courses for each row execute function public.set_updated_at();

do $$
declare t text;
begin
  foreach t in array array['departments','academic_terms','programmes','courses','rooms','faculty_profiles','sections','section_courses'] loop
    execute format('alter table public.%I enable row level security',t);
    execute format('revoke all on public.%I from anon, authenticated',t);
    execute format('grant select, insert, update, delete on public.%I to authenticated',t);
    execute format('grant all on public.%I to service_role',t);
    execute format('drop policy if exists tenant_read on public.%I',t);
    execute format(
      'create policy tenant_read on public.%I for select to authenticated using (organization_id = (select public.current_organization_id()) and (select public.is_active_org_member(organization_id)))',
      t
    );
  end loop;
end $$;

-- Master-data writes are limited to the relevant institutional roles.
drop policy if exists department_write on public.departments;
create policy department_write on public.departments for all to authenticated
using (organization_id=(select public.current_organization_id()) and
  (select public.has_org_role(organization_id,array['system_administrator','registrar','head_of_department']::text[])))
with check (organization_id=(select public.current_organization_id()) and
  (select public.has_org_role(organization_id,array['system_administrator','registrar','head_of_department']::text[])));

drop policy if exists academic_term_write on public.academic_terms;
create policy academic_term_write on public.academic_terms for all to authenticated
using (organization_id=(select public.current_organization_id()) and
  (select public.has_org_role(organization_id,array['system_administrator','registrar']::text[])))
with check (organization_id=(select public.current_organization_id()) and
  (select public.has_org_role(organization_id,array['system_administrator','registrar']::text[])));

drop policy if exists programme_write on public.programmes;
create policy programme_write on public.programmes for all to authenticated
using (organization_id=(select public.current_organization_id()) and
  (select public.has_org_role(organization_id,array['system_administrator','registrar','head_of_department']::text[])))
with check (organization_id=(select public.current_organization_id()) and
  (select public.has_org_role(organization_id,array['system_administrator','registrar','head_of_department']::text[])));

drop policy if exists course_write on public.courses;
create policy course_write on public.courses for all to authenticated
using (organization_id=(select public.current_organization_id()) and
  (select public.has_org_role(organization_id,array['system_administrator','registrar','head_of_department']::text[])))
with check (organization_id=(select public.current_organization_id()) and
  (select public.has_org_role(organization_id,array['system_administrator','registrar','head_of_department']::text[])));

drop policy if exists room_write on public.rooms;
create policy room_write on public.rooms for all to authenticated
using (organization_id=(select public.current_organization_id()) and
  (select public.has_org_role(organization_id,array['system_administrator','registrar','campus_administrator','timetable_coordinator']::text[])))
with check (organization_id=(select public.current_organization_id()) and
  (select public.has_org_role(organization_id,array['system_administrator','registrar','campus_administrator','timetable_coordinator']::text[])));

drop policy if exists faculty_write on public.faculty_profiles;
create policy faculty_write on public.faculty_profiles for all to authenticated
using (organization_id=(select public.current_organization_id()) and
  (select public.has_org_role(organization_id,array['system_administrator','registrar','head_of_department']::text[])))
with check (organization_id=(select public.current_organization_id()) and
  (select public.has_org_role(organization_id,array['system_administrator','registrar','head_of_department']::text[])));

drop policy if exists section_write on public.sections;
create policy section_write on public.sections for all to authenticated
using (organization_id=(select public.current_organization_id()) and
  (select public.has_org_role(organization_id,array['system_administrator','registrar','timetable_coordinator']::text[])))
with check (organization_id=(select public.current_organization_id()) and
  (select public.has_org_role(organization_id,array['system_administrator','registrar','timetable_coordinator']::text[])));

drop policy if exists section_course_write on public.section_courses;
create policy section_course_write on public.section_courses for all to authenticated
using (organization_id=(select public.current_organization_id()) and
  (select public.has_org_role(organization_id,array['system_administrator','registrar','timetable_coordinator','head_of_department']::text[])))
with check (organization_id=(select public.current_organization_id()) and
  (select public.has_org_role(organization_id,array['system_administrator','registrar','timetable_coordinator','head_of_department']::text[])));

comment on table public.departments is 'Tenant-scoped academic departments.';
comment on table public.academic_terms is 'Academic sessions/terms with validated date ranges.';
comment on table public.programmes is 'Institution programmes and admission eligibility thresholds.';
comment on table public.courses is 'Course catalogue with credit and weekly teaching-hour metadata.';
comment on table public.rooms is 'Teaching spaces with capacity, type and equipment.';
comment on table public.faculty_profiles is 'Faculty metadata linked to an active tenant membership.';
comment on table public.sections is 'Cohorts for a programme and academic term with a seat capacity.';
comment on table public.section_courses is 'Course and faculty assignments for a section; feeds workload and timetable planning.';
