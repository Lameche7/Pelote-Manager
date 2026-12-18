-- Only for the disposable CI database. No real API key, account or data.
do $$ begin
  if current_database() <> 'volunteer_scenario'
    or not exists(select 1 from public.profiles where email='scenario-76@test.local')
    or (select count(*) from public.referee_slot_assignments)<>324 then
    raise exception 'REST fixture requires the completed disposable 324-match scenario';
  end if;
end $$;

-- PostgREST on PostgreSQL 17 uses a JSON request.jwt.claims setting.
-- Keep the direct-SQL test fallback and reproduce the Supabase auth.uid contract.
create or replace function auth.uid() returns uuid language sql stable set search_path='' as $$
  select coalesce(
    nullif(current_setting('request.jwt.claim.sub',true),''),
    nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'
  )::uuid
$$;
create role volunteer_rest_authenticator login noinherit password :'rest_password';
grant authenticated,anon to volunteer_rest_authenticator;
alter role volunteer_rest_authenticator set statement_timeout='8s';
alter role authenticated set statement_timeout='8s';
alter role anon set statement_timeout='3s';
