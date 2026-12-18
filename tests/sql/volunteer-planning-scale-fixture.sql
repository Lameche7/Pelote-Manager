-- Only for the disposable CI database named volunteer_scenario.
-- 12 evenings, 3 facilities, 9 simultaneous half-hour rounds per evening.
do $$ begin
  if current_database() <> 'volunteer_scenario'
    or not exists(select 1 from public.profiles where email='admin-a@test.local') then
    raise exception 'This fixture requires the disposable volunteer_scenario database';
  end if;
end $$;
begin;
update public.tournaments set starts_on=current_date+4,ends_on=current_date+16
where id='50000000-0000-0000-0000-000000000001';
insert into public.club_role_permissions(role_id,permission_key)
values('10000000-0000-0000-0000-000000000001','championships.manage');
insert into public.reservable_resources(id,club_id,name)
select ('b1000000-0000-0000-0000-'||lpad(i::text,12,'0'))::uuid,
  '00000000-0000-0000-0000-000000000001','Terrain '||i
from generate_series(1,3) i;

-- 72 volunteers with a known sport identity, 3 alternatives, 1 not designated.
insert into public.club_members(id,club_id,sport_player_id)
select id,'00000000-0000-0000-0000-000000000001',id from (
  select ('a1000000-0000-0000-0000-'||lpad(i::text,12,'0'))::uuid id
  from generate_series(1,76) i
) people;
insert into public.profiles(id,email,first_name,last_name,member_id,sport_player_id)
select id,'scenario-'||i||'@test.local','Bénévole','Démo '||i,id,id from (
  select i,('a1000000-0000-0000-0000-'||lpad(i::text,12,'0'))::uuid id
  from generate_series(1,76) i
) people;
insert into auth.users(id,email,email_confirmed_at)
select id,email,now() from public.profiles where email like 'scenario-%@test.local';

create temporary table scenario_calendar on commit drop as
select i, ('b2000000-0000-0000-0000-'||lpad(i::text,12,'0'))::uuid match_id,
  ('b3000000-0000-0000-0000-'||lpad(i::text,12,'0'))::uuid event_id,
  ('b4000000-0000-0000-0000-'||lpad(i::text,12,'0'))::uuid occupation_id,
  ('b1000000-0000-0000-0000-'||lpad(((i-1)%3+1)::text,12,'0'))::uuid resource_id,
  (((current_date+4+(i-1)/27)+time '17:00') at time zone 'Europe/Paris')
    + ((i-1)%27/3)*interval '30 minutes' starts_at
from generate_series(1,324) i;
insert into public.tournament_matches(id,tournament_id,phase)
select match_id,'50000000-0000-0000-0000-000000000001',case when i>297 then 'finals' else 'pools' end
from scenario_calendar;
insert into public.events(id,club_id,starts_at,ends_at,publication_status)
select event_id,'00000000-0000-0000-0000-000000000001',starts_at,starts_at+interval '30 minutes','published'
from scenario_calendar;
insert into public.tournament_match_events(match_id,event_id) select match_id,event_id from scenario_calendar;
insert into public.calendar_occupations(id,resource_id,starts_at,ends_at)
select occupation_id,resource_id,starts_at,starts_at+interval '30 minutes' from scenario_calendar;
insert into public.event_resources(event_id,resource_id,calendar_occupation_id)
select event_id,resource_id,occupation_id from scenario_calendar;
insert into public.fixture_referee_slots(match_id,club_id,resource_id,starts_at,ends_at)
select match_id,'00000000-0000-0000-0000-000000000001',resource_id,starts_at,starts_at+interval '30 minutes'
from scenario_calendar;

-- An explicitly available alternative is playing during the fifth evening.
insert into public.tournament_teams(id,tournament_id,status)
values('b5000000-0000-0000-0000-000000000001','50000000-0000-0000-0000-000000000001','accepted');
insert into public.tournament_team_players(team_id,member_id,email)
values('b5000000-0000-0000-0000-000000000001','a1000000-0000-0000-0000-000000000075','scenario-75@test.local');
update public.tournament_matches set team_a_id='b5000000-0000-0000-0000-000000000001'
where id=(select match_id from scenario_calendar where i=109);
commit;
