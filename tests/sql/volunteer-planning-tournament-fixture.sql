-- Enum values copied from the data-free production catalogue (2026-12-18).
create type public.event_publication_status as enum ('draft','published','archived');
-- The calendar projection shared by published pool and final matches.
create table public.tournament_matches(id uuid primary key,tournament_id uuid not null references public.tournaments(id),phase text not null);
create table public.events(id uuid primary key,club_id uuid not null references public.clubs(id),starts_at timestamptz not null,ends_at timestamptz not null,publication_status public.event_publication_status not null,archived_at timestamptz);
create table public.tournament_match_events(match_id uuid primary key references public.tournament_matches(id),event_id uuid not null references public.events(id));
create table public.reservable_resources(id uuid primary key,club_id uuid not null references public.clubs(id));
create table public.calendar_occupations(id uuid primary key,resource_id uuid not null references public.reservable_resources(id),starts_at timestamptz not null,ends_at timestamptz not null,cancelled_at timestamptz);
create table public.event_resources(event_id uuid not null references public.events(id),resource_id uuid not null references public.reservable_resources(id),calendar_occupation_id uuid references public.calendar_occupations(id));
