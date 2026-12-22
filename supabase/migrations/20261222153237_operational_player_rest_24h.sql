-- One full day of recovery between a player's pool matches, even across tournaments.
create or replace function pilotoki_private.operational_planning_team_keys(target_club_id uuid,target_team_id uuid)
returns text[] language sql stable set search_path='' as $$
  select coalesce(array_agg(distinct key order by key),'{}'::text[])
  from public.tournament_team_players p
  join public.tournaments t on t.id=p.tournament_id and t.club_id=target_club_id
  left join public.tournament_external_player_identities ei
    on ei.id=p.external_identity_id and ei.status='verified'
  cross join lateral unnest(array_remove(array[
    case when p.member_id is not null then 'member:'||p.member_id::text end,
    case when p.external_identity_id is not null then 'external:'||p.external_identity_id::text end,
    case when ei.profile_id is not null then 'profile:'||ei.profile_id::text end,
    pilotoki_private.planning_registration_player_key(target_club_id,p.first_name,p.last_name,p.phone),
    -- Conservative match for the same normalized name even if a different contact phone was entered.
    case when nullif(public.normalize_member_identity(p.first_name),'') is not null
      and nullif(public.normalize_member_identity(p.last_name),'') is not null
      then 'name:'||encode(sha256(convert_to(jsonb_build_array(target_club_id,
        public.normalize_member_identity(p.first_name),public.normalize_member_identity(p.last_name))::text,'UTF8')),'hex') end
  ],null)) key
  where p.team_id=target_team_id
$$;

create or replace function pilotoki_private.operational_external_player_commitments(target_club_id uuid,target_tournament_id uuid)
returns jsonb language sql stable set search_path='' as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'tournament_id',m.tournament_id,'match_id',m.id,
    'keys',pilotoki_private.operational_planning_team_keys(target_club_id,m.team_a_id)
      ||pilotoki_private.operational_planning_team_keys(target_club_id,m.team_b_id),
    'start_minute',extract(epoch from ((p.play_date+p.starts_at) at time zone r.timezone))/60,
    'end_minute',extract(epoch from ((p.play_date+p.ends_at) at time zone r.timezone))/60
  )), '[]'::jsonb)
  from public.tournament_matches m join public.tournaments t on t.id=m.tournament_id
  join public.tournament_match_planning p on p.match_id=m.id
  join public.reservable_resources r on r.id=p.resource_id
  join public.tournaments current_tournament on current_tournament.id=target_tournament_id
  where t.club_id=target_club_id and current_tournament.club_id=target_club_id
    and m.tournament_id<>target_tournament_id and t.status not in ('cancelled','archived')
    and p.play_date between current_tournament.pool_starts_on-2 and current_tournament.ends_on+2
$$;

-- Evaluate the actual saved placement, using absolute timestamps (including DST).
create or replace function pilotoki_private.operational_player_rest_conflict(target_match_id uuid)
returns boolean language sql stable set search_path='' as $$
  with current_match as (
    select m.id,m.phase,m.team_a_id,m.team_b_id,t.club_id,p.play_date,
      (p.play_date+p.starts_at) at time zone r.timezone as starts_at,
      (p.play_date+p.ends_at) at time zone r.timezone as ends_at,
      pilotoki_private.operational_planning_team_keys(t.club_id,m.team_a_id)
        ||pilotoki_private.operational_planning_team_keys(t.club_id,m.team_b_id) keys
    from public.tournament_matches m join public.tournaments t on t.id=m.tournament_id
    join public.tournament_match_planning p on p.match_id=m.id
    join public.reservable_resources r on r.id=p.resource_id
    where m.id=target_match_id and t.status not in ('cancelled','archived')
  )
  select exists (
    select 1 from current_match c
    join public.tournaments t on t.club_id=c.club_id and t.status not in ('cancelled','archived')
    join public.tournament_match_planning p on p.tournament_id=t.id and p.play_date between c.play_date-2 and c.play_date+2
    join public.tournament_matches m on m.id=p.match_id and m.id<>c.id
    join public.reservable_resources r on r.id=p.resource_id
    where (c.phase='pools' or m.phase='pools')
      and ((p.play_date+p.starts_at) at time zone r.timezone)<c.ends_at+interval '24 hours'
      and ((p.play_date+p.ends_at) at time zone r.timezone)>c.starts_at-interval '24 hours'
      and (m.team_a_id in (c.team_a_id,c.team_b_id) or m.team_b_id in (c.team_a_id,c.team_b_id)
        or c.keys && (pilotoki_private.operational_planning_team_keys(c.club_id,m.team_a_id)
          ||pilotoki_private.operational_planning_team_keys(c.club_id,m.team_b_id)))
  )
$$;

-- Serialize local and scoped placement writes with the existing club planning lock.
create or replace function pilotoki_private.lock_operational_player_rest()
returns trigger language plpgsql security definer set search_path='' as $$
declare target_club_id uuid;
begin
  select t.club_id into target_club_id from public.tournaments t where t.id=new.tournament_id;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('pilotoki:club-planning:'||target_club_id::text,0));
  return new;
end;
$$;
create trigger tournament_operational_player_rest_lock
before insert or update of play_date,starts_at,ends_at,resource_id,match_id,tournament_id
on public.tournament_match_planning for each row execute function pilotoki_private.lock_operational_player_rest();

-- Deferred so atomic swaps and whole-plan saves are checked in their final state.
create or replace function pilotoki_private.guard_operational_player_rest()
returns trigger language plpgsql security definer set search_path='' as $$
begin
  if pilotoki_private.operational_player_rest_conflict(new.match_id) then
    raise exception 'Tournament player needs 24 hours of rest' using errcode='23514';
  end if;
  return new;
end;
$$;
create constraint trigger tournament_operational_player_rest_guard
after insert or update on public.tournament_match_planning
deferrable initially deferred for each row execute function pilotoki_private.guard_operational_player_rest();

-- Existing saved schedules may be invalid under the new rule. Never allow their publication.
create or replace function pilotoki_private.guard_operational_player_rest_publication()
returns trigger language plpgsql security definer set search_path='' as $$
begin
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('pilotoki:club-planning:'||new.club_id::text,0));
  if exists (
    select 1 from public.tournament_matches m where m.tournament_id=new.id and m.phase='pools'
      and pilotoki_private.operational_player_rest_conflict(m.id)
  ) then raise exception 'Tournament player needs 24 hours of rest' using errcode='23514'; end if;
  return new;
end;
$$;
create trigger tournament_operational_player_rest_publication_guard
before update of status on public.tournaments for each row
when (new.status='planning_published' and old.status is distinct from new.status)
execute function pilotoki_private.guard_operational_player_rest_publication();

revoke all on function pilotoki_private.operational_planning_team_keys(uuid,uuid) from public,anon,authenticated;
revoke all on function pilotoki_private.operational_external_player_commitments(uuid,uuid) from public,anon,authenticated;
revoke all on function pilotoki_private.operational_player_rest_conflict(uuid) from public,anon,authenticated;
revoke all on function pilotoki_private.lock_operational_player_rest() from public,anon,authenticated;
revoke all on function pilotoki_private.guard_operational_player_rest() from public,anon,authenticated;
revoke all on function pilotoki_private.guard_operational_player_rest_publication() from public,anon,authenticated;

CREATE OR REPLACE FUNCTION public.admin_get_tournament_planning_workspace(target_tournament_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  target_club_id uuid := public.admin_current_club_id();
  target_tournament public.tournaments;
begin
  perform pilotoki_private.require_shared_tournament_module(target_tournament_id, 'tournamentPlanning');
  if not public.has_club_permission(target_club_id, 'tournaments.manage') then
    raise exception 'Forbidden' using errcode = '42501';
  end if;

  select tournament.*
  into target_tournament
  from public.tournaments as tournament
  where tournament.id = target_tournament_id
    and tournament.club_id = target_club_id;

  if target_tournament.id is null then
    raise exception 'Tournament not found' using errcode = 'P0002';
  end if;

  if target_tournament.status not in ('pools_validated', 'planning_generated') then
    raise exception 'Tournament planning is not available at this stage'
      using errcode = 'P0001';
  end if;

  return jsonb_build_object(
    'tournament', jsonb_build_object(
      'id', target_tournament.id,
      'name', target_tournament.name,
      'status', target_tournament.status,
      'starts_on', target_tournament.starts_on,
      'ends_on', target_tournament.ends_on,
      'pool_starts_on', target_tournament.pool_starts_on,
      'pool_ends_on', target_tournament.pool_ends_on,
      'finals_starts_on', target_tournament.finals_starts_on,
      'finals_ends_on', target_tournament.finals_ends_on,
      'slot_duration_minutes', target_tournament.slot_duration_minutes,
      'minimum_rest_minutes', 1440
    ),
    'external_player_commitments', pilotoki_private.operational_external_player_commitments(target_club_id,target_tournament.id),
    'series', (
      select coalesce(
        jsonb_agg(
          jsonb_build_object(
            'id', series.id,
            'name', series.name,
            'color', series.color,
            'pool_ends_on_override', series.pool_ends_on_override,
            'display_order', series.display_order
          )
          order by series.display_order, series.name
        ),
        '[]'::jsonb
      )
      from public.tournament_series as series
      where series.tournament_id = target_tournament.id
        and series.enabled
    ),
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
      join public.reservable_resources as resource
        on resource.id = selected.resource_id
       and resource.club_id = target_club_id
      where selected.tournament_id = target_tournament.id
    ),
    'slots', (
      select coalesce(
        jsonb_agg(
          jsonb_build_object(
            'id', concat(
              selected.resource_id,
              '|', generated.play_date,
              '|', generated.starts_at,
              '|', generated.ends_at
            ),
            'resource_id', selected.resource_id,
            'resource_name', resource.name,
            'date', generated.play_date,
            'starts_at', generated.starts_at,
            'ends_at', generated.ends_at,
            'absolute_start_minute', extract(epoch from ((generated.play_date+generated.starts_at) at time zone resource.timezone))/60,
            'absolute_end_minute', extract(epoch from ((generated.play_date+generated.ends_at) at time zone resource.timezone))/60
          )
          order by generated.play_date, generated.starts_at, selected.display_order
        ),
        '[]'::jsonb
      )
      from pilotoki_private.tournament_pool_planning_slots(target_tournament.id) as generated
      cross join public.tournament_resources as selected
      join public.reservable_resources as resource
        on resource.id = selected.resource_id
       and resource.club_id = target_club_id
      where selected.tournament_id = target_tournament.id
        and generated.phase = 'pools'
        and not exists (
          select 1
          from public.tournament_match_planning as occupied
          join public.tournaments as other_tournament on other_tournament.id = occupied.tournament_id
          where other_tournament.club_id = target_club_id
            and other_tournament.id <> target_tournament.id
            and other_tournament.status not in ('cancelled', 'archived')
            and occupied.resource_id = selected.resource_id
            and occupied.play_date = generated.play_date
            and occupied.starts_at < generated.ends_at
            and occupied.ends_at > generated.starts_at
        )
    ),
    'teams', (
      select coalesce(
        jsonb_agg(
          jsonb_build_object(
            'id', team.id,
            'players', (
              select coalesce(
                jsonb_agg(
                  jsonb_build_object(
                    'nickname', player.nickname, 'first_name', player.first_name,
                    'last_name', player.last_name,
                    'role', player.role
                  )
                  order by player.display_order
                ),
                '[]'::jsonb
              )
              from public.tournament_team_players as player
              where player.team_id = team.id
                and player.tournament_id = target_tournament.id
            )
          )
          order by team.registered_at, team.id
        ),
        '[]'::jsonb
      )
      from public.tournament_teams as team
      where team.tournament_id = target_tournament.id
        and team.status = 'accepted'
    ),
    'availability', (
      select coalesce(
        jsonb_agg(
          jsonb_build_object(
            'team_id', team.id,
            'slots', (
              select coalesce(
                jsonb_agg(
                  jsonb_build_object(
                    'date', availability.play_date,
                    'starts_at', availability.starts_at,
                    'ends_at', availability.ends_at
                  )
                  order by availability.play_date, availability.starts_at
                ),
                '[]'::jsonb
              )
              from public.tournament_team_availability_slots as availability
              join pilotoki_private.tournament_pool_planning_slots(target_tournament.id) as generated
                on generated.play_date = availability.play_date
               and generated.starts_at = availability.starts_at
               and generated.ends_at = availability.ends_at
               and generated.phase = 'pools'
              where availability.tournament_id = target_tournament.id
                and availability.team_id = team.id
                and not exists (
                  select 1
                  from public.tournament_match_planning as occupied
                  join public.tournaments as other_tournament on other_tournament.id = occupied.tournament_id
                  join public.tournament_matches as other_match on other_match.id = occupied.match_id
                    and other_match.tournament_id = other_tournament.id
                  join public.tournament_team_players as other_player
                    on other_player.tournament_id = other_tournament.id
                   and other_player.team_id in (other_match.team_a_id, other_match.team_b_id)
                  join public.tournament_team_players as current_player
                    on current_player.tournament_id = target_tournament.id
                   and current_player.team_id = team.id
                  left join public.tournament_external_player_identities as current_identity
                    on current_identity.id = current_player.external_identity_id
                   and current_identity.status = 'verified'
                  left join public.tournament_external_player_identities as other_identity
                    on other_identity.id = other_player.external_identity_id
                   and other_identity.status = 'verified'
                  where other_tournament.club_id = target_club_id
                    and other_tournament.id <> target_tournament.id
                    and other_tournament.status not in ('cancelled', 'archived')
                    and occupied.play_date = availability.play_date
                    and occupied.starts_at < availability.ends_at
                    and occupied.ends_at > availability.starts_at
                    and (
                      current_player.member_id = other_player.member_id
                      or current_player.external_identity_id = other_player.external_identity_id
                      or current_identity.profile_id = other_identity.profile_id
                    )
                )
            )
          )
          order by team.id
        ),
        '[]'::jsonb
      )
      from public.tournament_teams as team
      where team.tournament_id = target_tournament.id
        and team.status = 'accepted'
    ),
    'matches', (
      select coalesce(
        jsonb_agg(
          jsonb_build_object(
            'id', match.id,
            'pool_id', match.pool_id,
            'series_id', match.series_id,
            'team_a_id', match.team_a_id,
            'team_b_id', match.team_b_id,
            'display_order', match.display_order
          )
          order by pool.series_id, pool.display_order, match.display_order
        ),
        '[]'::jsonb
      )
      from public.tournament_matches as match
      join public.tournament_pools as pool on pool.id = match.pool_id
        and pool.tournament_id = target_tournament.id
      where match.tournament_id = target_tournament.id
    ),
    'planning', (
      select coalesce(
        jsonb_agg(
          jsonb_build_object(
            'match_id', planning.match_id,
            'slot_id', concat(
              planning.resource_id,
              '|', planning.play_date,
              '|', planning.starts_at,
              '|', planning.ends_at
            ),
            'source', planning.source
          )
          order by planning.play_date, planning.starts_at, planning.resource_id
        ),
        '[]'::jsonb
      )
      from public.tournament_match_planning as planning
      join public.reservable_resources as resource on resource.id = planning.resource_id
        and resource.club_id = target_club_id
      join public.tournament_matches as match on match.id = planning.match_id
        and match.tournament_id = target_tournament.id
      where planning.tournament_id = target_tournament.id
    ),
    'player_identities', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'team_id', player.team_id,
        'keys', pilotoki_private.operational_planning_team_keys(target_club_id,player.team_id)
      )), '[]'::jsonb)
      from public.tournament_team_players player
      join public.tournament_teams team on team.id = player.team_id
        and team.tournament_id = target_tournament.id
        and team.status = 'accepted'
      left join public.tournament_external_player_identities identity
        on identity.id = player.external_identity_id and identity.status = 'verified'
      where player.tournament_id = target_tournament.id
    )
  );
end;
$function$;

CREATE OR REPLACE FUNCTION public.admin_get_tournament_planning_workspace_for_club(target_club_id uuid, target_tournament_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  target_tournament public.tournaments;
begin
  perform pilotoki_private.require_shared_tournament_module(target_tournament_id, 'tournamentPlanning');
  if auth.uid() is null or target_club_id is null or not coalesce((public.can_administer_club(target_club_id, 'tournaments.manage') or pilotoki_private.has_active_platform_lease(auth.uid(), target_club_id)), false) then
    raise exception 'Forbidden' using errcode = '42501';
  end if;

  select tournament.*
  into target_tournament
  from public.tournaments as tournament
  where tournament.id = target_tournament_id
    and tournament.club_id = target_club_id;

  if target_tournament.id is null then
    raise exception 'Tournament not found' using errcode = 'P0002';
  end if;

  if target_tournament.status not in ('pools_validated', 'planning_generated') then
    raise exception 'Tournament planning is not available at this stage'
      using errcode = 'P0001';
  end if;

  return jsonb_build_object(
    'tournament', jsonb_build_object(
      'id', target_tournament.id,
      'name', target_tournament.name,
      'status', target_tournament.status,
      'starts_on', target_tournament.starts_on,
      'ends_on', target_tournament.ends_on,
      'pool_starts_on', target_tournament.pool_starts_on,
      'pool_ends_on', target_tournament.pool_ends_on,
      'finals_starts_on', target_tournament.finals_starts_on,
      'finals_ends_on', target_tournament.finals_ends_on,
      'slot_duration_minutes', target_tournament.slot_duration_minutes,
      'minimum_rest_minutes', 1440
    ),
    'external_player_commitments', pilotoki_private.operational_external_player_commitments(target_club_id,target_tournament.id),
    'series', (
      select coalesce(
        jsonb_agg(
          jsonb_build_object(
            'id', series.id,
            'name', series.name,
            'color', series.color,
            'pool_ends_on_override', series.pool_ends_on_override,
            'display_order', series.display_order
          )
          order by series.display_order, series.name
        ),
        '[]'::jsonb
      )
      from public.tournament_series as series
      where series.tournament_id = target_tournament.id
        and series.enabled
    ),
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
      join public.reservable_resources as resource
        on resource.id = selected.resource_id
       and resource.club_id = target_club_id
      where selected.tournament_id = target_tournament.id
    ),
    'slots', (
      select coalesce(
        jsonb_agg(
          jsonb_build_object(
            'id', concat(
              selected.resource_id,
              '|', generated.play_date,
              '|', generated.starts_at,
              '|', generated.ends_at
            ),
            'resource_id', selected.resource_id,
            'resource_name', resource.name,
            'date', generated.play_date,
            'starts_at', generated.starts_at,
            'ends_at', generated.ends_at,
            'absolute_start_minute', extract(epoch from ((generated.play_date+generated.starts_at) at time zone resource.timezone))/60,
            'absolute_end_minute', extract(epoch from ((generated.play_date+generated.ends_at) at time zone resource.timezone))/60
          )
          order by generated.play_date, generated.starts_at, selected.display_order
        ),
        '[]'::jsonb
      )
      from pilotoki_private.tournament_pool_planning_slots(target_tournament.id) as generated
      cross join public.tournament_resources as selected
      join public.reservable_resources as resource
        on resource.id = selected.resource_id
       and resource.club_id = target_club_id
      where selected.tournament_id = target_tournament.id
        and generated.phase = 'pools'
        and not exists (
          select 1
          from public.tournament_match_planning as occupied
          join public.tournaments as other_tournament on other_tournament.id = occupied.tournament_id
          where other_tournament.club_id = target_club_id
            and other_tournament.id <> target_tournament.id
            and other_tournament.status not in ('cancelled', 'archived')
            and occupied.resource_id = selected.resource_id
            and occupied.play_date = generated.play_date
            and occupied.starts_at < generated.ends_at
            and occupied.ends_at > generated.starts_at
        )
    ),
    'teams', (
      select coalesce(
        jsonb_agg(
          jsonb_build_object(
            'id', team.id,
            'players', (
              select coalesce(
                jsonb_agg(
                  jsonb_build_object(
                    'nickname', player.nickname, 'first_name', player.first_name,
                    'last_name', player.last_name,
                    'role', player.role
                  )
                  order by player.display_order
                ),
                '[]'::jsonb
              )
              from public.tournament_team_players as player
              where player.team_id = team.id
                and player.tournament_id = target_tournament.id
            )
          )
          order by team.registered_at, team.id
        ),
        '[]'::jsonb
      )
      from public.tournament_teams as team
      where team.tournament_id = target_tournament.id
        and team.status = 'accepted'
    ),
    'availability', (
      select coalesce(
        jsonb_agg(
          jsonb_build_object(
            'team_id', team.id,
            'slots', (
              select coalesce(
                jsonb_agg(
                  jsonb_build_object(
                    'date', availability.play_date,
                    'starts_at', availability.starts_at,
                    'ends_at', availability.ends_at
                  )
                  order by availability.play_date, availability.starts_at
                ),
                '[]'::jsonb
              )
              from public.tournament_team_availability_slots as availability
              join pilotoki_private.tournament_pool_planning_slots(target_tournament.id) as generated
                on generated.play_date = availability.play_date
               and generated.starts_at = availability.starts_at
               and generated.ends_at = availability.ends_at
               and generated.phase = 'pools'
              where availability.tournament_id = target_tournament.id
                and availability.team_id = team.id
                and not exists (
                  select 1
                  from public.tournament_match_planning as occupied
                  join public.tournaments as other_tournament on other_tournament.id = occupied.tournament_id
                  join public.tournament_matches as other_match on other_match.id = occupied.match_id
                    and other_match.tournament_id = other_tournament.id
                  join public.tournament_team_players as other_player
                    on other_player.tournament_id = other_tournament.id
                   and other_player.team_id in (other_match.team_a_id, other_match.team_b_id)
                  join public.tournament_team_players as current_player
                    on current_player.tournament_id = target_tournament.id
                   and current_player.team_id = team.id
                  left join public.tournament_external_player_identities as current_identity
                    on current_identity.id = current_player.external_identity_id
                   and current_identity.status = 'verified'
                  left join public.tournament_external_player_identities as other_identity
                    on other_identity.id = other_player.external_identity_id
                   and other_identity.status = 'verified'
                  where other_tournament.club_id = target_club_id
                    and other_tournament.id <> target_tournament.id
                    and other_tournament.status not in ('cancelled', 'archived')
                    and occupied.play_date = availability.play_date
                    and occupied.starts_at < availability.ends_at
                    and occupied.ends_at > availability.starts_at
                    and (
                      current_player.member_id = other_player.member_id
                      or current_player.external_identity_id = other_player.external_identity_id
                      or current_identity.profile_id = other_identity.profile_id
                    )
                )
            )
          )
          order by team.id
        ),
        '[]'::jsonb
      )
      from public.tournament_teams as team
      where team.tournament_id = target_tournament.id
        and team.status = 'accepted'
    ),
    'matches', (
      select coalesce(
        jsonb_agg(
          jsonb_build_object(
            'id', match.id,
            'pool_id', match.pool_id,
            'series_id', match.series_id,
            'team_a_id', match.team_a_id,
            'team_b_id', match.team_b_id,
            'display_order', match.display_order
          )
          order by pool.series_id, pool.display_order, match.display_order
        ),
        '[]'::jsonb
      )
      from public.tournament_matches as match
      join public.tournament_pools as pool on pool.id = match.pool_id
        and pool.tournament_id = target_tournament.id
      where match.tournament_id = target_tournament.id
    ),
    'planning', (
      select coalesce(
        jsonb_agg(
          jsonb_build_object(
            'match_id', planning.match_id,
            'slot_id', concat(
              planning.resource_id,
              '|', planning.play_date,
              '|', planning.starts_at,
              '|', planning.ends_at
            ),
            'source', planning.source
          )
          order by planning.play_date, planning.starts_at, planning.resource_id
        ),
        '[]'::jsonb
      )
      from public.tournament_match_planning as planning
      join public.reservable_resources as resource on resource.id = planning.resource_id
        and resource.club_id = target_club_id
      join public.tournament_matches as match on match.id = planning.match_id
        and match.tournament_id = target_tournament.id
      where planning.tournament_id = target_tournament.id
    ),
    'player_identities', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'team_id', player.team_id,
        'keys', pilotoki_private.operational_planning_team_keys(target_club_id,player.team_id)
      )), '[]'::jsonb)
      from public.tournament_team_players player
      join public.tournament_teams team on team.id = player.team_id
        and team.tournament_id = target_tournament.id
        and team.status = 'accepted'
      left join public.tournament_external_player_identities identity
        on identity.id = player.external_identity_id and identity.status = 'verified'
      where player.tournament_id = target_tournament.id
    )
  );
end;
$function$;

