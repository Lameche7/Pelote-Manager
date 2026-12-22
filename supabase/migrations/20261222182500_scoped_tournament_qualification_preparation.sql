-- Scope the same qualification preparation code to the selected club.
-- No direct data writes on deploy. Local admins keep their original RPC signatures.
begin;

CREATE OR REPLACE FUNCTION pilotoki_private.get_tournament_series_qualifiers_for_club(target_club_id uuid, target_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare
  target_tournament public.tournaments;
begin

  select tournament.*
  into target_tournament
  from public.tournaments as tournament
  where tournament.id = target_id
    and tournament.club_id = target_club_id;

  if target_tournament.id is null then
    raise exception 'Tournament not found' using errcode = 'P0002';
  end if;

  return coalesce((
    select jsonb_agg(
      jsonb_build_object(
        'series_id', series.id,
        'cross_pools', series.finals_cross_pools,
        'finals_qualifier_count', series.finals_qualifier_count,
        'secondary_qualifier_count', coalesce(child.finals_qualifier_count,0),
        'pool_team_count', (select count(distinct pt.team_id) from public.tournament_pools p join public.tournament_pool_teams pt on pt.pool_id=p.id where p.series_id=series.id),
        'generated', exists (select 1 from public.tournament_final_seeds seed where seed.tournament_id=target_tournament.id and seed.series_id in (series.id,child.id))
      )
      order by series.display_order, series.name
    )
    from public.tournament_series as series
    left join public.tournament_series child on child.finals_parent_series_id=series.id
    where series.tournament_id = target_tournament.id and series.finals_parent_series_id is null
  ), '[]'::jsonb);
end;
$function$;
revoke all on function pilotoki_private.get_tournament_series_qualifiers_for_club(uuid,uuid) from public, anon, authenticated, service_role;

create or replace function public.admin_get_tournament_series_qualifiers(target_id uuid)
returns jsonb language plpgsql STABLE security definer set search_path = '' as $$
declare resolved_club_id uuid := public.admin_current_club_id();
begin
  if auth.uid() is null or resolved_club_id is null or not coalesce(public.has_club_permission(resolved_club_id, 'tournaments.manage'),false) then
    raise exception 'Forbidden' using errcode='42501';
  end if;
  return pilotoki_private.get_tournament_series_qualifiers_for_club(resolved_club_id, target_id);
end $$;

create or replace function public.platform_admin_get_tournament_series_qualifiers(target_club_id uuid, target_id uuid)
returns jsonb language plpgsql STABLE security definer set search_path = '' as $$
begin
  if auth.uid() is null or target_club_id is null or not coalesce(pilotoki_private.has_active_platform_lease(auth.uid(),target_club_id),false) then
    raise exception 'Forbidden' using errcode='42501';
  end if;
  if not coalesce((select (modules->>'tournaments')::boolean from pilotoki_private.club_module_profiles where club_id=target_club_id),true) then
    raise exception 'Tournament module disabled' using errcode='42501';
  end if;
  return pilotoki_private.get_tournament_series_qualifiers_for_club(target_club_id, target_id);
end $$;
revoke all on function public.platform_admin_get_tournament_series_qualifiers(uuid,uuid) from public, anon, authenticated;
grant execute on function public.platform_admin_get_tournament_series_qualifiers(uuid,uuid) to authenticated;

CREATE OR REPLACE FUNCTION pilotoki_private.save_tournament_series_qualifiers_for_club(target_club_id uuid, target_id uuid, payload jsonb)
 RETURNS void
 LANGUAGE plpgsql

 SET search_path TO ''
AS $function$
declare
  target_tournament public.tournaments;
  item jsonb;
  target_series public.tournament_series;
  qualifier_count integer;
  secondary_count integer;
  pool_team_count integer;
  child public.tournament_series;
begin

  select tournament.*
  into target_tournament
  from public.tournaments as tournament
  where tournament.id = target_id
    and tournament.club_id = target_club_id
  for update;

  if target_tournament.id is null then
    raise exception 'Tournament not found' using errcode = 'P0002';
  end if;

  if target_tournament.status in ('completed', 'archived', 'cancelled') then
    raise exception 'Tournament qualification settings are locked at this stage'
      using errcode = 'P0001';
  end if;

  if jsonb_typeof(coalesce(payload, '[]'::jsonb)) <> 'array' then
    raise exception 'Tournament qualification settings are invalid'
      using errcode = '22023';
  end if;

  for item in
    select value from jsonb_array_elements(coalesce(payload, '[]'::jsonb))
  loop
    select series.*
    into target_series
    from public.tournament_series as series
    where series.id = nullif(item->>'series_id', '')::uuid
      and series.tournament_id = target_tournament.id
      and series.finals_parent_series_id is null
    for update;

    if target_series.id is null then
      raise exception 'Tournament series not found' using errcode = 'P0002';
    end if;

    qualifier_count := coalesce(nullif(item->>'finals_qualifier_count', '')::integer, 0);

    if qualifier_count < 0
      or qualifier_count = 1
      or qualifier_count > target_series.capacity
    then
      raise exception 'Tournament qualifier count is invalid'
        using errcode = '22023';
    end if;

    select s.* into child from public.tournament_series s
      where s.finals_parent_series_id=target_series.id for update;
    secondary_count := case when item ? 'secondary_qualifier_count'
      then coalesce(nullif(item->>'secondary_qualifier_count','')::integer,0)
      else coalesce(child.finals_qualifier_count,0) end;
    if secondary_count < 0 or secondary_count = 1 then
      raise exception 'Secondary final qualifier count is invalid' using errcode='22023';
    end if;
    if exists (select 1 from public.tournament_final_seeds seed
      where seed.tournament_id=target_id and seed.series_id in (target_series.id,child.id))
      and (qualifier_count is distinct from target_series.finals_qualifier_count
        or secondary_count is distinct from coalesce(child.finals_qualifier_count,0)) then
      raise exception 'Tournament final bracket is already generated' using errcode='P0001';
    end if;

    if secondary_count > 0 then
      if not target_series.enabled or qualifier_count < 2 or target_series.finals_cross_pools then
        raise exception 'Secondary final bracket requires general ranking and two qualifiers per bracket' using errcode='22023';
      end if;
      if target_tournament.status not in ('pools_validated','planning_generated','planning_published','in_progress') then
        raise exception 'Secondary final bracket requires validated pools' using errcode='P0001';
      end if;
      select count(distinct pt.team_id)::integer into pool_team_count
      from public.tournament_pools p join public.tournament_pool_teams pt on pt.pool_id=p.id
      join public.tournament_teams team on team.id=pt.team_id and team.series_id=target_series.id and team.status='accepted'
      where p.series_id=target_series.id;
      if qualifier_count + secondary_count > pool_team_count then
        raise exception 'Total final qualifiers exceeds pooled teams' using errcode='22023';
      end if;
    end if;

    update public.tournament_series set finals_qualifier_count=qualifier_count where id=target_series.id;

    if secondary_count=0 and child.id is not null then
      delete from public.tournament_series where id=child.id;
    elsif secondary_count>0 then
      if child.id is null then
        insert into public.tournament_series
          (tournament_id,name,display_order,capacity,enabled,color,finals_qualifier_count,finals_parent_series_id,pool_ends_on_override)
        values (target_id,target_series.name || ' · Tableau secondaire',target_series.display_order,
          secondary_count,false,target_series.color,secondary_count,target_series.id,target_series.pool_ends_on_override);
      else
        update public.tournament_series set capacity=secondary_count,finals_qualifier_count=secondary_count
        where id=child.id;
      end if;
    end if;
  end loop;

  insert into public.tournament_audit_log (
    tournament_id,
    action,
    before_status,
    after_status,
    payload,
    created_by
  )
  values (
    target_tournament.id,
    'finals_qualification_configured',
    target_tournament.status,
    target_tournament.status,
    jsonb_build_object('series', coalesce(payload, '[]'::jsonb)),
    auth.uid()
  );
end;
$function$;
revoke all on function pilotoki_private.save_tournament_series_qualifiers_for_club(uuid,uuid,jsonb) from public, anon, authenticated, service_role;

create or replace function public.admin_save_tournament_series_qualifiers(target_id uuid, payload jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare resolved_club_id uuid := public.admin_current_club_id();
begin
  if auth.uid() is null or resolved_club_id is null or not coalesce(public.has_club_permission(resolved_club_id, 'tournaments.manage'),false) then
    raise exception 'Forbidden' using errcode='42501';
  end if;
  perform pilotoki_private.save_tournament_series_qualifiers_for_club(resolved_club_id, target_id, payload);
end $$;

create or replace function public.platform_admin_save_tournament_series_qualifiers(target_club_id uuid, target_id uuid, payload jsonb)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null or target_club_id is null or not coalesce(pilotoki_private.has_active_platform_lease(auth.uid(),target_club_id),false) then
    raise exception 'Forbidden' using errcode='42501';
  end if;
  if not coalesce((select (modules->>'tournaments')::boolean from pilotoki_private.club_module_profiles where club_id=target_club_id),true) then
    raise exception 'Tournament module disabled' using errcode='42501';
  end if;
  perform pilotoki_private.save_tournament_series_qualifiers_for_club(target_club_id, target_id, payload);
end $$;
revoke all on function public.platform_admin_save_tournament_series_qualifiers(uuid,uuid,jsonb) from public, anon, authenticated;
grant execute on function public.platform_admin_save_tournament_series_qualifiers(uuid,uuid,jsonb) to authenticated;

CREATE OR REPLACE FUNCTION pilotoki_private.set_tournament_finals_dates_for_club(target_club_id uuid, target_tournament_id uuid, target_finals_starts_on date, target_finals_ends_on date)
 RETURNS void
 LANGUAGE plpgsql

 SET search_path TO ''
AS $function$
declare
  target_tournament public.tournaments;
  previous_dates jsonb;
begin

  select tournament.*
    into target_tournament
  from public.tournaments as tournament
  where tournament.id = target_tournament_id
    and tournament.club_id = target_club_id
  for update;

  if target_tournament.id is null then
    raise exception 'Tournament not found' using errcode = 'P0002';
  end if;

  if target_tournament.status in ('completed', 'archived', 'cancelled') then
    raise exception 'Tournament finals dates are locked at this stage' using errcode = 'P0001';
  end if;

  if target_finals_starts_on is null
    or target_finals_ends_on is null
    or target_finals_starts_on <= target_tournament.pool_ends_on
    or target_finals_ends_on < target_finals_starts_on then
    raise exception 'Tournament phase dates are invalid' using errcode = '22023';
  end if;

  if not exists (
    select 1
    from public.club_seasons as season
    where season.id = target_tournament.season_id
      and season.club_id = target_club_id
      and season.starts_on <= target_tournament.pool_starts_on
      and season.ends_on >= target_finals_ends_on
  ) then
    raise exception 'Tournament must fit inside its season' using errcode = '22023';
  end if;

  -- Never silently move or invalidate already planned finals.
  if exists (
    select 1
    from public.tournament_final_planning_nodes as node
    where node.tournament_id = target_tournament_id
      and node.play_date is not null
      and node.play_date not between target_finals_starts_on and target_finals_ends_on
  ) or exists (
    select 1
    from public.tournament_matches as match
    join public.tournament_match_planning as planning on planning.match_id = match.id
    where match.tournament_id = target_tournament_id
      and match.phase = 'finals'
      and planning.play_date not between target_finals_starts_on and target_finals_ends_on
  ) then
    raise exception 'Tournament finals dates conflict with existing planning' using errcode = '22023';
  end if;

  -- Team availability outside the selected final-stage window is retained
  -- unchanged. Planning uses the configured phase window; deleting older
  -- submissions would irreversibly discard players' availability.

  previous_dates := jsonb_build_object(
    'finals_starts_on', target_tournament.finals_starts_on,
    'finals_ends_on', target_tournament.finals_ends_on
  );

  update public.tournaments
  set finals_starts_on = target_finals_starts_on,
      finals_ends_on = target_finals_ends_on,
      ends_on = target_finals_ends_on,
      updated_at = now(),
      updated_by = auth.uid()
  where id = target_tournament_id;

  insert into public.tournament_audit_log (
    tournament_id, action, before_status, after_status, payload, created_by
  ) values (
    target_tournament_id, 'updated', target_tournament.status, target_tournament.status,
    jsonb_build_object(
      'change', 'finals_dates',
      'before', previous_dates,
      'after', jsonb_build_object(
        'finals_starts_on', target_finals_starts_on,
        'finals_ends_on', target_finals_ends_on
      )
    ),
    auth.uid()
  );
end;
$function$;

revoke all on function pilotoki_private.set_tournament_finals_dates_for_club(uuid,uuid,date,date) from public, anon, authenticated, service_role;

create or replace function public.admin_set_tournament_finals_dates(target_tournament_id uuid, target_finals_starts_on date, target_finals_ends_on date)
returns void language plpgsql security definer set search_path = '' as $$
declare resolved_club_id uuid := public.admin_current_club_id();
begin
  if auth.uid() is null or resolved_club_id is null or not coalesce(public.has_club_permission(resolved_club_id, 'tournaments.manage'),false) then
    raise exception 'Forbidden' using errcode='42501';
  end if;
  perform pilotoki_private.set_tournament_finals_dates_for_club(resolved_club_id, target_tournament_id, target_finals_starts_on, target_finals_ends_on);
end $$;

create or replace function public.platform_admin_set_tournament_finals_dates(target_club_id uuid, target_tournament_id uuid, target_finals_starts_on date, target_finals_ends_on date)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null or target_club_id is null or not coalesce(pilotoki_private.has_active_platform_lease(auth.uid(),target_club_id),false) then
    raise exception 'Forbidden' using errcode='42501';
  end if;
  if not coalesce((select (modules->>'tournaments')::boolean from pilotoki_private.club_module_profiles where club_id=target_club_id),true) then
    raise exception 'Tournament module disabled' using errcode='42501';
  end if;
  perform pilotoki_private.set_tournament_finals_dates_for_club(target_club_id, target_tournament_id, target_finals_starts_on, target_finals_ends_on);
end $$;
revoke all on function public.platform_admin_set_tournament_finals_dates(uuid,uuid,date,date) from public, anon, authenticated;
grant execute on function public.platform_admin_set_tournament_finals_dates(uuid,uuid,date,date) to authenticated;

commit;

