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
    join public.tournament_matches m
      on m.tournament_id = e.tournament_id and m.phase = e.phase
    join public.tournament_match_planning p
      on p.match_id = m.id and p.play_date = e.play_date
      and (p.play_date + p.starts_at) <
        (e.play_date + e.starts_at + make_interval(mins => t.slot_duration_minutes))
      and (p.play_date + p.starts_at + case
        when p.ends_at <= p.starts_at then interval '1 day' + (p.ends_at - p.starts_at)
        else p.ends_at - p.starts_at end) > (e.play_date + e.starts_at)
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
  if requested_mode = 'global' and (
    pool_count < t.minimum_availability_slots
    or weekend_count < t.minimum_weekend_availability_slots
    or finals_count < t.minimum_finals_availability_slots) then
    raise exception 'Nombre de créneaux proposés inférieur aux minimums demandés' using errcode = '22023';
  end if;
  insert into pilotoki_private.tournament_slot_modes (tournament_id, mode)
    values (target_id, requested_mode)
    on conflict (tournament_id) do update set mode = excluded.mode;
end;
$$;
revoke all on function pilotoki_private.save_tournament_slot_exclusions(uuid,jsonb)
  from public, anon, authenticated;

-- Read metadata only from already-authorized tournament detail RPCs.
create or replace function pilotoki_private.tournament_slot_configuration(target_id uuid)
returns jsonb language sql stable set search_path = '' as $$
  select jsonb_build_object(
    'slot_mode', coalesce((select mode from pilotoki_private.tournament_slot_modes where tournament_id = target_id), 'type'),
    'slot_exclusions', coalesce((select jsonb_agg(jsonb_build_object('phase', phase, 'play_date', play_date, 'starts_at', starts_at) order by phase, play_date, starts_at) from pilotoki_private.tournament_slot_exclusions where tournament_id = target_id), '[]'::jsonb),
    'slot_global_supported', not exists (select 1 from public.tournament_import_availability_slots where tournament_id = target_id)
  );
$$;
revoke all on function pilotoki_private.tournament_slot_configuration(uuid) from public, anon, authenticated;

CREATE OR REPLACE FUNCTION public.admin_get_tournament_with_finals_minimum(target_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  base_payload jsonb;
  target_minimum integer;
  target_fee_cents integer;
begin
  base_payload := public.admin_get_tournament(target_id);

  select
    tournament.minimum_finals_availability_slots,
    tournament.registration_fee_cents
  into target_minimum, target_fee_cents
  from public.tournaments as tournament
  where tournament.id = target_id;

  return base_payload || jsonb_build_object(
    'minimum_finals_availability_slots', coalesce(target_minimum, 35),
    'registration_fee_cents', coalesce(target_fee_cents, 0)
  ) || pilotoki_private.tournament_slot_configuration(target_id);
end;
$function$;

CREATE OR REPLACE FUNCTION public.admin_save_tournament_configuration(target_id uuid, payload jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  target_club_id uuid := public.admin_current_club_id();
  current_tournament public.tournaments;
  resource_ids jsonb := coalesce(payload->'resource_ids', '[]'::jsonb);
  series_values jsonb := coalesce(payload->'series', '[]'::jsonb);
  play_window_values jsonb := coalesce(payload->'play_windows', '[]'::jsonb);
  requested_resource_count integer;
  distinct_resource_count integer;
  valid_resource_count integer;
  requested_series_ids uuid[] := '{}'::uuid[];
  existing_series record;
  item jsonb;
  item_index integer := 0;
  item_id uuid;
  item_name text;
  item_capacity integer;
  item_enabled boolean;
  item_weekday integer;
  item_opens_at time;
  item_closes_at time;
  active_team_count integer;
  seen_names text[] := '{}'::text[];
begin
  if not public.has_club_permission(target_club_id, 'tournaments.manage') then
    raise exception 'Forbidden' using errcode = '42501';
  end if;

  select tournament.*
  into current_tournament
  from public.tournaments as tournament
  where tournament.id = target_id
    and tournament.club_id = target_club_id
  for update;

  if current_tournament.id is null then
    raise exception 'Tournament not found' using errcode = 'P0002';
  end if;

  if current_tournament.status not in (
    'preparation',
    'configuration',
    'registrations_open',
    'registrations_closed'
  ) then
    raise exception 'Tournament configuration is locked at this stage' using errcode = 'P0001';
  end if;

  if jsonb_typeof(resource_ids) <> 'array'
    or jsonb_typeof(series_values) <> 'array'
    or jsonb_typeof(play_window_values) <> 'array' then
    raise exception 'Tournament configuration is invalid' using errcode = '22023';
  end if;

  select count(*), count(distinct value)
  into requested_resource_count, distinct_resource_count
  from jsonb_array_elements_text(resource_ids);

  if requested_resource_count <> distinct_resource_count then
    raise exception 'A resource can only be selected once' using errcode = '22023';
  end if;

  select count(*)
  into valid_resource_count
  from public.reservable_resources as resource
  where resource.club_id = target_club_id
    and resource.is_active
    and resource.id in (
      select value::uuid
      from jsonb_array_elements_text(resource_ids)
    );

  if valid_resource_count <> requested_resource_count then
    raise exception 'One or more resources are invalid' using errcode = '22023';
  end if;

  select coalesce(array_agg((value->>'id')::uuid), '{}'::uuid[])
  into requested_series_ids
  from jsonb_array_elements(series_values)
  where nullif(value->>'id', '') is not null;

  if exists (
    select 1
    from unnest(requested_series_ids) as requested(id)
    left join public.tournament_series as series
      on series.id = requested.id
     and series.tournament_id = target_id
    where series.id is null
  ) then
    raise exception 'Tournament series are invalid' using errcode = '22023';
  end if;

  for existing_series in
    select series.id
    from public.tournament_series as series
    where series.tournament_id = target_id
      and not (series.id = any(requested_series_ids))
  loop
    if exists (
      select 1
      from public.tournament_teams as team
      where team.series_id = existing_series.id
    ) then
      raise exception 'Tournament series with teams cannot be removed'
        using errcode = 'P0001';
    end if;
  end loop;

  delete from public.tournament_series as series
  where series.tournament_id = target_id
    and not (series.id = any(requested_series_ids));

  if cardinality(requested_series_ids) > 0 then
    update public.tournament_series as series
    set name = concat('__editing__', replace(series.id::text, '-', ''))
    where series.tournament_id = target_id
      and series.id = any(requested_series_ids);
  end if;

  item_index := 0;
  for item in select value from jsonb_array_elements(series_values)
  loop
    item_id := nullif(item->>'id', '')::uuid;
    item_name := btrim(coalesce(item->>'name', ''));
    item_capacity := coalesce(nullif(item->>'capacity', '')::integer, 0);
    item_enabled := coalesce(nullif(item->>'enabled', '')::boolean, true);

    if item_name = ''
      or lower(item_name) = any(seen_names)
      or item_capacity < 0
      or (item_enabled and item_capacity = 0) then
      raise exception 'Tournament series are invalid' using errcode = '22023';
    end if;

    seen_names := array_append(seen_names, lower(item_name));

    if item_id is not null then
      select count(*)::integer
      into active_team_count
      from public.tournament_teams as team
      where team.series_id = item_id
        and team.status in ('pending', 'accepted');

      if item_capacity < active_team_count
        or (not item_enabled and active_team_count > 0) then
        raise exception 'Tournament series capacity conflicts with existing teams'
          using errcode = 'P0001';
      end if;

      update public.tournament_series
      set
        name = item_name,
        display_order = coalesce(nullif(item->>'display_order', '')::integer, item_index),
        capacity = item_capacity,
        enabled = item_enabled
      where id = item_id
        and tournament_id = target_id;
    else
      insert into public.tournament_series (
        tournament_id,
        name,
        display_order,
        capacity,
        enabled
      )
      values (
        target_id,
        item_name,
        coalesce(nullif(item->>'display_order', '')::integer, item_index),
        item_capacity,
        item_enabled
      );
    end if;

    item_index := item_index + 1;
  end loop;

  delete from public.tournament_resources
  where tournament_id = target_id;

  insert into public.tournament_resources (tournament_id, resource_id, display_order)
  select
    target_id,
    value::uuid,
    (ordinality - 1)::integer
  from jsonb_array_elements_text(resource_ids) with ordinality as resources(value, ordinality);

  delete from public.tournament_play_windows
  where tournament_id = target_id;

  item_index := 0;
  for item in select value from jsonb_array_elements(play_window_values)
  loop
    item_weekday := nullif(item->>'weekday', '')::integer;
    item_opens_at := nullif(item->>'opens_at', '')::time;
    item_closes_at := nullif(item->>'closes_at', '')::time;

    if item_weekday is null
      or item_weekday < 0
      or item_weekday > 6
      or item_opens_at is null
      or item_closes_at is null
      or item_closes_at <= item_opens_at then
      raise exception 'Tournament play windows are invalid' using errcode = '22023';
    end if;

    insert into public.tournament_play_windows (
      tournament_id,
      weekday,
      opens_at,
      closes_at,
      display_order
    )
    values (
      target_id,
      item_weekday,
      item_opens_at,
      item_closes_at,
      coalesce(nullif(item->>'display_order', '')::integer, item_index)
    );

    item_index := item_index + 1;
  end loop;

  perform pilotoki_private.save_tournament_slot_exclusions(target_id, payload);

  if exists (
    select 1
    from public.tournament_team_availability_slots as availability
    join public.tournament_teams as team on team.id = availability.team_id
    where team.tournament_id = target_id
      and team.status in ('pending', 'accepted')
      and not exists (
        select 1
        from public.tournament_generated_slots(target_id) as generated
        where generated.play_date = availability.play_date
          and generated.starts_at = availability.starts_at
          and generated.ends_at = availability.ends_at
      )
  ) then
    raise exception 'Tournament configuration would invalidate existing availability'
      using errcode = 'P0001';
  end if;

  update public.tournaments
  set
    updated_by = auth.uid(),
    updated_at = now()
  where id = target_id;

  insert into public.tournament_audit_log (
    tournament_id,
    action,
    before_status,
    after_status,
    payload,
    created_by
  )
  values (
    target_id,
    'configuration_saved',
    current_tournament.status,
    current_tournament.status,
    jsonb_build_object(
      'resource_count', requested_resource_count,
      'series_count', jsonb_array_length(series_values),
      'play_window_count', jsonb_array_length(play_window_values)
    ),
    auth.uid()
  );
end;
$function$;

CREATE OR REPLACE FUNCTION public.platform_admin_get_tournament(target_club_id uuid, target_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  result jsonb;
begin
  if auth.uid() is null or target_club_id is null
    or not coalesce(pilotoki_private.has_active_platform_lease(auth.uid(), target_club_id), false) then
    raise exception 'Forbidden' using errcode = '42501';
  end if;
  if not coalesce((select (modules->>'tournaments')::boolean
    from pilotoki_private.club_module_profiles where club_id = target_club_id), true) then
    raise exception 'Tournament module disabled' using errcode = '42501';
  end if;

  perform public.sync_tournament_registration_states(target_club_id);

  select jsonb_build_object(
    'id', tournament.id,
    'name', tournament.name,
    'season_id', tournament.season_id,
    'season_name', season.name,
    'description', tournament.description,
    'rules', tournament.rules,
    'starts_on', tournament.starts_on,
    'ends_on', tournament.ends_on,
    'pool_starts_on', tournament.pool_starts_on,
    'pool_ends_on', tournament.pool_ends_on,
    'finals_starts_on', tournament.finals_starts_on,
    'finals_ends_on', tournament.finals_ends_on,
    'registration_opens_at', tournament.registration_opens_at,
    'registration_closes_at', tournament.registration_closes_at,
    'minimum_availability_slots', tournament.minimum_availability_slots,
    'minimum_weekend_availability_slots', tournament.minimum_weekend_availability_slots,
    'slot_duration_minutes', tournament.slot_duration_minutes,
    'minimum_finals_availability_slots', tournament.minimum_finals_availability_slots,
    'registration_fee_cents', tournament.registration_fee_cents,
    'status', tournament.status,
    'timezone', tournament.timezone,
    'resources', (
      select coalesce(
        jsonb_agg(
          jsonb_build_object(
            'id', resource.id,
            'name', resource.name,
            'display_order', selected.display_order
          )
          order by selected.display_order, resource.name
        ),
        '[]'::jsonb
      )
      from public.tournament_resources as selected
      join public.reservable_resources as resource on resource.id = selected.resource_id
      where selected.tournament_id = tournament.id
        and resource.club_id = target_club_id
    ),
    'series', (
      select coalesce(
        jsonb_agg(
          jsonb_build_object(
            'id', series.id,
            'name', series.name,
            'display_order', series.display_order,
            'capacity', series.capacity,
            'enabled', series.enabled
          )
          order by series.display_order, series.name
        ),
        '[]'::jsonb
      )
      from public.tournament_series as series
      where series.tournament_id = tournament.id
    ),
    'play_windows', (
      select coalesce(
        jsonb_agg(
          jsonb_build_object(
            'id', play_window.id,
            'weekday', play_window.weekday,
            'opens_at', play_window.opens_at,
            'closes_at', play_window.closes_at,
            'display_order', play_window.display_order
          )
          order by play_window.display_order, play_window.weekday, play_window.opens_at
        ),
        '[]'::jsonb
      )
      from public.tournament_play_windows as play_window
      where play_window.tournament_id = tournament.id
    ),
    'created_at', tournament.created_at,
    'updated_at', tournament.updated_at
  )
  into result
  from public.tournaments as tournament
  join public.club_seasons as season on season.id = tournament.season_id
    and season.club_id = target_club_id
  where tournament.id = target_id
    and tournament.club_id = target_club_id;

  if result is null then
    raise exception 'Tournament not found' using errcode = 'P0002';
  end if;

  return result || pilotoki_private.tournament_slot_configuration(target_id);
end;
$function$;

CREATE OR REPLACE FUNCTION public.platform_admin_save_tournament_configuration(target_club_id uuid, target_id uuid, payload jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  current_tournament public.tournaments;
  resource_ids jsonb := coalesce(payload->'resource_ids', '[]'::jsonb);
  series_values jsonb := coalesce(payload->'series', '[]'::jsonb);
  play_window_values jsonb := coalesce(payload->'play_windows', '[]'::jsonb);
  requested_resource_count integer;
  distinct_resource_count integer;
  valid_resource_count integer;
  requested_series_ids uuid[] := '{}'::uuid[];
  existing_series record;
  item jsonb;
  item_index integer := 0;
  item_id uuid;
  item_name text;
  item_capacity integer;
  item_enabled boolean;
  item_weekday integer;
  item_opens_at time;
  item_closes_at time;
  active_team_count integer;
  seen_names text[] := '{}'::text[];
begin
  if auth.uid() is null or target_club_id is null
    or not coalesce(pilotoki_private.has_active_platform_lease(auth.uid(), target_club_id), false) then
    raise exception 'Forbidden' using errcode = '42501';
  end if;
  if not coalesce((select (modules->>'tournaments')::boolean
    from pilotoki_private.club_module_profiles where club_id = target_club_id), true) then
    raise exception 'Tournament module disabled' using errcode = '42501';
  end if;

  select tournament.*
  into current_tournament
  from public.tournaments as tournament
  where tournament.id = target_id
    and tournament.club_id = target_club_id
  for update;

  if current_tournament.id is null then
    raise exception 'Tournament not found' using errcode = 'P0002';
  end if;

  if current_tournament.status not in (
    'preparation',
    'configuration',
    'registrations_open',
    'registrations_closed'
  ) then
    raise exception 'Tournament configuration is locked at this stage' using errcode = 'P0001';
  end if;

  if jsonb_typeof(resource_ids) <> 'array'
    or jsonb_typeof(series_values) <> 'array'
    or jsonb_typeof(play_window_values) <> 'array' then
    raise exception 'Tournament configuration is invalid' using errcode = '22023';
  end if;

  select count(*), count(distinct value)
  into requested_resource_count, distinct_resource_count
  from jsonb_array_elements_text(resource_ids);

  if requested_resource_count <> distinct_resource_count then
    raise exception 'A resource can only be selected once' using errcode = '22023';
  end if;

  select count(*)
  into valid_resource_count
  from public.reservable_resources as resource
  where resource.club_id = target_club_id
    and resource.is_active
    and resource.id in (
      select value::uuid
      from jsonb_array_elements_text(resource_ids)
    );

  if valid_resource_count <> requested_resource_count then
    raise exception 'One or more resources are invalid' using errcode = '22023';
  end if;

  select coalesce(array_agg((value->>'id')::uuid), '{}'::uuid[])
  into requested_series_ids
  from jsonb_array_elements(series_values)
  where nullif(value->>'id', '') is not null;

  if exists (
    select 1
    from unnest(requested_series_ids) as requested(id)
    left join public.tournament_series as series
      on series.id = requested.id
     and series.tournament_id = target_id
    where series.id is null
  ) then
    raise exception 'Tournament series are invalid' using errcode = '22023';
  end if;

  for existing_series in
    select series.id
    from public.tournament_series as series
    where series.tournament_id = target_id
      and not (series.id = any(requested_series_ids))
  loop
    if exists (
      select 1
      from public.tournament_teams as team
      where team.series_id = existing_series.id
    ) then
      raise exception 'Tournament series with teams cannot be removed'
        using errcode = 'P0001';
    end if;
  end loop;

  delete from public.tournament_series as series
  where series.tournament_id = target_id
    and not (series.id = any(requested_series_ids));

  if cardinality(requested_series_ids) > 0 then
    update public.tournament_series as series
    set name = concat('__editing__', replace(series.id::text, '-', ''))
    where series.tournament_id = target_id
      and series.id = any(requested_series_ids);
  end if;

  item_index := 0;
  for item in select value from jsonb_array_elements(series_values)
  loop
    item_id := nullif(item->>'id', '')::uuid;
    item_name := btrim(coalesce(item->>'name', ''));
    item_capacity := coalesce(nullif(item->>'capacity', '')::integer, 0);
    item_enabled := coalesce(nullif(item->>'enabled', '')::boolean, true);

    if item_name = ''
      or lower(item_name) = any(seen_names)
      or item_capacity < 0
      or (item_enabled and item_capacity = 0) then
      raise exception 'Tournament series are invalid' using errcode = '22023';
    end if;

    seen_names := array_append(seen_names, lower(item_name));

    if item_id is not null then
      select count(*)::integer
      into active_team_count
      from public.tournament_teams as team
      where team.series_id = item_id
        and team.status in ('pending', 'accepted');

      if item_capacity < active_team_count
        or (not item_enabled and active_team_count > 0) then
        raise exception 'Tournament series capacity conflicts with existing teams'
          using errcode = 'P0001';
      end if;

      update public.tournament_series
      set
        name = item_name,
        display_order = coalesce(nullif(item->>'display_order', '')::integer, item_index),
        capacity = item_capacity,
        enabled = item_enabled
      where id = item_id
        and tournament_id = target_id;
    else
      insert into public.tournament_series (
        tournament_id,
        name,
        display_order,
        capacity,
        enabled
      )
      values (
        target_id,
        item_name,
        coalesce(nullif(item->>'display_order', '')::integer, item_index),
        item_capacity,
        item_enabled
      );
    end if;

    item_index := item_index + 1;
  end loop;

  delete from public.tournament_resources
  where tournament_id = target_id;

  insert into public.tournament_resources (tournament_id, resource_id, display_order)
  select
    target_id,
    value::uuid,
    (ordinality - 1)::integer
  from jsonb_array_elements_text(resource_ids) with ordinality as resources(value, ordinality);

  delete from public.tournament_play_windows
  where tournament_id = target_id;

  item_index := 0;
  for item in select value from jsonb_array_elements(play_window_values)
  loop
    item_weekday := nullif(item->>'weekday', '')::integer;
    item_opens_at := nullif(item->>'opens_at', '')::time;
    item_closes_at := nullif(item->>'closes_at', '')::time;

    if item_weekday is null
      or item_weekday < 0
      or item_weekday > 6
      or item_opens_at is null
      or item_closes_at is null
      or item_closes_at <= item_opens_at then
      raise exception 'Tournament play windows are invalid' using errcode = '22023';
    end if;

    insert into public.tournament_play_windows (
      tournament_id,
      weekday,
      opens_at,
      closes_at,
      display_order
    )
    values (
      target_id,
      item_weekday,
      item_opens_at,
      item_closes_at,
      coalesce(nullif(item->>'display_order', '')::integer, item_index)
    );

    item_index := item_index + 1;
  end loop;

  perform pilotoki_private.save_tournament_slot_exclusions(target_id, payload);

  if exists (
    select 1
    from public.tournament_team_availability_slots as availability
    join public.tournament_teams as team on team.id = availability.team_id
    where team.tournament_id = target_id
      and team.status in ('pending', 'accepted')
      and not exists (
        select 1
        from public.tournament_generated_slots(target_id) as generated
        where generated.play_date = availability.play_date
          and generated.starts_at = availability.starts_at
          and generated.ends_at = availability.ends_at
      )
  ) then
    raise exception 'Tournament configuration would invalidate existing availability'
      using errcode = 'P0001';
  end if;

  update public.tournaments
  set
    updated_by = auth.uid(),
    updated_at = now()
  where id = target_id and club_id = target_club_id;

  insert into public.tournament_audit_log (
    tournament_id,
    action,
    before_status,
    after_status,
    payload,
    created_by
  )
  values (
    target_id,
    'configuration_saved',
    current_tournament.status,
    current_tournament.status,
    jsonb_build_object(
      'resource_count', requested_resource_count,
      'series_count', jsonb_array_length(series_values),
      'play_window_count', jsonb_array_length(play_window_values)
    ),
    auth.uid()
  );
end;
$function$;
