-- Synthetic database for concurrent capacity tests only.
create role anon nologin;
create role authenticated nologin;
create schema pilotoki_private;
create type public.tournament_team_status as enum ('pending','accepted','rejected','withdrawn');
create table public.tournament_series (
 id uuid primary key, tournament_id uuid not null, capacity integer not null,
 enabled boolean not null default true, unique(id,tournament_id)
);
create table public.tournament_teams (
 id uuid primary key default gen_random_uuid(), tournament_id uuid not null,
 series_id uuid not null, submitted_by uuid, status public.tournament_team_status not null,
 foreign key(series_id,tournament_id) references public.tournament_series(id,tournament_id)
);
create unique index tournament_team_submitter_active_unique on public.tournament_teams(tournament_id,submitted_by)
where submitted_by is not null and status in ('pending','accepted');
create function public.tournament_series_reserved_count(target_series_id uuid, excluded_team_id uuid)
returns integer language sql stable security definer set search_path='' as $$
 select count(*)::integer from public.tournament_teams t
 where t.series_id=target_series_id and t.status in ('pending','accepted')
 and (excluded_team_id is null or t.id<>excluded_team_id)
$$;
insert into public.tournament_series(id,tournament_id,capacity)
select ('00000000-0000-0000-0000-'||lpad(i::text,12,'0'))::uuid,
 ('10000000-0000-0000-0000-'||lpad((case when i=2 then 2 else 1 end)::text,12,'0'))::uuid, 1
from generate_series(1,3) i;
