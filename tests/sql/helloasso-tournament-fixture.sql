-- Isolated synthetic tournament records for HelloAsso tests only.
create table public.tournaments (
  id uuid primary key,
  club_id uuid not null references public.clubs(id)
);
create table public.tournament_teams (
  id uuid primary key,
  tournament_id uuid not null references public.tournaments(id),
  submitted_by uuid not null,
  status text not null default 'pending',
  registration_price_cents integer not null
);
grant select,update on public.tournaments,public.tournament_teams to service_role;
