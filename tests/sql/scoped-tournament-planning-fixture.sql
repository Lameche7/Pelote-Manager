-- Ephemeral CI only: extend the existing empty slot-source fixtures for planning tests.
alter table public.tournament_matches
  add column pool_id uuid references public.tournament_pools(id),
  add column series_id uuid references public.tournament_series(id),
  add column team_a_id uuid references public.tournament_teams(id),
  add column team_b_id uuid references public.tournament_teams(id),
  add column display_order integer not null default 0,
  add column status text not null default 'to_schedule',
  add column updated_at timestamptz not null default now(),
  alter column phase set default 'pools',
  add unique(pool_id,team_a_id,team_b_id),
  add unique(pool_id,display_order);
alter table public.tournament_match_planning
  add column tournament_id uuid references public.tournaments(id),
  add column resource_id uuid references public.reservable_resources(id),
  add column source text not null default 'generated',
  add column updated_at timestamptz not null default now(),
  add primary key(match_id),
  add unique(tournament_id,resource_id,play_date,starts_at);
alter table public.tournament_series add column if not exists color text not null default '#2563EB';
create table public.events (
  id uuid primary key default gen_random_uuid(),
  club_id uuid not null references public.clubs(id),
  color text,
  updated_by uuid,
  updated_at timestamptz
);
create table public.tournament_match_events (
  match_id uuid not null references public.tournament_matches(id),
  event_id uuid not null references public.events(id)
);

-- Minimal reservation projection used by the read-only finals laboratory.
-- This fixture exists only in the ephemeral PostgreSQL CI database.
create table public.reservations (
  id uuid primary key default gen_random_uuid(),
  resource_id uuid not null references public.reservable_resources(id),
  status text not null,
  starts_at timestamptz not null,
  ends_at timestamptz not null
);

-- This isolated schema does not install subscription entitlements. Planning
-- module access is enabled for these fixtures; the real migration retains
-- its independent club/lease authorization checks.
do $fixture$ begin
  if to_regprocedure('pilotoki_private.require_shared_tournament_module(uuid,text)') is null then
    execute 'create function pilotoki_private.require_shared_tournament_module(uuid,text) returns void language plpgsql as $body$ begin return; end; $body$';
  end if;
end $fixture$;


-- Align the ephemeral player projection with the deployed workspace schema.
alter table public.tournament_team_players add column if not exists nickname text;

-- Minimal projections for the planning-unlock safety checks (ephemeral only).
create table if not exists public.tournament_match_results (match_id uuid references public.tournament_matches(id));
create table if not exists public.tournament_match_reminder_events (match_id uuid references public.tournament_matches(id));
create table if not exists public.tournament_match_reminder_history (match_id uuid references public.tournament_matches(id));

-- Minimal final bracket node projection for series deadline guards.
create table if not exists public.tournament_final_planning_nodes (
 tournament_id uuid, series_id uuid, resource_id uuid, play_date date, starts_at time, ends_at time
);

-- Emulate the production resource timezone used for absolute player rest.
alter table public.reservable_resources add column if not exists timezone text not null default 'Europe/Paris';
