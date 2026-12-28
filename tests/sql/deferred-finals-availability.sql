-- Isolated PostgreSQL fixture. No production data.
create role anon;
create role authenticated;
create schema auth;
create schema pilotoki_private;
create function public.fi(text) returns uuid language sql immutable as $$select md5($1)::uuid$$;
create function auth.uid() returns uuid language sql stable as $$
  select nullif(current_setting('fixture.uid',true),'')::uuid
$$;
create type public.tournament_status as enum ('preparation','configuration','registrations_open','registrations_closed','pools_generated','pools_validated','planning_generated','planning_published','in_progress','completed','archived','cancelled');
create table public.tournaments(
  id uuid primary key, club_id uuid, status public.tournament_status,
  minimum_availability_slots int, minimum_weekend_availability_slots int,
  minimum_finals_availability_slots int, finals_starts_on date, finals_ends_on date,
  registration_fee_cents int default 0, updated_by uuid, updated_at timestamptz,
  finals_auto_advance_enabled boolean default true
);
create table public.tournament_series(id uuid primary key, name text, display_order int);
create table public.tournament_teams(
  id uuid primary key, tournament_id uuid, series_id uuid, status text,
  submitted_by uuid, partner_profile_id uuid, registered_at timestamptz default now()
);
create table public.tournament_team_players(team_id uuid, member_id uuid, role text, nickname text);
create table public.tournament_team_availability_slots(
  team_id uuid, tournament_id uuid, play_date date, starts_at time, ends_at time,
  unique(team_id,play_date,starts_at,ends_at)
);
create table public.tournament_play_windows(id uuid);
create table public.tournament_audit_log(
  tournament_id uuid, action text, before_status public.tournament_status,
  after_status public.tournament_status, payload jsonb, created_by uuid
);
create table public.tournament_matches(
  id uuid, tournament_id uuid, series_id uuid, phase text, team_a_id uuid, team_b_id uuid,
  final_round_number int, display_order int, final_round text
);
create table public.tournament_match_planning(match_id uuid, source text);
create table public.tournament_final_planning_nodes(
  tournament_id uuid, series_id uuid, round_number int, display_order int,
  round text, source text, play_date date, starts_at time, resource_id uuid
);
create function public.tournament_final_plan_is_confirmed_manual(uuid) returns boolean language sql as $$select false$$;
create table public.tournament_match_events(match_id uuid, event_id uuid);
create table public.events(id uuid, publication_status text);
create table public.tournament_match_results(match_id uuid,status text);
create table public.fixture_slots(tournament_id uuid, play_date date, starts_at time, ends_at time, phase text);
create table public.fixture_busy(play_date date);
create function public.tournament_generated_slots(uuid)
returns table(play_date date,starts_at time,ends_at time,phase text)
language sql stable as $$select play_date,starts_at,ends_at,phase from public.fixture_slots where tournament_id=$1$$;
create function pilotoki_private.require_shared_tournament_module(uuid,text) returns void language plpgsql as $$begin end;$$;
create function public.tournament_profile_is_linked_to_team(uuid,uuid) returns boolean language sql stable as $$
  select exists (select 1 from public.tournament_teams where id=$1 and $2 in (submitted_by,partner_profile_id))
$$;
create function public.tournament_team_public_label(uuid) returns text language sql stable as $$select 'Fixture'::text$$;
create function public.tournament_team_busy_dates_for_team(uuid,uuid) returns table(play_date date) language sql stable as $$ select play_date from public.fixture_busy $$;
create function public.tournament_registration_busy_dates(uuid,uuid) returns table(play_date date) language sql stable as $$ select play_date from public.fixture_busy $$;
create function public.admin_update_tournament(uuid,jsonb) returns void language plpgsql as $$begin end;$$;
create function public.save_my_tournament_registration(uuid,jsonb) returns uuid language plpgsql as $$
declare chosen uuid := coalesce(nullif($2->>'fixture_team','')::uuid,gen_random_uuid());
begin
  insert into public.tournament_teams(id,tournament_id,series_id,status,submitted_by,partner_profile_id)
  values(chosen,$1,($2->>'series_id')::uuid,'accepted',auth.uid(),public.fi('partner'))
  on conflict(id) do nothing;
  return chosen;
end;
$$;
create function public.fixture_trigger() returns trigger language plpgsql as $$begin return null; end;$$;
create trigger tournament_team_availability_finals_minimum_guard after insert on public.tournament_team_availability_slots for each row execute function public.fixture_trigger();
create trigger tournament_team_status_finals_minimum_guard after insert on public.tournament_teams for each row execute function public.fixture_trigger();
create trigger tournament_finals_minimum_guard after insert on public.tournaments for each row execute function public.fixture_trigger();
create trigger tournament_play_windows_finals_minimum_guard after insert on public.tournament_play_windows for each row execute function public.fixture_trigger();

CREATE OR REPLACE FUNCTION public.tournament_team_finals_availability_is_valid(target_team_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  target_team public.tournament_teams;
  target_tournament public.tournaments;
  selected_finals_count integer := 0;
begin
  select team.*
  into target_team
  from public.tournament_teams as team
  where team.id = target_team_id;

  if target_team.id is null
    or target_team.status not in ('pending', 'accepted') then
    return true;
  end if;

  select tournament.*
  into target_tournament
  from public.tournaments as tournament
  where tournament.id = target_team.tournament_id;

  if target_tournament.id is null
    or target_tournament.finals_starts_on is null
    or target_tournament.finals_ends_on is null then
    return true;
  end if;

  select count(*)::integer
  into selected_finals_count
  from public.tournament_team_availability_slots as availability
  join public.tournament_generated_slots(target_tournament.id) as generated
    on generated.play_date = availability.play_date
   and generated.starts_at = availability.starts_at
   and generated.ends_at = availability.ends_at
  where availability.team_id = target_team.id
    and availability.tournament_id = target_tournament.id
    and generated.phase = 'finals';

  return selected_finals_count >= target_tournament.minimum_finals_availability_slots;
end;
$function$
;

-- Remaining planning functions have production dependencies not reproduced here.
set check_function_bodies=off;
\ir ../../supabase/migrations/20261228120000_defer_finals_availability.sql
set check_function_bodies=on;
create function public.save_my_tournament_registration_v3(uuid,jsonb) returns uuid language sql as $$ select public.save_my_tournament_registration_v2($1,$2) $$;

insert into public.tournaments(id,club_id,status,minimum_availability_slots,minimum_weekend_availability_slots,minimum_finals_availability_slots,finals_starts_on,finals_ends_on)
values(public.fi('t'),public.fi('club'),'registrations_open',2,1,2,'2030-02-05','2030-02-07');
insert into public.tournament_series values(public.fi('s1'),'Série 1',1),(public.fi('s2'),'Série 2',2);
insert into public.fixture_slots
select public.fi('t'),d::date,'18:00'::time,'19:00'::time,phase
from (values ('2030-01-05','pools'),('2030-01-07','pools'),('2030-01-08','pools'),('2030-02-05','finals'),('2030-02-06','finals'),('2030-02-07','finals')) v(d,phase);
select set_config('fixture.uid',public.fi('player')::text,false);
create function public.fixture_selection(variadic days text[]) returns jsonb language sql as $$
  select coalesce(jsonb_agg(jsonb_build_object('date',d,'starts_at','18:00','ends_at','19:00')),'[]'::jsonb) from unnest(days) d
$$;
create function public.fixture_payload(team text, series text, slots jsonb) returns jsonb language sql as $$
  select jsonb_build_object('fixture_team',public.fi(team),'series_id',public.fi(series),'availability_slots',slots)
$$;
insert into public.tournament_teams(id,tournament_id,series_id,status,submitted_by,partner_profile_id)
values(public.fi('old'),public.fi('t'),public.fi('s1'),'accepted',public.fi('player'),public.fi('partner'));
insert into public.tournament_team_availability_slots
select public.fi('old'),tournament_id,play_date,starts_at,ends_at from public.fixture_slots where play_date in ('2030-01-05','2030-01-07','2030-02-05','2030-02-06');

do $$
declare t uuid := public.fi('t'); n uuid := public.fi('new'); old uuid := public.fi('old');
begin
  perform public.save_my_tournament_registration_v5(t,public.fixture_payload('new','s2',public.fixture_selection('2030-01-05','2030-01-07')));
  if (select count(*) from public.tournament_team_availability_slots where team_id=n)<>2 or public.tournament_team_finals_availability_is_valid(n) then
    raise exception 'New team must retain pool slots only and not be finals-ready';
  end if;
  begin
    perform public.save_my_tournament_registration_v4(t,public.fixture_payload('new','s2',public.fixture_selection('2030-01-07')));
    raise exception 'Expected pool minimum guard';
  exception when sqlstate '22023' then
    if sqlerrm<>'Tournament availability minimum not reached' then raise; end if;
  end;
  begin
    perform public.save_my_tournament_registration_v4(t,public.fixture_payload('new','s2',public.fixture_selection('2030-01-07','2030-01-08')));
    raise exception 'Expected weekend guard';
  exception when sqlstate '22023' then
    if sqlerrm<>'Tournament weekend availability minimum not reached' then raise; end if;
  end;

  insert into public.fixture_busy values('2030-02-05');
  perform public.save_my_tournament_registration_v4(t,public.fixture_payload('old','s1',public.fixture_selection('2030-01-05','2030-01-08')));
  if not public.tournament_team_finals_availability_is_valid(old)
    or (select count(*) from public.tournament_team_availability_slots where team_id=old and play_date >= '2030-02-05')<>2 then
    raise exception 'Existing finals lost by editing registration';
  end if;
  delete from public.fixture_busy;

  perform public.update_my_tournament_team_finals_availability(t,n,public.fixture_selection('2030-02-05'));
  insert into public.tournament_matches(id,tournament_id,series_id,phase,team_a_id,team_b_id,final_round_number,display_order,final_round)
  values(public.fi('draftmatch'),t,public.fi('s2'),'finals',n,old,1,1,'quarterfinal');
  if public.auto_assign_ready_tournament_final_slots(t,public.fi('s2'))<>0 then
    raise exception 'Incomplete availability must not feed automatic placement';
  end if;
  if public.tournament_team_finals_availability_is_valid(n)
    or not exists(select 1 from jsonb_array_elements(public.get_my_tournament_finals_availabilities(t)) j where (j->>'team_id')::uuid=n and j->>'minimum_reached'='false' and j->>'locked'='false') then
    raise exception 'Partial draft not exposed as incomplete';
  end if;
  perform set_config('fixture.uid',public.fi('partner')::text,true);
  perform public.update_my_tournament_team_finals_availability(t,n,public.fixture_selection('2030-02-05','2030-02-06'));
  if not public.tournament_team_finals_availability_is_valid(n) then raise exception 'Partner cannot validate'; end if;
  begin
    perform public.update_my_tournament_team_finals_availability(t,n,public.fixture_selection('2030-02-05','2030-02-05'));
    raise exception 'Expected duplicate rejection';
  exception when sqlstate '22023' then
    if sqlerrm<>'Duplicate tournament availability slots' then raise; end if;
  end;
  begin
    perform public.update_my_tournament_team_finals_availability(t,n,public.fixture_selection('2030-01-05'));
    raise exception 'Expected non-finals rejection';
  exception when sqlstate '22023' then
    if sqlerrm<>'Tournament availability slots are invalid' then raise; end if;
  end;
  insert into public.fixture_busy values('2030-02-07');
  begin
    perform public.update_my_tournament_team_finals_availability(t,n,public.fixture_selection('2030-02-07'));
    raise exception 'Expected busy date rejection';
  exception when sqlstate '22023' then
    if sqlerrm<>'Tournament cross-event busy date' then raise; end if;
  end;
  delete from public.fixture_busy;
  perform set_config('fixture.uid',public.fi('unlinked')::text,true);
  begin
    perform public.update_my_tournament_team_finals_availability(t,n,public.fixture_selection('2030-02-06'));
    raise exception 'Expected access rejection';
  exception when insufficient_privilege then null;
  end;
  perform set_config('fixture.uid',public.fi('player')::text,true);
  perform public.admin_update_tournament_with_finals_minimum(t,'{"minimum_finals_availability_slots":3}'::jsonb);
  if public.tournament_team_finals_availability_is_valid(n) then raise exception 'Minimum not updated'; end if;
  insert into public.tournament_matches(id,tournament_id,series_id,phase) values(public.fi('match'),t,public.fi('s1'),'finals');
  insert into public.events values(public.fi('event'),'published');
  insert into public.tournament_match_events values(public.fi('match'),public.fi('event'));
  begin
    perform public.update_my_tournament_team_finals_availability(t,old,public.fixture_selection('2030-02-05'));
    raise exception 'Expected publication lock';
  exception when sqlstate 'P0001' then
    if sqlerrm<>'Tournament finals availability is locked' then raise; end if;
  end;
  update public.tournament_teams set submitted_by=public.fi('legacy-player') where id=old;
  perform set_config('fixture.uid',public.fi('legacy-player')::text,true);
  begin
    perform public.update_my_tournament_finals_availability(t,public.fixture_selection('2030-02-05'));
    raise exception 'Expected legacy publication lock';
  exception when sqlstate 'P0001' then
    if sqlerrm<>'Tournament finals availability is locked' then raise; end if;
  end;
  perform set_config('fixture.uid',public.fi('player')::text,true);
  perform public.update_my_tournament_team_finals_availability(t,n,public.fixture_selection('2030-02-05','2030-02-06','2030-02-07'));
  if not public.tournament_team_finals_availability_is_valid(n) then raise exception 'Other series not editable'; end if;
  if (select count(*) from public.tournament_team_availability_slots where team_id=n and play_date < '2030-02-01')<>2 then raise exception 'Pool slots lost during finals edit'; end if;
end;
$$;
