-- Draft only: validate in ephemeral PostgreSQL before deploying.
-- Exclusions affect native slots only; imported and explicitly planned events retain their existing semantics.
create table pilotoki_private.tournament_slot_exclusions (
  tournament_id uuid not null references public.tournaments(id) on delete cascade,
  phase text not null check (phase in ('pools', 'finals')),
  play_date date not null,
  starts_at time not null,
  primary key (tournament_id, phase, play_date, starts_at)
);
alter table pilotoki_private.tournament_slot_exclusions enable row level security;
revoke all on pilotoki_private.tournament_slot_exclusions from public, anon, authenticated;

create table pilotoki_private.tournament_slot_modes (
  tournament_id uuid primary key references public.tournaments(id) on delete cascade,
  mode text not null check (mode in ('type', 'global'))
);
alter table pilotoki_private.tournament_slot_modes enable row level security;
revoke all on pilotoki_private.tournament_slot_modes from public, anon, authenticated;

CREATE OR REPLACE FUNCTION public.tournament_generated_slots(target_tournament_id uuid)
 RETURNS TABLE(play_date date, starts_at time without time zone, ends_at time without time zone, phase text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with source_slots as (
    select source.play_date, source.starts_at, source.ends_at, source.phase
    from public.tournament_import_availability_slots as source
    where source.tournament_id = target_tournament_id
  ),
  source_phases as (
    select distinct source.phase
    from source_slots as source
  ),
  target as (
    select
      tournament.id,
      tournament.pool_starts_on,
      tournament.pool_ends_on,
      tournament.finals_starts_on,
      tournament.finals_ends_on,
      make_interval(mins => tournament.slot_duration_minutes) as slot_interval
    from public.tournaments as tournament
    where tournament.id = target_tournament_id
  ),
  native_phases as (
    select
      target.id as tournament_id,
      target.pool_starts_on as starts_on,
      target.pool_ends_on as ends_on,
      target.slot_interval,
      'pools'::text as phase
    from target
    where not exists (
      select 1 from source_phases where source_phases.phase = 'pools'
    )

    union all

    select
      target.id,
      target.finals_starts_on,
      target.finals_ends_on,
      target.slot_interval,
      'finals'::text
    from target
    where target.finals_starts_on is not null
      and target.finals_ends_on is not null
      and not exists (
        select 1 from source_phases where source_phases.phase = 'finals'
      )
  ),
  native_slots as (
    select distinct
      date_series.play_timestamp::date as play_date,
      slot_series.starts_at::time as starts_at,
      (slot_series.starts_at + native_phases.slot_interval)::time as ends_at,
      native_phases.phase
    from native_phases
    cross join lateral generate_series(
      native_phases.starts_on::timestamp,
      native_phases.ends_on::timestamp,
      interval '1 day'
    ) as date_series(play_timestamp)
    join public.tournament_play_windows as play_window
      on play_window.tournament_id = native_phases.tournament_id
     and play_window.weekday = extract(dow from date_series.play_timestamp)::integer
    cross join lateral generate_series(
      date_series.play_timestamp::date + play_window.opens_at,
      date_series.play_timestamp::date + play_window.closes_at - native_phases.slot_interval,
      native_phases.slot_interval
    ) as slot_series(starts_at)
  ),
  planned_slots as (
    select distinct
      planning.play_date,
      planning.starts_at,
      planning.ends_at,
      match.phase
    from public.tournament_matches as match
    join public.tournament_match_planning as planning on planning.match_id = match.id
    where match.tournament_id = target_tournament_id
      and match.phase in ('pools', 'finals')
  )
  select source.play_date, source.starts_at, source.ends_at, source.phase
  from source_slots as source

  union

  select planned.play_date, planned.starts_at, planned.ends_at, planned.phase
  from planned_slots as planned

  union

  select native.play_date, native.starts_at, native.ends_at, native.phase
  from native_slots as native
  where not exists (
    select 1 from pilotoki_private.tournament_slot_exclusions as exclusion
    where exclusion.tournament_id = target_tournament_id
      and exclusion.phase = native.phase
      and exclusion.play_date = native.play_date
      and exclusion.starts_at = native.starts_at
  )

  union

  select special.play_date, special.starts_at, special.ends_at, 'finals'::text
  from public.tournament_final_event_slots as special
  where special.tournament_id = target_tournament_id

  order by play_date, starts_at, ends_at, phase;
$function$;

-- RPC permissions, validation of minima and protection of existing selections
-- are required before exposing any write path.

-- Internal shared writer. Called only after the existing configuration RPC has
-- acquired the tournament row lock and checked club-specific authorization.
create or replace function pilotoki_private.save_tournament_slot_exclusions(
  target_id uuid, payload jsonb
) returns void
language plpgsql
set search_path = ''
as $$
declare
  t public.tournaments;
  requested_mode text := payload->>'slot_mode';
  exclusions jsonb := coalesce(payload->'slot_exclusions', '[]'::jsonb);
  pool_count integer;
  weekend_count integer;
  finals_count integer;
begin
  if not (payload ? 'slot_mode') then
    return;
  end if;
  select * into strict t from public.tournaments where id = target_id for update;
  if requested_mode is null or requested_mode not in ('type', 'global')
    or jsonb_typeof(exclusions) <> 'array'
    or jsonb_array_length(exclusions) > 20000 then
    raise exception 'Configuration des créneaux invalide' using errcode = '22023';
  end if;
  if exists (select 1 from public.tournament_import_availability_slots s
    where s.tournament_id = target_id) and requested_mode = 'global' then
    raise exception 'Planning importé : modification globale non prise en charge' using errcode = '22023';
  end if;
  if requested_mode = 'type' and jsonb_array_length(exclusions) <> 0 then
    raise exception 'La semaine type ne peut pas contenir d’exclusions' using errcode = '22023';
  end if;
  delete from pilotoki_private.tournament_slot_exclusions where tournament_id = target_id;
  if requested_mode = 'global' then
    if exists (
      select 1 from jsonb_array_elements(exclusions) e
      where not exists (
        select 1 from public.tournament_generated_slots(target_id) g
        where g.phase = e->>'phase'
          and g.play_date = (e->>'play_date')::date
          and g.starts_at = (e->>'starts_at')::time
      )
    ) then
      raise exception 'Un créneau exclu ne correspond pas au calendrier du tournoi' using errcode = '22023';
    end if;
    insert into pilotoki_private.tournament_slot_exclusions
      (tournament_id, phase, play_date, starts_at)
    select distinct target_id, e->>'phase', (e->>'play_date')::date,
      (e->>'starts_at')::time from jsonb_array_elements(exclusions) e;
  end if;
  if exists (
    select 1 from pilotoki_private.tournament_slot_exclusions e
    join public.tournament_match_planning p
      on p.tournament_id = e.tournament_id and p.play_date = e.play_date
      and p.starts_at = e.starts_at
    where e.tournament_id = target_id
  ) then
    raise exception 'Un créneau exclu contient déjà une partie programmée' using errcode = 'P0001';
  end if;
  if exists (
    select 1 from public.tournament_team_availability_slots a
    join public.tournament_teams team on team.id = a.team_id
    where a.tournament_id = target_id and team.status in ('pending','accepted')
    and not exists (
      select 1 from public.tournament_generated_slots(target_id) g
      where g.play_date = a.play_date and g.starts_at = a.starts_at and g.ends_at = a.ends_at
    )
  ) then
    raise exception 'Un créneau exclu a déjà été choisi par une équipe' using errcode = 'P0001';
  end if;
  select count(*) filter (where phase = 'pools'),
    count(*) filter (where phase = 'pools' and extract(dow from play_date) in (0,6)),
    count(*) filter (where phase = 'finals')
  into pool_count, weekend_count, finals_count
  from public.tournament_generated_slots(target_id);
  if pool_count < t.minimum_availability_slots
    or weekend_count < t.minimum_weekend_availability_slots
    or finals_count < t.minimum_finals_availability_slots then
    raise exception 'Nombre de créneaux proposés inférieur aux minimums demandés' using errcode = '22023';
  end if;
  insert into pilotoki_private.tournament_slot_modes (tournament_id, mode)
    values (target_id, requested_mode)
    on conflict (tournament_id) do update set mode = excluded.mode;
end;
$$;
revoke all on function pilotoki_private.save_tournament_slot_exclusions(uuid,jsonb)
  from public, anon, authenticated;
