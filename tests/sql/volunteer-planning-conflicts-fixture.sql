-- Enum values copied from the data-free production catalogue (2026-12-18).
create type public.tournament_team_status as enum ('pending','accepted','rejected','withdrawn');
create type public.championship_status as enum ('preparation','active','completed','archived');
create type public.championship_player_link_status as enum ('unlinked','claimed','verified');
create type public.championship_match_status as enum ('to_schedule','scheduled','postponed','played','forfeit','cancelled');
create type public.reservation_status as enum ('draft','pending','confirmed','completed','cancelled','refused','expired','no_show');
-- Additional minimal tables matching the sport scheduling contracts. Do not
-- expose these fixtures or use them against the real project.
alter table public.tournaments add column refereeing_enabled boolean default true;
create table public.tournament_teams(id uuid primary key,tournament_id uuid not null references public.tournaments(id),status public.tournament_team_status not null);
alter table public.tournament_matches add column team_a_id uuid references public.tournament_teams(id),add column team_b_id uuid references public.tournament_teams(id);
create table public.tournament_external_player_identities(id uuid primary key,profile_id uuid references public.profiles(id),status text not null);
create table public.tournament_team_players(id uuid primary key default gen_random_uuid(),team_id uuid not null references public.tournament_teams(id),member_id uuid references public.club_members(id),external_identity_id uuid references public.tournament_external_player_identities(id),email text);
create table public.championships(id uuid primary key,status public.championship_status not null);
create table public.championship_divisions(id uuid primary key,championship_id uuid not null references public.championships(id));
create table public.championship_teams(id uuid primary key);
create table public.championship_players(id uuid primary key,profile_id uuid references public.profiles(id),sport_player_id uuid,link_status public.championship_player_link_status not null);
create table public.championship_team_players(team_id uuid not null references public.championship_teams(id),player_id uuid not null references public.championship_players(id));
create table public.championship_matches(id uuid primary key,division_id uuid not null references public.championship_divisions(id),team1_id uuid references public.championship_teams(id),team2_id uuid references public.championship_teams(id),status public.championship_match_status not null,score_raw text,score_team1 int,score_team2 int);
create table public.reservations(id uuid primary key default gen_random_uuid(),championship_match_id uuid references public.championship_matches(id),resource_id uuid not null references public.reservable_resources(id),starts_at timestamptz not null,ends_at timestamptz not null,status public.reservation_status not null);
create table public.fixture_championship_schedule(match_id uuid primary key references public.championship_matches(id),starts_at timestamptz,ends_at timestamptz,source text);
create function public.championship_match_effective_schedule(target_match_id uuid) returns table(starts_at timestamptz,ends_at timestamptz,venue text,source text) language sql stable set search_path='' as $$ select s.starts_at,s.ends_at,null::text,s.source from public.fixture_championship_schedule s where s.match_id=target_match_id $$;
create table public.referee_slot_assignments(club_id uuid not null references public.clubs(id),resource_id uuid not null references public.reservable_resources(id),starts_at timestamptz not null,ends_at timestamptz not null,referee_profile_id uuid not null references public.profiles(id),primary key(resource_id,starts_at),id uuid not null unique default gen_random_uuid(),assigned_by uuid references public.profiles(id),assigned_at timestamptz not null default now(),updated_at timestamptz not null default now());

-- Additional write-target structure verified in the production catalogue.
alter table public.referee_slot_assignments
  add column legacy_assignment_id uuid unique,
  add column created_at timestamptz not null default now(),
  add constraint referee_slot_valid_interval check(ends_at>starts_at);
alter table public.referee_slot_assignments enable row level security;
