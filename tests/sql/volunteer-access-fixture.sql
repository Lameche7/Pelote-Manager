-- Enum values copied from the data-free production catalogue (2026-12-18).
create type public.tournament_status as enum ('preparation','configuration','registrations_open','registrations_closed','pools_generated','pools_validated','planning_generated','planning_published','in_progress','completed','archived','cancelled');
-- Extends network-user-admin-fixture.sql on a disposable database.
alter table public.clubs add column name text;
update public.clubs set name = 'Club ' || right(id::text,1);
create table auth.users (
  id uuid primary key references public.profiles(id),
  email text,
  email_confirmed_at timestamptz
);
insert into auth.users select id,email,now() from public.profiles;
insert into public.profiles(id,email,first_name) values ('20000000-0000-0000-0000-000000000006','outside@test.local','External');
insert into auth.users values ('20000000-0000-0000-0000-000000000006','outside@test.local',now());
create table public.tournaments (
  id uuid primary key,
  club_id uuid not null references public.clubs(id),
  name text not null,
  starts_on date not null,
  ends_on date not null,
  status public.tournament_status not null
);
insert into public.tournaments values
 ('50000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000001','A',current_date,current_date+5,'in_progress'),
 ('50000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000002','B',current_date,current_date+5,'in_progress');
grant usage on schema auth to authenticated;
grant execute on function auth.uid() to authenticated;
