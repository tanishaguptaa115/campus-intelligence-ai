-- P0 academic master-data catalog verification. Run after the migration.
-- Returns one row per table with RLS and policy counts; all must be RLS=true and policies >= 2.
select
  c.relname as table_name,
  c.relrowsecurity as rls_enabled,
  (select count(*) from pg_policies p
   where p.schemaname='public' and p.tablename=c.relname) as policy_count
from pg_class c
join pg_namespace n on n.oid=c.relnamespace
where n.nspname='public'
  and c.relkind='r'
  and c.relname in (
    'departments','academic_terms','programmes','courses',
    'rooms','faculty_profiles','sections','section_courses'
  )
order by c.relname;

-- Cross-tenant relationship integrity is enforced by composite foreign keys.
select
  conrelid::regclass::text as table_name,
  conname as constraint_name,
  confrelid::regclass::text as referenced_table
from pg_constraint
where connamespace='public'::regnamespace
  and contype='f'
  and conname like '%same_org_fk'
order by conrelid::regclass::text, conname;
