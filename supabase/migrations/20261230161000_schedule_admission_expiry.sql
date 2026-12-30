-- Enable the Supabase PostgreSQL cron extension and run bounded cleanup every five minutes.
create extension if not exists pg_cron;
select cron.schedule('campus-admission-expiry','*/5 * * * *','select public.expire_admission_offers_worker()');
