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
 ('40000000-0000-4000-8000-000000000005',null,null,'Jean','Dupré','unrelated@example.test');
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

do $$ begin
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
  if public.search_tournament_partner_candidates(tournament_id,'alain') <> '[]'::jsonb
    or public.search_tournament_partner_candidates('50000000-0000-4000-8000-000000000002','dupre') <> '[]'::jsonb
    or public.search_tournament_partner_candidates('50000000-0000-4000-8000-000000000003','dupre') <> '[]'::jsonb
  then raise exception 'Self, internal or closed tournament restriction failed'; end if;
  perform set_config('fixture.access_denied','yes',true);
  begin
    perform public.search_tournament_partner_candidates(tournament_id,'dupre');
    raise exception 'Registration access code bypassed';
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
