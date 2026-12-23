-- Isolated PostgreSQL contract fixture for the registration identity extension.
-- The existing v4 registration is stubbed here; its own existing tests remain.
create role anon;
create role authenticated;
create schema auth;
create schema pilotoki_private;
create schema extensions;
create extension unaccent with schema extensions;
create function auth.uid() returns uuid language sql stable as $$
  select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid
$$;
grant usage on schema auth to authenticated, anon;
create table auth.users(id uuid primary key, email text, email_confirmed_at timestamptz);
create table public.clubs(id uuid primary key, name text);
create table public.club_members(
  id uuid primary key, club_id uuid, first_name text, last_name text, email text,
  phone text, is_active boolean, sport_player_id uuid, updated_at timestamptz default now()
);
create table public.profiles(id uuid primary key, member_id uuid, sport_player_id uuid, first_name text, last_name text, email text);
create table public.tournaments(id uuid primary key, club_id uuid, audience text, starts_on date, ends_on date, is_open boolean);
create table public.tournament_teams(id uuid primary key default gen_random_uuid(), tournament_id uuid, series_id uuid, status text, submitted_by uuid);
create table public.tournament_external_player_identities(
  id uuid primary key default gen_random_uuid(), source text, first_name text, last_name text,
  first_name_normalized text, last_name_normalized text, profile_id uuid,
  member_id uuid, status text, verification_method text, verified_at timestamptz,
  created_at timestamptz default now()
);
create table public.tournament_team_players(
  id uuid primary key default gen_random_uuid(), team_id uuid, tournament_id uuid,
  member_id uuid, external_identity_id uuid, first_name text, last_name text,
  role text, email text, club_name text, display_order int
);
create table public.tournament_matches(id uuid primary key, tournament_id uuid, team_a_id uuid, team_b_id uuid);
create table public.tournament_match_planning(match_id uuid, play_date date);
create table public.tournament_team_availability_slots(team_id uuid, play_date date);

create function public.normalize_member_identity(value text) returns text language sql immutable strict as $$
  select upper(regexp_replace(extensions.unaccent(value), '[[:space:]''’\-]+', '', 'g'))
$$;
create function public.profile_club_member_id(target_profile_id uuid, target_club_id uuid)
returns uuid language sql stable as $$
  select m.id from public.club_members m join public.profiles p
    on (m.id = p.member_id or m.sport_player_id = p.sport_player_id)
  where p.id = target_profile_id and m.club_id = target_club_id and m.is_active limit 1
$$;
create function public.tournament_registration_is_open(target_tournament_id uuid)
returns boolean language sql stable as $$ select coalesce((select t.is_open from public.tournaments t where t.id=target_tournament_id),false) $$;
create function pilotoki_private.tournament_member_is_licensed(member_id uuid, club_id uuid)
returns boolean language sql stable as $$ select exists(select 1 from public.club_members m where m.id=$1 and m.club_id=$2 and m.is_active) $$;
create function pilotoki_private.tournament_visible_to_current_actor(target_id uuid)
returns boolean language sql stable as $$ select exists(select 1 from public.tournaments t where t.id=target_id and (t.audience='external' or public.profile_club_member_id(auth.uid(),t.club_id) is not null)) $$;
create function pilotoki_private.require_tournament_registration_access(target_tournament_id uuid)
returns void language plpgsql as $$ begin
  -- Mirror the production access-code guard: this lock requires a read-write RPC.
  perform 1 from public.tournaments where id=target_tournament_id for share;
  if current_setting('fixture.access_denied',true)='yes' then raise exception 'Access code required' using errcode='42501'; end if;
end $$;
create function public.tournament_profile_is_linked_to_team(target_team_id uuid,target_profile_id uuid)
returns boolean language sql stable as $$
  select exists(
    select 1 from public.tournament_teams t
    left join public.tournament_team_players tp on tp.team_id=t.id
    left join public.tournament_external_player_identities ext on ext.id=tp.external_identity_id
    where t.id=target_team_id and (t.submitted_by=target_profile_id or ext.profile_id=target_profile_id)
  )
$$;
create function public.tournament_registration_busy_dates(target_tournament_id uuid, target_partner_member_id uuid)
returns table(play_date date) language sql stable as $$ select null::date where false $$;
create function public.save_my_tournament_registration_v4(target_tournament_id uuid,payload jsonb)
returns uuid language plpgsql as $$
declare tid uuid;
begin
  insert into public.tournament_teams(tournament_id,series_id,status,submitted_by)
    values(target_tournament_id,(payload->>'series_id')::uuid,'accepted',auth.uid()) returning id into tid;
  insert into public.tournament_team_players(team_id,tournament_id,member_id,first_name,last_name,role,email,club_name,display_order)
    values(tid,target_tournament_id,null,'Alain','Auteur',payload->>'submitter_role','actor@example.test','Lourdes',0),
      (tid,target_tournament_id,null,payload->>'partner_first_name',payload->>'partner_last_name',
        case when payload->>'submitter_role'='front' then 'back' else 'front' end,
        payload->>'partner_email',payload->>'partner_club_name',1);
  insert into public.tournament_team_availability_slots(team_id,play_date)
    select tid,(s->>'date')::date from jsonb_array_elements(coalesce(payload->'availability_slots','[]'::jsonb)) s;
  return tid;
end $$;
create function public.get_my_tournament_registration_v3(target_tournament_id uuid)
returns jsonb language plpgsql as $$
declare tid uuid;
begin
  select t.id into tid from public.tournament_teams t where t.tournament_id=target_tournament_id and t.submitted_by=auth.uid() limit 1;
  if tid is null then return null; end if;
  return jsonb_build_object('id',tid,'players',public.tournament_players_with_clubs(tid,(
    select jsonb_agg(jsonb_build_object('first_name',p.first_name,'last_name',p.last_name,'role',p.role) order by p.display_order)
    from public.tournament_team_players p where p.team_id=tid
  )));
end $$;

insert into public.clubs values ('10000000-0000-4000-8000-000000000001','Lourdes'),('10000000-0000-4000-8000-000000000002','Morlaàs');
insert into public.club_members(id,club_id,first_name,last_name,email,phone,is_active,sport_player_id) values
 ('20000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001','Alain','Auteur','actor@example.test','0600000001',true,'30000000-0000-4000-8000-000000000001'),
 ('20000000-0000-4000-8000-000000000002','10000000-0000-4000-8000-000000000001','Élodie','D’Arc','local@example.test','0600000002',true,'30000000-0000-4000-8000-000000000002'),
 ('20000000-0000-4000-8000-000000000003','10000000-0000-4000-8000-000000000002','Jean','Dupré','network@example.test','0600000003',true,'30000000-0000-4000-8000-000000000003'),
 ('20000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000002','Jean','Dupré','unconfirmed@example.test','0600000004',true,'30000000-0000-4000-8000-000000000004');
insert into public.profiles values
 ('40000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','Alain','Auteur','actor@example.test'),
 ('40000000-0000-4000-8000-000000000003','20000000-0000-4000-8000-000000000003','30000000-0000-4000-8000-000000000003','Jean','Dupré','network@example.test'),
 ('40000000-0000-4000-8000-000000000004','20000000-0000-4000-8000-000000000004','30000000-0000-4000-8000-000000000004','Jean','Dupré','unconfirmed@example.test'),
 ('40000000-0000-4000-8000-000000000005',null,null,'Camille','Indépendant','unrelated@example.test');
insert into auth.users select id,email,case when id='40000000-0000-4000-8000-000000000004' then null else now() end from public.profiles;
insert into public.tournaments values
 ('50000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001','external','2027-01-01','2027-01-31',true),
 ('50000000-0000-4000-8000-000000000002','10000000-0000-4000-8000-000000000001','internal','2027-01-01','2027-01-31',true),
 ('50000000-0000-4000-8000-000000000003','10000000-0000-4000-8000-000000000001','external','2027-01-01','2027-01-31',false);
insert into public.tournament_teams values ('60000000-0000-4000-8000-000000000001','50000000-0000-4000-8000-000000000003','70000000-0000-4000-8000-000000000001','accepted',null);
insert into public.tournament_team_players(team_id,tournament_id,member_id,first_name,last_name,role,email,club_name,display_order)
  values ('60000000-0000-4000-8000-000000000001','50000000-0000-4000-8000-000000000003','20000000-0000-4000-8000-000000000003','Jean','Dupré','front','network@example.test','Morlaàs',0);
insert into public.tournament_matches values ('80000000-0000-4000-8000-000000000001','50000000-0000-4000-8000-000000000003','60000000-0000-4000-8000-000000000001',null);
insert into public.tournament_match_planning values ('80000000-0000-4000-8000-000000000001','2027-01-15');

\ir ../../supabase/migrations/20261210131500_tournament_registration_identity_display.sql
\ir ../../supabase/migrations/20261223070813_fix_tournament_registration_busy_dates_volatility.sql

do $$ begin
  -- PostgREST opens a read-only transaction for STABLE RPCs, which cannot lock rows.
  if (select provolatile from pg_proc where oid='public.tournament_registration_busy_dates_v2(uuid,uuid,uuid,text)'::regprocedure) <> 'v'
  then raise exception 'Availability RPC must use a read-write transaction'; end if;
  if has_function_privilege('anon','public.tournament_registration_busy_dates_v2(uuid,uuid,uuid,text)','execute')
    or not has_function_privilege('authenticated','public.tournament_registration_busy_dates_v2(uuid,uuid,uuid,text)','execute')
  then raise exception 'Availability RPC privileges changed'; end if;
  if has_function_privilege('anon','public.search_tournament_partner_candidates(uuid,text)','execute')
    or has_function_privilege('authenticated','pilotoki_private.tournament_partner_candidates(uuid)','execute')
    or has_function_privilege('anon','public.save_my_tournament_registration_v5(uuid,jsonb)','execute')
  then raise exception 'Excessive privileges'; end if;
end $$;

set role authenticated;
select set_config('request.jwt.claim.sub','40000000-0000-4000-8000-000000000001',false);
do $$
declare
  tournament_id uuid := '50000000-0000-4000-8000-000000000001';
  candidate jsonb;
  draft jsonb := jsonb_build_object(
    'series_id','70000000-0000-4000-8000-000000000001',
    'submitter_role','front','submitter_nickname','  Le Renard  ',
    'partner_nickname','La Fusée','partner_profile_id','40000000-0000-4000-8000-000000000003',
    'partner_email','network@example.test','partner_first_name','Incorrect','partner_last_name','Incorrect',
    'partner_club_name','Morlaàs','availability_slots','[]'::jsonb
  );
  tid uuid;
  actual jsonb;
begin
  candidate := public.search_tournament_partner_candidates(tournament_id,'darc elo')->0;
  if candidate->>'member_id' is distinct from '20000000-0000-4000-8000-000000000002' then raise exception 'Local accent/surname search failed: %',candidate; end if;
  candidate := public.search_tournament_partner_candidates(tournament_id,'dupre je')->0;
  if candidate->>'profile_id' is distinct from '40000000-0000-4000-8000-000000000003'
    or candidate ? 'email' or candidate ? 'phone' or (candidate->>'has_email')::boolean
    or jsonb_array_length(public.search_tournament_partner_candidates(tournament_id,'dupre je')) <> 1
  then raise exception 'Network search/privacy failed: %',candidate; end if;
  candidate := public.search_tournament_partner_candidates(tournament_id,'indep ca')->0;
  if candidate->>'profile_id' is distinct from '40000000-0000-4000-8000-000000000005'
    or candidate->>'club_name' <> '' or candidate->>'member_id' is not null
  then raise exception 'Confirmed independent account not found: %',candidate; end if;
  if public.search_tournament_partner_candidates(tournament_id,'alain') <> '[]'::jsonb
    or public.search_tournament_partner_candidates('50000000-0000-4000-8000-000000000002','dupre') <> '[]'::jsonb
    or public.search_tournament_partner_candidates('50000000-0000-4000-8000-000000000003','dupre') <> '[]'::jsonb
  then raise exception 'Self, internal or closed tournament restriction failed'; end if;
  perform set_config('fixture.access_denied','yes',true);
  begin
    perform public.search_tournament_partner_candidates(tournament_id,'dupre');
    raise exception 'Registration access code bypassed';
  exception when insufficient_privilege then null; end;
  begin
    perform public.tournament_registration_busy_dates_v2(tournament_id,null,'40000000-0000-4000-8000-000000000003','network@example.test');
    raise exception 'Protected busy dates disclosed';
  exception when insufficient_privilege then null; end;
  begin
    perform public.save_my_tournament_registration_v5(tournament_id,draft);
    raise exception 'Protected registration accepted';
  exception when insufficient_privilege then null; end;
  perform set_config('fixture.access_denied','no',true);
  if exists(select 1 from public.tournament_registration_busy_dates_v2(tournament_id,null,'40000000-0000-4000-8000-000000000003','wrong@example.test'))
    or not exists(select 1 from public.tournament_registration_busy_dates_v2(tournament_id,null,'40000000-0000-4000-8000-000000000003','network@example.test') where play_date='2027-01-15')
  then raise exception 'Network conflict not protected or missing'; end if;
  begin
    perform public.save_my_tournament_registration_v5(tournament_id,draft || jsonb_build_object('partner_email','wrong@example.test'));
    raise exception 'Incorrect email was accepted';
  exception when invalid_parameter_value then null; end;
  begin
    perform public.save_my_tournament_registration_v5(tournament_id,draft || jsonb_build_object('submitter_nickname',repeat('x',41)));
    raise exception 'Oversized alias accepted';
  exception when invalid_parameter_value then null; end;
  begin
    perform public.save_my_tournament_registration_v5(tournament_id,draft || jsonb_build_object('availability_slots',jsonb_build_array(jsonb_build_object('date','2027-01-15'))));
    raise exception 'Conflicting date accepted';
  exception when invalid_parameter_value then null; end;
  tid := public.save_my_tournament_registration_v5(tournament_id,draft);
  if public.tournament_team_public_label(tid) <> 'Le Renard / La Fusée' then raise exception 'Alias not displayed'; end if;
  actual := public.get_my_tournament_registration_v4(tournament_id);
  if actual#>>'{players,1,first_name}' <> 'Jean' or actual#>>'{players,1,last_name}' <> 'Dupré'
    or actual#>>'{players,1,nickname}' <> 'La Fusée'
    or actual#>>'{players,1,profile_id}' <> '40000000-0000-4000-8000-000000000003'
  then raise exception 'True identity/alias/account separation failed: %',actual; end if;
end $$;
reset role;

-- Exercise the actual final-stage edit RPC, using independent fixtures.
alter table public.tournaments add column status text not null default 'in_progress';
alter table public.tournaments add column finals_starts_on date;
alter table public.tournaments add column finals_ends_on date;
alter table public.tournaments add column minimum_finals_availability_slots integer not null default 2;
alter table public.tournament_teams add column registered_at timestamptz not null default now();
alter table public.tournament_team_availability_slots add column tournament_id uuid;
alter table public.tournament_team_availability_slots add column starts_at time;
alter table public.tournament_team_availability_slots add column ends_at time;
alter table public.tournament_team_availability_slots
  add unique(team_id,play_date,starts_at,ends_at);
create table public.tournament_audit_log(tournament_id uuid,action text,payload jsonb,created_by uuid);
create table public.fixture_slots(tournament_id uuid,phase text,play_date date,starts_at time,ends_at time);
create function public.tournament_generated_slots(target_tournament_id uuid)
returns table(phase text,play_date date,starts_at time,ends_at time) language sql stable as $$
  select s.phase,s.play_date,s.starts_at,s.ends_at from public.fixture_slots s where s.tournament_id=target_tournament_id
$$;
create function public.tournament_team_busy_dates_for_team(target_tournament_id uuid,target_team_id uuid)
returns table(play_date date,source_title text) language sql stable as $$
  select '2027-01-15'::date,'Autre tournoi'::text
$$;
create function public.assert_tournament_team_finals_availability(target_team_id uuid)
returns void language plpgsql stable as $$
begin
  if (select count(*) from public.tournament_team_availability_slots a
      join public.fixture_slots s on s.tournament_id=a.tournament_id
        and s.play_date=a.play_date and s.starts_at=a.starts_at and s.ends_at=a.ends_at
      where a.team_id=target_team_id and s.phase='finals') < 2
  then raise exception 'Minimum not reached' using errcode='22023'; end if;
end $$;
update public.tournaments set finals_starts_on='2027-01-10',finals_ends_on='2027-01-31',
  is_open=false where id='50000000-0000-4000-8000-000000000001';
insert into public.fixture_slots values
  ('50000000-0000-4000-8000-000000000001','pools','2027-01-09','18:00','19:00'),
  ('50000000-0000-4000-8000-000000000001','finals','2027-01-12','18:00','19:00'),
  ('50000000-0000-4000-8000-000000000001','finals','2027-01-13','18:00','19:00'),
  ('50000000-0000-4000-8000-000000000001','finals','2027-01-14','18:00','19:00'),
  ('50000000-0000-4000-8000-000000000001','finals','2027-01-15','18:00','19:00');
insert into public.tournament_team_availability_slots(team_id,tournament_id,play_date,starts_at,ends_at)
  select t.id,t.tournament_id,'2027-01-09','18:00','19:00' from public.tournament_teams t
  where t.tournament_id='50000000-0000-4000-8000-000000000001';
create function public.fixture_team_id() returns uuid language sql stable security definer set search_path='' as $$
  select t.id from public.tournament_teams t where t.tournament_id='50000000-0000-4000-8000-000000000001' and t.submitted_by='40000000-0000-4000-8000-000000000001'
$$;
\ir ../../supabase/migrations/20261210132500_tournament_finals_availability_edit_guard.sql

set role authenticated;
select set_config('request.jwt.claim.sub','40000000-0000-4000-8000-000000000003',false);
do $$
declare
  tid uuid := public.fixture_team_id();
  tournament_id uuid := '50000000-0000-4000-8000-000000000001';
  a jsonb := '{"date":"2027-01-12","starts_at":"18:00","ends_at":"19:00"}';
  b jsonb := '{"date":"2027-01-13","starts_at":"18:00","ends_at":"19:00"}';
  c jsonb := '{"date":"2027-01-14","starts_at":"18:00","ends_at":"19:00"}';
  duplicate jsonb := '{"date":"2027-01-12","starts_at":"18:00:00","ends_at":"19:00:00"}';
  busy jsonb := '{"date":"2027-01-15","starts_at":"18:00","ends_at":"19:00"}';
  pool jsonb := '{"date":"2027-01-09","starts_at":"18:00","ends_at":"19:00"}';
begin
  -- A linked partner can edit during finals, exactly at the minimum.
  perform public.update_my_tournament_team_finals_availability(tournament_id,tid,jsonb_build_array(a,b));
  begin
    perform public.update_my_tournament_team_finals_availability(tournament_id,tid,jsonb_build_array(a));
    raise exception 'Below minimum accepted';
  exception when invalid_parameter_value then null; end;
  begin
    perform public.update_my_tournament_team_finals_availability(tournament_id,tid,jsonb_build_array(a,duplicate,b));
    raise exception 'Equivalent typed slot duplicated';
  exception when invalid_parameter_value then null; end;
  begin
    perform public.update_my_tournament_team_finals_availability(tournament_id,tid,jsonb_build_array(a,b,busy));
    raise exception 'Conflict accepted';
  exception when invalid_parameter_value then null; end;
  begin
    perform public.update_my_tournament_team_finals_availability(tournament_id,tid,jsonb_build_array(a,pool));
    raise exception 'Pool slot accepted in finals';
  exception when invalid_parameter_value then null; end;
  perform public.update_my_tournament_team_finals_availability(tournament_id,tid,jsonb_build_array(a,b,c));
end $$;
select set_config('request.jwt.claim.sub','40000000-0000-4000-8000-000000000005',false);
do $$ begin
  begin
    perform public.update_my_tournament_team_finals_availability('50000000-0000-4000-8000-000000000001',public.fixture_team_id(),'[]'::jsonb);
    raise exception 'Unrelated actor accepted';
  exception when insufficient_privilege then null; end;
end $$;
reset role;
do $$ begin
  if (select count(*) from public.tournament_team_availability_slots a where a.team_id=public.fixture_team_id()) <> 4
    or not exists(select 1 from public.tournament_team_availability_slots a where a.team_id=public.fixture_team_id() and a.play_date='2027-01-09')
    or (select count(*) from public.tournament_audit_log) <> 2
  then raise exception 'Pool availability changed or invalid update committed'; end if;
end $$;
update public.tournaments set status='completed' where id='50000000-0000-4000-8000-000000000001';
set role authenticated;
select set_config('request.jwt.claim.sub','40000000-0000-4000-8000-000000000001',false);
do $$ begin
  begin
    perform public.update_my_tournament_team_finals_availability('50000000-0000-4000-8000-000000000001',public.fixture_team_id(),
      '[{"date":"2027-01-12","starts_at":"18:00","ends_at":"19:00"},{"date":"2027-01-13","starts_at":"18:00","ends_at":"19:00"}]'::jsonb);
    raise exception 'Completed tournament accepted';
  exception when invalid_parameter_value then null; end;
end $$;
reset role;

-- Rehearse the full display migration against actual old function definitions.
-- Dependencies unrelated to the executed player save and projection below
-- are intentionally omitted from this isolated test fixture.
create type public.tournament_player_role as enum('front','back');
create type public.tournament_availability_kind as enum('unavailable','preferred','possible');
alter table public.tournament_team_players alter column role type public.tournament_player_role
  using role::public.tournament_player_role;
alter table public.tournament_team_players add column phone text default '';
create table public.tournament_team_availability_rules(
  team_id uuid, tournament_id uuid, kind public.tournament_availability_kind,
  weekday smallint, starts_at time, ends_at time, display_order smallint
);
\ir fixtures/tournament-nickname-baseline-functions.sql
\ir ../../supabase/migrations/20261210132000_tournament_nickname_display_and_finals.sql
set check_function_bodies = on;

do $$
declare
  tid uuid := public.fixture_team_id();
  tournament_id uuid := '50000000-0000-4000-8000-000000000001';
  club_id uuid := '10000000-0000-4000-8000-000000000001';
  partner_link uuid;
  actual_link uuid;
  players jsonb;
  actual jsonb;
begin
  select external_identity_id into partner_link from public.tournament_team_players
    where team_id=tid and role='back';
  if partner_link is null then raise exception 'Fixture missing network link'; end if;
  players := jsonb_build_array(
    jsonb_build_object('role','front','first_name','Alain','last_name','Auteur','email','actor@example.test','phone','0600000001'),
    jsonb_build_object('role','back','first_name','Jean','last_name','Dupré','email','network@example.test','phone','0600000003')
  );
  perform public.save_tournament_team_children(tid,tournament_id,club_id,players,'[]'::jsonb);
  if public.tournament_team_public_label(tid) <> 'Le Renard / La Fusée'
  then raise exception 'Existing nicknames lost on identity-preserving edit'; end if;
  select external_identity_id into actual_link from public.tournament_team_players
    where team_id=tid and role='back';
  if actual_link is distinct from partner_link then raise exception 'Existing account link lost'; end if;
  actual := public.tournament_players_with_clubs(tid,players);
  if actual#>>'{1,nickname}' <> 'La Fusée' or actual#>>'{1,first_name}' <> 'Jean'
  then raise exception 'Display projection corrupts real identity: %',actual; end if;
  -- Replacement by a different person must not inherit the previous player's alias or account.
  players := jsonb_set(players,'{1}',jsonb_build_object('role','back','first_name','Marc','last_name','Nouveau','email','new@example.test','phone','0600000009'));
  perform public.save_tournament_team_children(tid,tournament_id,club_id,players,'[]'::jsonb);
  if public.tournament_team_public_label(tid) <> 'Le Renard / Marc Nouveau'
    or exists(select 1 from public.tournament_team_players where team_id=tid and role='back' and external_identity_id is not null)
  then raise exception 'Previous player nickname or link leaked to replacement'; end if;
end $$;
