begin;

select plan(8);

select has_table('public', 'organizations');
select has_table('public', 'user_profiles');
select has_table('public', 'organization_memberships');
select has_table('public', 'audit_events');

select ok(
  (select relrowsecurity from pg_class where oid = 'public.organizations'::regclass),
  'organizations has row level security enabled'
);
select ok(
  (select relrowsecurity from pg_class where oid = 'public.user_profiles'::regclass),
  'user_profiles has row level security enabled'
);
select ok(
  (select relrowsecurity from pg_class where oid = 'public.organization_memberships'::regclass),
  'organization_memberships has row level security enabled'
);
select ok(
  (select relrowsecurity from pg_class where oid = 'public.audit_events'::regclass),
  'audit_events has row level security enabled'
);

select * from finish();
rollback;
