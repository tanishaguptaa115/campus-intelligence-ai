-- Idempotent non-personal catalog only. No auth users, applications, payments or assignments.
do $$
declare org uuid:='11111111-1111-4111-8111-111111111111'; dept uuid:='22222222-2222-4222-8222-222222222222';
begin
 if not exists(select 1 from public.organizations where id=org and name='Aster Demo University') or not exists(select 1 from public.departments where organization_id=org and id=dept) then raise exception 'Expected synthetic demo campus missing';end if;
 insert into public.rooms(organization_id,code,name,capacity,room_type,building,floor_label)
 values(org,'DEMO-LAB2','Demo Lab 2',30,'laboratory','Academic Block','Ground'),(org,'DEMO-LH1','Demo Lecture Hall 1',40,'classroom','Academic Block','First')
 on conflict(organization_id,code) do nothing;
 insert into public.courses(organization_id,department_id,code,name,credits,weekly_hours,requires_lab)
 values(org,dept,'DEMO_DB','Demo Database Theory',3,2,false),(org,dept,'DEMO_DBLAB','Demo Database Laboratory',1,2,true),(org,dept,'DEMO_PY','Demo Python Fundamentals',3,3,false)
 on conflict(organization_id,code) do nothing;
end $$;
