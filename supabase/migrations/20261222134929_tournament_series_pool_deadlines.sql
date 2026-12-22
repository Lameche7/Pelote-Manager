-- Per-series pool deadlines, for the operational tournament planner only.
-- NULL inherits the public tournament deadline; registration windows are unchanged.
alter table public.tournament_series add column if not exists pool_ends_on_override date;

create or replace function pilotoki_private.tournament_series_pool_end(target_tournament_id uuid, target_series_id uuid)
returns date language sql stable set search_path = '' as $$
  select coalesce(s.pool_ends_on_override, t.pool_ends_on)
  from public.tournaments t
  join public.tournament_series s on s.tournament_id = t.id
  where t.id = target_tournament_id and s.id = target_series_id
$$;

-- Reuse actual generated/declared slot sources, including ordinary finals slots.
-- The maximum is a workspace bound, NOT permission for each individual match.
create or replace function pilotoki_private.tournament_pool_planning_slots(target_tournament_id uuid)
returns table(play_date date, starts_at time, ends_at time, phase text)
language sql stable set search_path = '' as $$
  with limits as (
    select t.id, t.pool_starts_on, t.pool_ends_on,
      coalesce(max(coalesce(s.pool_ends_on_override, t.pool_ends_on)), t.pool_ends_on) as latest
    from public.tournaments t
    left join public.tournament_series s on s.tournament_id=t.id and s.enabled
    where t.id=target_tournament_id
    group by t.id, t.pool_starts_on, t.pool_ends_on
  )
  select distinct g.play_date, g.starts_at, g.ends_at, 'pools'::text
  from limits l cross join lateral public.tournament_generated_slots(l.id) g
  where g.play_date between l.pool_starts_on and l.latest
    and (g.phase='pools'
      or (g.phase='finals' and g.play_date>l.pool_ends_on
        and not exists (
          select 1 from public.tournament_final_event_slots special
          where special.tournament_id=l.id and special.play_date=g.play_date
            and special.starts_at<g.ends_at and special.ends_at>g.starts_at
        )))
$$;
revoke all on function pilotoki_private.tournament_series_pool_end(uuid,uuid) from public, anon, authenticated;
revoke all on function pilotoki_private.tournament_pool_planning_slots(uuid) from public, anon, authenticated;

create or replace function public.admin_update_tournament_series_pool_deadlines(
  target_tournament_id uuid, payload jsonb, target_club_id uuid default null
)
returns void language plpgsql security definer set search_path = '' as $$
declare
  resolved_club_id uuid;
  target_tournament public.tournaments;
  item jsonb;
  target_series public.tournament_series;
  requested_date date;
  previous_date date;
  effective_date date;
  seen_ids uuid[] := '{}'::uuid[];
  changes jsonb := '[]'::jsonb;
begin
  if auth.uid() is null then raise exception 'Forbidden' using errcode='42501'; end if;
  if target_club_id is null then
    resolved_club_id := public.admin_current_club_id();
    if resolved_club_id is null or not coalesce(public.has_club_permission(resolved_club_id,'tournaments.manage'),false) then
      raise exception 'Forbidden' using errcode='42501';
    end if;
  else
    resolved_club_id := target_club_id;
    if not coalesce(public.can_administer_club(resolved_club_id,'tournaments.manage')
      or pilotoki_private.has_active_platform_lease(auth.uid(),resolved_club_id),false) then
      raise exception 'Forbidden' using errcode='42501';
    end if;
  end if;
  select t.* into target_tournament from public.tournaments t
    where t.id=target_tournament_id and t.club_id=resolved_club_id for update;
  if not found then raise exception 'Tournament not found' using errcode='P0002'; end if;
  perform pilotoki_private.require_shared_tournament_module(target_tournament_id,'tournamentPlanning');
  if target_tournament.status not in ('pools_validated','planning_generated') then
    raise exception 'Tournament planning is not editable at this stage' using errcode='P0001';
  end if;
  if payload is null or jsonb_typeof(payload)<>'array' then
    raise exception 'Tournament pool deadline is invalid' using errcode='22023';
  end if;
  for item in select value from jsonb_array_elements(payload) loop
    select s.* into target_series from public.tournament_series s
      where s.tournament_id=target_tournament_id and s.enabled and s.id=(item->>'id')::uuid for update;
    if not found or target_series.id=any(seen_ids) or not (item ? 'previous' and item ? 'pool_ends_on_override') then
      raise exception 'Tournament pool deadline is invalid' using errcode='22023';
    end if;
    seen_ids := array_append(seen_ids,target_series.id);
    requested_date := nullif(item->>'pool_ends_on_override','')::date;
    previous_date := nullif(item->>'previous','')::date;
    if target_series.pool_ends_on_override is distinct from previous_date then
      raise exception 'Tournament pool deadlines changed' using errcode='P0001';
    end if;
    if requested_date is not null and (not isfinite(requested_date)
       or requested_date < target_tournament.pool_starts_on
       or requested_date > least(target_tournament.ends_on, coalesce(target_tournament.finals_ends_on - 1,target_tournament.ends_on))) then
      raise exception 'Tournament pool deadline is invalid' using errcode='22023';
    end if;
    if requested_date is not distinct from previous_date then continue; end if;
    effective_date := coalesce(requested_date,target_tournament.pool_ends_on);
    if exists (
      select 1 from public.tournament_match_planning p
      join public.tournament_matches m on m.id=p.match_id
      where p.tournament_id=target_tournament_id and m.series_id=target_series.id
        and ((m.phase='pools' and p.play_date>effective_date)
          or (m.phase='finals' and p.play_date<=effective_date))
    ) or exists (
      select 1 from public.tournament_final_planning_nodes n
      where n.tournament_id=target_tournament_id and n.series_id=target_series.id and n.play_date<=effective_date
    ) then
      raise exception 'Tournament pool deadlines invalidate saved planning' using errcode='P0001';
    end if;
    update public.tournament_series set pool_ends_on_override=requested_date where id=target_series.id;
    changes := changes || jsonb_build_array(jsonb_build_object('id',target_series.id,'previous',previous_date,'next',requested_date));
  end loop;
  if cardinality(seen_ids)<>(select count(*) from public.tournament_series s where s.tournament_id=target_tournament_id and s.enabled) then
    raise exception 'Tournament pool deadline is invalid' using errcode='22023';
  end if;
  if jsonb_array_length(changes)>0 then
    insert into public.tournament_audit_log(tournament_id,action,before_status,after_status,payload,created_by)
      values(target_tournament_id,'pool_deadlines_updated',target_tournament.status,target_tournament.status,jsonb_build_object('changes',changes),auth.uid());
  end if;
end;
$$;
revoke all on function public.admin_update_tournament_series_pool_deadlines(uuid,jsonb,uuid) from public, anon, authenticated;
grant execute on function public.admin_update_tournament_series_pool_deadlines(uuid,jsonb,uuid) to authenticated;

-- Every actual placement (including later reports and exceptional manual final slots)
-- observes the configured series deadline. No override means legacy behaviour.
create or replace function pilotoki_private.guard_series_pool_deadline()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  deadline date;
  match_phase text;
  series_key uuid;
begin
  select m.phase,m.series_id,
    case when s.pool_ends_on_override is not null or exists (
      select 1 from public.tournament_series x where x.tournament_id=m.tournament_id and x.pool_ends_on_override is not null
    ) then coalesce(s.pool_ends_on_override,t.pool_ends_on) else null end
  into match_phase,series_key,deadline
  from public.tournament_matches m join public.tournament_series s on s.id=m.series_id
  join public.tournaments t on t.id=m.tournament_id
  where m.id=new.match_id and m.tournament_id=new.tournament_id;
  if deadline is not null and ((match_phase='pools' and new.play_date>deadline)
      or (match_phase='finals' and new.play_date<=deadline)) then
    raise exception 'Tournament planning exceeds series pool deadline' using errcode='22023';
  end if;
  -- Extending pools must not allow them to collide with the finals of another series.
  if exists (select 1 from public.tournament_series s where s.tournament_id=new.tournament_id and s.pool_ends_on_override is not null)
    and (exists (
      select 1 from public.tournament_match_planning p join public.tournament_matches m on m.id=p.match_id
      where p.tournament_id=new.tournament_id and p.match_id<>new.match_id
        and m.phase<>match_phase and p.resource_id=new.resource_id and p.play_date=new.play_date
        and p.starts_at<new.ends_at and p.ends_at>new.starts_at
    ) or (match_phase='pools' and exists (
      select 1 from public.tournament_final_planning_nodes n
      where n.tournament_id=new.tournament_id and n.resource_id=new.resource_id
        and n.play_date=new.play_date and n.starts_at<new.ends_at and n.ends_at>new.starts_at
    ))) then
    raise exception 'Tournament pools and finals overlap' using errcode='22023';
  end if;
  return new;
end;
$$;
create trigger tournament_series_pool_deadline_guard
before insert or update of match_id,tournament_id,play_date,starts_at,ends_at,resource_id
on public.tournament_match_planning for each row execute function pilotoki_private.guard_series_pool_deadline();

create or replace function pilotoki_private.guard_series_final_node_deadline()
returns trigger language plpgsql security definer set search_path = '' as $$
declare deadline date;
begin
  if new.play_date is null then return new; end if;
  select s.pool_ends_on_override into deadline from public.tournament_series s
    where s.id=new.series_id and s.tournament_id=new.tournament_id;
  if deadline is not null and new.play_date<=deadline then
    raise exception 'Tournament planning exceeds series pool deadline' using errcode='22023';
  end if;
  if exists (select 1 from public.tournament_series s where s.tournament_id=new.tournament_id and s.pool_ends_on_override is not null)
    and exists (
      select 1 from public.tournament_match_planning p join public.tournament_matches m on m.id=p.match_id
      where p.tournament_id=new.tournament_id and m.phase='pools'
        and p.resource_id=new.resource_id and p.play_date=new.play_date and p.starts_at<new.ends_at and p.ends_at>new.starts_at
    ) then
    raise exception 'Tournament pools and finals overlap' using errcode='22023';
  end if;
  return new;
end;
$$;
create trigger tournament_series_final_node_deadline_guard
before insert or update of series_id,tournament_id,play_date,starts_at,ends_at,resource_id
on public.tournament_final_planning_nodes for each row execute function pilotoki_private.guard_series_final_node_deadline();
revoke all on function pilotoki_private.guard_series_pool_deadline() from public, anon, authenticated;
revoke all on function pilotoki_private.guard_series_final_node_deadline() from public, anon, authenticated;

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
      'minimum_rest_minutes', 0
    ),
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
            'ends_at', generated.ends_at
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
        'keys', array_remove(array[
          case when player.member_id is not null then 'member:' || player.member_id::text end,
          case when player.external_identity_id is not null then 'external:' || player.external_identity_id::text end,
          case when identity.profile_id is not null then 'profile:' || identity.profile_id::text end,
          pilotoki_private.planning_registration_player_key(target_club_id,player.first_name,player.last_name,player.phone)
        ], null)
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
$function$
;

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
      'minimum_rest_minutes', 0
    ),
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
            'ends_at', generated.ends_at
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
        'keys', array_remove(array[
          case when player.member_id is not null then 'member:' || player.member_id::text end,
          case when player.external_identity_id is not null then 'external:' || player.external_identity_id::text end,
          case when identity.profile_id is not null then 'profile:' || identity.profile_id::text end,
          pilotoki_private.planning_registration_player_key(target_club_id,player.first_name,player.last_name,player.phone)
        ], null)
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
$function$
;

CREATE OR REPLACE FUNCTION public.admin_save_tournament_planning(target_tournament_id uuid, payload jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  target_club_id uuid := public.admin_current_club_id();
  target_tournament public.tournaments;
  planning_values jsonb := coalesce(payload->'planning', '[]'::jsonb);
  planning_item jsonb;
  target_match public.tournament_matches;
  target_match_id uuid;
  target_resource_id uuid;
  target_play_date date;
  target_starts_at time;
  target_ends_at time;
  target_source text;
  expected_count integer;
  assigned_count integer := 0;
  seen_match_ids uuid[] := '{}'::uuid[];
  seen_slot_keys text[] := '{}'::text[];
  seen_team_slot_keys text[] := '{}'::text[];
  slot_key text;
  team_key_a text;
  team_key_b text;
  previous_status public.tournament_status;
begin
  perform pilotoki_private.require_shared_tournament_module(target_tournament_id, 'tournamentPlanning');
  if not public.has_club_permission(target_club_id, 'tournaments.manage') then
    raise exception 'Forbidden' using errcode = '42501';
  end if;

  select tournament.*
  into target_tournament
  from public.tournaments as tournament
  where tournament.id = target_tournament_id
    and tournament.club_id = target_club_id
  for update;

  if target_tournament.id is null then
    raise exception 'Tournament not found' using errcode = 'P0002';
  end if;

  if target_tournament.status not in ('pools_validated', 'planning_generated') then
    raise exception 'Tournament planning is not editable at this stage'
      using errcode = 'P0001';
  end if;

  if jsonb_typeof(planning_values) <> 'array' then
    raise exception 'Tournament planning payload is invalid' using errcode = '22023';
  end if;

  select count(*)::integer
  into expected_count
  from public.tournament_matches as match
  where match.tournament_id = target_tournament.id;

  if expected_count = 0 then
    raise exception 'Tournament matches have not been prepared' using errcode = 'P0001';
  end if;

  for planning_item in
    select value from jsonb_array_elements(planning_values)
  loop
    target_match_id := nullif(planning_item->>'match_id', '')::uuid;
    target_resource_id := nullif(planning_item->>'resource_id', '')::uuid;
    target_play_date := nullif(planning_item->>'play_date', '')::date;
    target_starts_at := nullif(planning_item->>'starts_at', '')::time;
    target_ends_at := nullif(planning_item->>'ends_at', '')::time;
    target_source := coalesce(nullif(planning_item->>'source', ''), 'generated');

    if target_match_id is null
      or target_resource_id is null
      or target_play_date is null
      or target_starts_at is null
      or target_ends_at is null
      or target_ends_at <= target_starts_at
      or target_source not in ('generated', 'manual')
      or target_match_id = any(seen_match_ids) then
      raise exception 'Tournament planning payload is invalid' using errcode = '22023';
    end if;

    select match.*
    into target_match
    from public.tournament_matches as match
    where match.id = target_match_id
      and match.tournament_id = target_tournament.id;

    if target_match.id is null then
      raise exception 'Tournament planning match is invalid' using errcode = '22023';
    end if;

    if not exists (
      select 1
      from public.tournament_resources as selected
      where selected.tournament_id = target_tournament.id
        and selected.resource_id = target_resource_id
    ) then
      raise exception 'Tournament planning resource is invalid' using errcode = '22023';
    end if;

    if target_play_date > pilotoki_private.tournament_series_pool_end(target_tournament.id,target_match.series_id) then
      raise exception 'Tournament planning exceeds series pool deadline' using errcode='22023';
    end if;

    if not exists (
      select 1
      from pilotoki_private.tournament_pool_planning_slots(target_tournament.id) as generated
      where generated.phase = 'pools'
        and generated.play_date = target_play_date
        and generated.starts_at = target_starts_at
        and generated.ends_at = target_ends_at
    ) then
      raise exception 'Tournament planning slot is invalid' using errcode = '22023';
    end if;

    if not exists (
      select 1
      from public.tournament_team_availability_slots as availability
      where availability.tournament_id = target_tournament.id
        and availability.team_id = target_match.team_a_id
        and availability.play_date = target_play_date
        and availability.starts_at = target_starts_at
        and availability.ends_at = target_ends_at
    ) or not exists (
      select 1
      from public.tournament_team_availability_slots as availability
      where availability.tournament_id = target_tournament.id
        and availability.team_id = target_match.team_b_id
        and availability.play_date = target_play_date
        and availability.starts_at = target_starts_at
        and availability.ends_at = target_ends_at
    ) then
      raise exception 'Tournament planning violates team availability'
        using errcode = 'P0001';
    end if;

    slot_key := concat(target_resource_id, '|', target_play_date, '|', target_starts_at);
    team_key_a := concat(target_match.team_a_id, '|', target_play_date, '|', target_starts_at);
    team_key_b := concat(target_match.team_b_id, '|', target_play_date, '|', target_starts_at);

    if slot_key = any(seen_slot_keys)
      or team_key_a = any(seen_team_slot_keys)
      or team_key_b = any(seen_team_slot_keys) then
      raise exception 'Tournament planning contains a conflict'
        using errcode = 'P0001';
    end if;

    seen_match_ids := array_append(seen_match_ids, target_match_id);
    seen_slot_keys := array_append(seen_slot_keys, slot_key);
    seen_team_slot_keys := array_append(seen_team_slot_keys, team_key_a);
    seen_team_slot_keys := array_append(seen_team_slot_keys, team_key_b);
    assigned_count := assigned_count + 1;
  end loop;

  if assigned_count <> expected_count then
    raise exception 'Every tournament match must be scheduled exactly once'
      using errcode = 'P0001';
  end if;

  delete from public.tournament_match_planning
  where tournament_id = target_tournament.id;

  update public.tournament_matches
  set status = 'to_schedule', updated_at = now()
  where tournament_id = target_tournament.id;

  for planning_item in
    select value from jsonb_array_elements(planning_values)
  loop
    target_match_id := (planning_item->>'match_id')::uuid;
    target_resource_id := (planning_item->>'resource_id')::uuid;
    target_play_date := (planning_item->>'play_date')::date;
    target_starts_at := (planning_item->>'starts_at')::time;
    target_ends_at := (planning_item->>'ends_at')::time;
    target_source := coalesce(nullif(planning_item->>'source', ''), 'generated');

    insert into public.tournament_match_planning (
      match_id,
      tournament_id,
      resource_id,
      play_date,
      starts_at,
      ends_at,
      source,
      updated_at
    )
    values (
      target_match_id,
      target_tournament.id,
      target_resource_id,
      target_play_date,
      target_starts_at,
      target_ends_at,
      target_source,
      now()
    );

    update public.tournament_matches
    set status = 'scheduled', updated_at = now()
    where id = target_match_id;
  end loop;

  previous_status := target_tournament.status;

  update public.tournaments
  set
    status = 'planning_generated',
    updated_by = auth.uid(),
    updated_at = now()
  where id = target_tournament.id;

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
    case
      when previous_status = 'planning_generated' then 'planning_regenerated'
      else 'planning_generated'
    end,
    previous_status,
    'planning_generated',
    jsonb_build_object('match_count', assigned_count),
    auth.uid()
  );
end;
$function$
;

CREATE OR REPLACE FUNCTION public.admin_save_tournament_planning_for_club(target_club_id uuid, target_tournament_id uuid, payload jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  target_tournament public.tournaments;
  planning_values jsonb := coalesce(payload->'planning', '[]'::jsonb);
  planning_item jsonb;
  target_match public.tournament_matches;
  target_match_id uuid;
  target_resource_id uuid;
  target_play_date date;
  target_starts_at time;
  target_ends_at time;
  target_source text;
  expected_count integer;
  assigned_count integer := 0;
  seen_match_ids uuid[] := '{}'::uuid[];
  seen_slot_keys text[] := '{}'::text[];
  seen_team_slot_keys text[] := '{}'::text[];
  slot_key text;
  team_key_a text;
  team_key_b text;
  previous_status public.tournament_status;
begin
  perform pilotoki_private.require_shared_tournament_module(target_tournament_id, 'tournamentPlanning');
  if auth.uid() is null or target_club_id is null or not coalesce((public.can_administer_club(target_club_id, 'tournaments.manage') or pilotoki_private.has_active_platform_lease(auth.uid(), target_club_id)), false) then
    raise exception 'Forbidden' using errcode = '42501';
  end if;

  select tournament.*
  into target_tournament
  from public.tournaments as tournament
  where tournament.id = target_tournament_id
    and tournament.club_id = target_club_id
  for update;

  if target_tournament.id is null then
    raise exception 'Tournament not found' using errcode = 'P0002';
  end if;

  if target_tournament.status not in ('pools_validated', 'planning_generated') then
    raise exception 'Tournament planning is not editable at this stage'
      using errcode = 'P0001';
  end if;

  -- Serialize scoped planning saves for this club, including different tournaments.
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('pilotoki:club-planning:' || target_club_id::text, 0));

  if jsonb_typeof(planning_values) <> 'array' then
    raise exception 'Tournament planning payload is invalid' using errcode = '22023';
  end if;

  select count(*)::integer
  into expected_count
  from public.tournament_matches as match
  where match.tournament_id = target_tournament.id;

  if expected_count = 0 then
    raise exception 'Tournament matches have not been prepared' using errcode = 'P0001';
  end if;

  for planning_item in
    select value from jsonb_array_elements(planning_values)
  loop
    target_match_id := nullif(planning_item->>'match_id', '')::uuid;
    target_resource_id := nullif(planning_item->>'resource_id', '')::uuid;
    target_play_date := nullif(planning_item->>'play_date', '')::date;
    target_starts_at := nullif(planning_item->>'starts_at', '')::time;
    target_ends_at := nullif(planning_item->>'ends_at', '')::time;
    target_source := coalesce(nullif(planning_item->>'source', ''), 'generated');

    if target_match_id is null
      or target_resource_id is null
      or target_play_date is null
      or target_starts_at is null
      or target_ends_at is null
      or target_ends_at <= target_starts_at
      or target_source not in ('generated', 'manual')
      or target_match_id = any(seen_match_ids) then
      raise exception 'Tournament planning payload is invalid' using errcode = '22023';
    end if;

    select match.*
    into target_match
    from public.tournament_matches as match
    where match.id = target_match_id
      and match.tournament_id = target_tournament.id;

    if target_match.id is null then
      raise exception 'Tournament planning match is invalid' using errcode = '22023';
    end if;

    if not exists (
      select 1
      from public.tournament_resources as selected
      join public.reservable_resources as resource on resource.id = selected.resource_id
        and resource.club_id = target_club_id
      where selected.tournament_id = target_tournament.id
        and selected.resource_id = target_resource_id
    ) then
      raise exception 'Tournament planning resource is invalid' using errcode = '22023';
    end if;

    if target_play_date > pilotoki_private.tournament_series_pool_end(target_tournament.id,target_match.series_id) then
      raise exception 'Tournament planning exceeds series pool deadline' using errcode='22023';
    end if;

    if not exists (
      select 1
      from pilotoki_private.tournament_pool_planning_slots(target_tournament.id) as generated
      where generated.phase = 'pools'
        and generated.play_date = target_play_date
        and generated.starts_at = target_starts_at
        and generated.ends_at = target_ends_at
    ) then
      raise exception 'Tournament planning slot is invalid' using errcode = '22023';
    end if;

    if not exists (
      select 1
      from public.tournament_team_availability_slots as availability
      where availability.tournament_id = target_tournament.id
        and availability.team_id = target_match.team_a_id
        and availability.play_date = target_play_date
        and availability.starts_at = target_starts_at
        and availability.ends_at = target_ends_at
    ) or not exists (
      select 1
      from public.tournament_team_availability_slots as availability
      where availability.tournament_id = target_tournament.id
        and availability.team_id = target_match.team_b_id
        and availability.play_date = target_play_date
        and availability.starts_at = target_starts_at
        and availability.ends_at = target_ends_at
    ) then
      raise exception 'Tournament planning violates team availability'
        using errcode = 'P0001';
    end if;

    -- Compare actual intervals, not only identical start times.
    if exists (
      select 1
      from public.tournament_match_planning as other_plan
      join public.tournaments as other_tournament on other_tournament.id = other_plan.tournament_id
      join public.tournament_matches as other_match on other_match.id = other_plan.match_id
        and other_match.tournament_id = other_tournament.id
      where other_tournament.club_id = target_club_id
        and other_tournament.id <> target_tournament.id
        and other_tournament.status not in ('cancelled', 'archived')
        and other_plan.play_date = target_play_date
        and other_plan.starts_at < target_ends_at
        and other_plan.ends_at > target_starts_at
        and (
          other_plan.resource_id = target_resource_id
          or exists (
            select 1
            from public.tournament_team_players as current_player
            join public.tournament_team_players as other_player
              on other_player.tournament_id = other_tournament.id
             and other_player.team_id in (other_match.team_a_id, other_match.team_b_id)
            left join public.tournament_external_player_identities as current_identity
              on current_identity.id = current_player.external_identity_id
             and current_identity.status = 'verified'
            left join public.tournament_external_player_identities as other_identity
              on other_identity.id = other_player.external_identity_id
             and other_identity.status = 'verified'
            where current_player.tournament_id = target_tournament.id
              and current_player.team_id in (target_match.team_a_id, target_match.team_b_id)
              and (
                current_player.member_id = other_player.member_id
                or current_player.external_identity_id = other_player.external_identity_id
                or current_identity.profile_id = other_identity.profile_id
              )
          )
        )
    ) then
      raise exception 'Tournament planning conflicts with another tournament'
        using errcode = 'P0001';
    end if;

    slot_key := concat(target_resource_id, '|', target_play_date, '|', target_starts_at);
    team_key_a := concat(target_match.team_a_id, '|', target_play_date, '|', target_starts_at);
    team_key_b := concat(target_match.team_b_id, '|', target_play_date, '|', target_starts_at);

    if slot_key = any(seen_slot_keys)
      or team_key_a = any(seen_team_slot_keys)
      or team_key_b = any(seen_team_slot_keys) then
      raise exception 'Tournament planning contains a conflict'
        using errcode = 'P0001';
    end if;

    seen_match_ids := array_append(seen_match_ids, target_match_id);
    seen_slot_keys := array_append(seen_slot_keys, slot_key);
    seen_team_slot_keys := array_append(seen_team_slot_keys, team_key_a);
    seen_team_slot_keys := array_append(seen_team_slot_keys, team_key_b);
    assigned_count := assigned_count + 1;
  end loop;

  if assigned_count <> expected_count then
    raise exception 'Every tournament match must be scheduled exactly once'
      using errcode = 'P0001';
  end if;

  delete from public.tournament_match_planning
  where tournament_id = target_tournament.id;

  update public.tournament_matches
  set status = 'to_schedule', updated_at = now()
  where tournament_id = target_tournament.id;

  for planning_item in
    select value from jsonb_array_elements(planning_values)
  loop
    target_match_id := (planning_item->>'match_id')::uuid;
    target_resource_id := (planning_item->>'resource_id')::uuid;
    target_play_date := (planning_item->>'play_date')::date;
    target_starts_at := (planning_item->>'starts_at')::time;
    target_ends_at := (planning_item->>'ends_at')::time;
    target_source := coalesce(nullif(planning_item->>'source', ''), 'generated');

    insert into public.tournament_match_planning (
      match_id,
      tournament_id,
      resource_id,
      play_date,
      starts_at,
      ends_at,
      source,
      updated_at
    )
    values (
      target_match_id,
      target_tournament.id,
      target_resource_id,
      target_play_date,
      target_starts_at,
      target_ends_at,
      target_source,
      now()
    );

    update public.tournament_matches
    set status = 'scheduled', updated_at = now()
    where id = target_match_id;
  end loop;

  previous_status := target_tournament.status;

  update public.tournaments
  set
    status = 'planning_generated',
    updated_by = auth.uid(),
    updated_at = now()
  where id = target_tournament.id;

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
    case
      when previous_status = 'planning_generated' then 'planning_regenerated'
      else 'planning_generated'
    end,
    previous_status,
    'planning_generated',
    jsonb_build_object('match_count', assigned_count),
    auth.uid()
  );
end;
$function$
;

CREATE OR REPLACE FUNCTION public.admin_get_tournament_final_full_planning_workspace(target_tournament_id uuid)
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

  return jsonb_build_object(
    'tournament', jsonb_build_object(
      'id', target_tournament.id,
      'name', target_tournament.name,
      'finals_starts_on', target_tournament.finals_starts_on,
      'finals_ends_on', target_tournament.finals_ends_on,
      'minimum_rest_minutes', 0
    ),
    'series', coalesce((
      select jsonb_agg(
        jsonb_build_object(
          'id', series.id,
          'name', series.name,
          'color', series.color,
          'pool_ends_on_override', series.pool_ends_on_override,
          'display_order', series.display_order,
          'qualifier_count', (
            select count(*)::integer
            from public.tournament_final_seeds as seed
            where seed.tournament_id = target_tournament.id
              and seed.series_id = series.id
          ),
          'seeds', coalesce((
            select jsonb_agg(
              jsonb_build_object(
                'seed', seed.seed,
                'team_id', seed.team_id,
                'team_label', public.tournament_team_public_label(seed.team_id)
              )
              order by seed.seed
            )
            from public.tournament_final_seeds as seed
            where seed.tournament_id = target_tournament.id
              and seed.series_id = series.id
          ), '[]'::jsonb)
        )
        order by series.display_order, series.name
      )
      from public.tournament_series as series
      where series.tournament_id = target_tournament.id
        and series.enabled
        and exists (
          select 1
          from public.tournament_final_seeds as seed
          where seed.tournament_id = target_tournament.id
            and seed.series_id = series.id
        )
    ), '[]'::jsonb),
    'resources', coalesce((
      select jsonb_agg(
        jsonb_build_object(
          'id', resource.id,
          'name', resource.name,
          'display_order', selected.display_order
        )
        order by selected.display_order, resource.name
      )
      from public.tournament_resources as selected
      join public.reservable_resources as resource
        on resource.id = selected.resource_id
      where selected.tournament_id = target_tournament.id
    ), '[]'::jsonb),
    'slots', coalesce((
      select jsonb_agg(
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
          'ends_at', generated.ends_at
        )
        order by generated.play_date, generated.starts_at, selected.display_order
      )
      from public.tournament_generated_slots(target_tournament.id) as generated
      cross join public.tournament_resources as selected
      join public.reservable_resources as resource
        on resource.id = selected.resource_id
      where selected.tournament_id = target_tournament.id
        and generated.phase = 'finals'
        and not exists (
          select 1 from public.tournament_match_planning p join public.tournament_matches m on m.id=p.match_id
          where p.tournament_id=target_tournament.id and m.phase='pools'
            and p.resource_id=selected.resource_id and p.play_date=generated.play_date
            and p.starts_at<generated.ends_at and p.ends_at>generated.starts_at
        )
    ), '[]'::jsonb),
    'availability', coalesce((
      select jsonb_agg(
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
            join public.tournament_generated_slots(target_tournament.id) as generated
              on generated.play_date = availability.play_date
             and generated.starts_at = availability.starts_at
             and generated.ends_at = availability.ends_at
             and generated.phase = 'finals'
            where availability.tournament_id = target_tournament.id
              and availability.team_id = team.id
          )
        )
        order by team.id
      )
      from public.tournament_teams as team
      where team.tournament_id = target_tournament.id
        and team.status = 'accepted'
    ), '[]'::jsonb),
    'nodes', coalesce((
      select jsonb_agg(
        jsonb_build_object(
          'series_id', node.series_id,
          'round', node.round,
          'round_number', node.round_number,
          'display_order', node.display_order,
          'resource_id', node.resource_id,
          'play_date', node.play_date,
          'starts_at', node.starts_at,
          'ends_at', node.ends_at,
          'source', node.source,
          'actual_match_id', match.id,
          'team_a_id', match.team_a_id,
          'team_a_label', case
            when match.id is null then null
            else public.tournament_team_public_label(match.team_a_id)
          end,
          'team_b_id', match.team_b_id,
          'team_b_label', case
            when match.id is null then null
            else public.tournament_team_public_label(match.team_b_id)
          end,
          'result_status', result.status,
          'published', event_link.match_id is not null,
          'actual_match_planned', match_planning.match_id is not null,
          'needs_manual', (
            match.id is not null
            and node.resource_id is not null
            and match_planning.match_id is null
            and result.status is distinct from 'validated'
            and event_link.match_id is null
          )
        )
        order by series.display_order, node.round_number, node.display_order
      )
      from public.tournament_final_planning_nodes as node
      join public.tournament_series as series on series.id = node.series_id
      left join public.tournament_matches as match
        on match.tournament_id = node.tournament_id
       and match.series_id = node.series_id
       and match.phase = 'finals'
       and match.final_round_number = node.round_number
       and match.display_order = node.display_order
      left join public.tournament_match_results as result
        on result.match_id = match.id
      left join public.tournament_match_events as event_link
        on event_link.match_id = match.id
      left join public.tournament_match_planning as match_planning
        on match_planning.match_id = match.id
      where node.tournament_id = target_tournament.id
    ), '[]'::jsonb)
  );
end;
$function$
;

CREATE OR REPLACE FUNCTION public.admin_get_tournament_final_planning_workspace(target_tournament_id uuid)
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

  if not exists (
    select 1 from public.tournament_final_seeds as seed
    where seed.tournament_id = target_tournament.id
  ) then
    raise exception 'Tournament final stage has not been generated'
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
      'minimum_rest_minutes', 0
    ),
    'series', coalesce((
      select jsonb_agg(
        jsonb_build_object(
          'id', series.id,
          'name', series.name,
          'color', series.color,
          'pool_ends_on_override', series.pool_ends_on_override,
          'display_order', series.display_order
        ) order by series.display_order, series.name
      )
      from public.tournament_series as series
      where series.tournament_id = target_tournament.id
        and series.enabled
    ), '[]'::jsonb),
    'resources', coalesce((
      select jsonb_agg(
        jsonb_build_object(
          'id', resource.id,
          'name', resource.name,
          'display_order', selected.display_order
        ) order by selected.display_order, resource.name
      )
      from public.tournament_resources as selected
      join public.reservable_resources as resource on resource.id = selected.resource_id
      where selected.tournament_id = target_tournament.id
    ), '[]'::jsonb),
    'slots', coalesce((
      select jsonb_agg(
        jsonb_build_object(
          'id', concat(selected.resource_id, '|', generated.play_date, '|', generated.starts_at, '|', generated.ends_at),
          'resource_id', selected.resource_id,
          'resource_name', resource.name,
          'date', generated.play_date,
          'starts_at', generated.starts_at,
          'ends_at', generated.ends_at
        ) order by generated.play_date, generated.starts_at, selected.display_order
      )
      from public.tournament_generated_slots(target_tournament.id) as generated
      cross join public.tournament_resources as selected
      join public.reservable_resources as resource on resource.id = selected.resource_id
      where selected.tournament_id = target_tournament.id
        and generated.phase = 'finals'
        and not exists (
          select 1 from public.tournament_match_planning p join public.tournament_matches m on m.id=p.match_id
          where p.tournament_id=target_tournament.id and m.phase='pools'
            and p.resource_id=selected.resource_id and p.play_date=generated.play_date
            and p.starts_at<generated.ends_at and p.ends_at>generated.starts_at
        )
    ), '[]'::jsonb),
    'teams', coalesce((
      select jsonb_agg(
        jsonb_build_object(
          'id', team.id,
          'players', (
            select coalesce(jsonb_agg(
              jsonb_build_object('nickname', player.nickname, 'first_name', player.first_name, 'last_name', player.last_name, 'role', player.role)
              order by player.display_order
            ), '[]'::jsonb)
            from public.tournament_team_players as player
            where player.team_id = team.id
          )
        ) order by team.registered_at, team.id
      )
      from public.tournament_teams as team
      where team.tournament_id = target_tournament.id
        and team.status = 'accepted'
    ), '[]'::jsonb),
    'availability', coalesce((
      select jsonb_agg(
        jsonb_build_object(
          'team_id', team.id,
          'slots', (
            select coalesce(jsonb_agg(
              jsonb_build_object('date', availability.play_date, 'starts_at', availability.starts_at, 'ends_at', availability.ends_at)
              order by availability.play_date, availability.starts_at
            ), '[]'::jsonb)
            from public.tournament_team_availability_slots as availability
            join public.tournament_generated_slots(target_tournament.id) as generated
              on generated.play_date = availability.play_date
             and generated.starts_at = availability.starts_at
             and generated.ends_at = availability.ends_at
             and generated.phase = 'finals'
            where availability.tournament_id = target_tournament.id
              and availability.team_id = team.id
          )
        ) order by team.id
      )
      from public.tournament_teams as team
      where team.tournament_id = target_tournament.id
        and team.status = 'accepted'
    ), '[]'::jsonb),
    'matches', coalesce((
      select jsonb_agg(
        jsonb_build_object(
          'id', match.id,
          'pool_id', '',
          'series_id', match.series_id,
          'team_a_id', match.team_a_id,
          'team_b_id', match.team_b_id,
          'display_order', match.display_order,
          'final_round', match.final_round
        ) order by series.display_order, match.final_round_number, match.display_order
      )
      from public.tournament_matches as match
      join public.tournament_series as series on series.id = match.series_id
      where match.tournament_id = target_tournament.id
        and match.phase = 'finals'
        and not exists (
          select 1 from public.tournament_match_results as result
          where result.match_id = match.id and result.status = 'validated'
        )
        and match.final_round_number = (
          select max(current_match.final_round_number)
          from public.tournament_matches as current_match
          where current_match.tournament_id = match.tournament_id
            and current_match.series_id = match.series_id
            and current_match.phase = 'finals'
        )
    ), '[]'::jsonb),
    'planning', coalesce((
      select jsonb_agg(
        jsonb_build_object(
          'match_id', planning.match_id,
          'slot_id', concat(planning.resource_id, '|', planning.play_date, '|', planning.starts_at, '|', planning.ends_at),
          'source', planning.source
        ) order by planning.play_date, planning.starts_at, planning.resource_id
      )
      from public.tournament_match_planning as planning
      join public.tournament_matches as match on match.id = planning.match_id
      where planning.tournament_id = target_tournament.id
        and match.phase = 'finals'
        and not exists (
          select 1 from public.tournament_match_results as result
          where result.match_id = match.id and result.status = 'validated'
        )
    ), '[]'::jsonb)
  );
end;
$function$
;

CREATE OR REPLACE FUNCTION public.auto_assign_ready_tournament_final_slots(target_tournament_id uuid, target_series_id uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  target_tournament public.tournaments;
  entry record;
  candidate record;
  existing_plan public.tournament_match_planning;
  previous_fraction integer;
  current_fraction integer;
  earliest_date date;
  latest_date date;
  placed integer := 0;
begin
  select * into target_tournament from public.tournaments
  where id=target_tournament_id and finals_auto_advance_enabled
  for update;
  if not found then return 0; end if;

  for entry in
    select m.*,n.round as node_round,n.source as node_source,
      n.play_date as preferred_date,n.starts_at as preferred_start,
      n.resource_id as preferred_resource
    from public.tournament_matches m
    left join public.tournament_final_planning_nodes n
      on n.tournament_id=m.tournament_id and n.series_id=m.series_id
      and n.round_number=m.final_round_number and n.display_order=m.display_order
    where m.tournament_id=target_tournament_id and m.series_id=target_series_id
      and m.phase='finals' and m.final_round_number>0
      and m.team_a_id is not null and m.team_b_id is not null
      and not exists (
        select 1 from public.tournament_match_events link where link.match_id=m.id
      )
      and not exists (
        select 1 from public.tournament_match_results result
        where result.match_id=m.id and result.status='validated'
      )
    order by m.final_round_number,m.display_order
  loop
    select * into existing_plan from public.tournament_match_planning
    where match_id=entry.id;
    -- An initial published bracket preview may also carry source='manual'.
    -- Only an explicitly audited administrator decision is authoritative.
    if existing_plan.match_id is not null and existing_plan.source='manual'
       and (entry.final_round='final'
         or public.tournament_final_plan_is_confirmed_manual(entry.id)) then
      continue;
    end if;

    current_fraction:=case entry.final_round
      when 'preliminary' then 4 when 'round_of_32' then 8
      when 'round_of_16' then 11 when 'quarterfinal' then 18
      when 'semifinal' then 24 when 'final' then 26 else 26 end;

    select case previous.round
      when 'preliminary' then 4 when 'round_of_32' then 8
      when 'round_of_16' then 11 when 'quarterfinal' then 18
      when 'semifinal' then 24 else 0 end
    into previous_fraction
    from public.tournament_final_planning_nodes previous
    where previous.tournament_id=entry.tournament_id
      and previous.series_id=entry.series_id
      and previous.round_number<entry.final_round_number
    order by previous.round_number desc
    limit 1;
    previous_fraction:=coalesce(previous_fraction,0);
    if target_tournament.finals_starts_on is null
       or target_tournament.finals_ends_on is null then
      continue;
    end if;

    earliest_date:=target_tournament.finals_starts_on
      + floor((target_tournament.finals_ends_on-target_tournament.finals_starts_on)
        * previous_fraction::numeric/26)::integer
      + case when previous_fraction=0 then 0 else 1 end;
    latest_date:=target_tournament.finals_starts_on
      + floor((target_tournament.finals_ends_on-target_tournament.finals_starts_on)
        * current_fraction::numeric/26)::integer;
    if entry.final_round='final' then
      earliest_date:=target_tournament.finals_ends_on;
      latest_date:=target_tournament.finals_ends_on;
    end if;

    select slot.play_date,slot.starts_at,slot.ends_at,
      selected.resource_id,resource.timezone
    into candidate
    from public.tournament_generated_slots(target_tournament_id) slot
    join public.tournament_resources selected
      on selected.tournament_id=target_tournament_id
    join public.reservable_resources resource
      on resource.id=selected.resource_id and resource.club_id=target_tournament.club_id
    where slot.phase='finals'
      and slot.play_date between earliest_date and latest_date
      and not exists (select 1 from public.tournament_series s where s.id=entry.series_id
        and s.pool_ends_on_override is not null and slot.play_date<=s.pool_ends_on_override)
      and public.tournament_planning_starts_at(slot.play_date,slot.starts_at,resource.timezone)>now()
      and exists (
        select 1 from public.tournament_team_availability_slots a
        where a.tournament_id=target_tournament_id
          and a.team_id=entry.team_a_id
          and a.play_date=slot.play_date
          and a.starts_at=slot.starts_at and a.ends_at=slot.ends_at
      )
      and exists (
        select 1 from public.tournament_team_availability_slots b
        where b.tournament_id=target_tournament_id
          and b.team_id=entry.team_b_id
          and b.play_date=slot.play_date
          and b.starts_at=slot.starts_at and b.ends_at=slot.ends_at
      )
      and not exists (
        select 1 from public.calendar_occupations occ
        where occ.resource_id=selected.resource_id and occ.cancelled_at is null
          and occ.starts_at<public.tournament_planning_starts_at(
            slot.play_date,slot.ends_at,resource.timezone)
          and occ.ends_at>public.tournament_planning_starts_at(
            slot.play_date,slot.starts_at,resource.timezone)
      )
      -- Bracket placeholders are not court bookings, but their slot keys
      -- still occupy tournament_final_planning_nodes_slot_unique. Skip
      -- another node's slot before writing the candidate to avoid rolling
      -- back the entire progression (including match and admin notice).
      and not exists (
        select 1 from public.tournament_final_planning_nodes reserved_node
        where reserved_node.tournament_id=target_tournament_id
          and reserved_node.resource_id=selected.resource_id
          and reserved_node.play_date=slot.play_date
          and reserved_node.starts_at<slot.ends_at
          and reserved_node.ends_at>slot.starts_at
          and not (
            reserved_node.series_id=entry.series_id
            and reserved_node.round_number=entry.final_round_number
            and reserved_node.display_order=entry.display_order
          )
      )
      and not exists (
        select 1 from public.tournament_match_planning other
        where other.match_id<>entry.id and other.resource_id=selected.resource_id
          and other.play_date=slot.play_date
          and other.starts_at<slot.ends_at and other.ends_at>slot.starts_at
          and (exists(select 1 from public.tournament_match_events published
                      where published.match_id=other.match_id)
               or public.tournament_final_plan_is_confirmed_manual(other.match_id))
      )
      and not exists (
        select 1 from public.tournament_match_planning other
        join public.tournament_matches other_match on other_match.id=other.match_id
        where other.match_id<>entry.id and other.tournament_id=target_tournament_id
          and (entry.team_a_id in (other_match.team_a_id,other_match.team_b_id)
            or entry.team_b_id in (other_match.team_a_id,other_match.team_b_id))
          and other.play_date=slot.play_date
          and other.starts_at<slot.ends_at and other.ends_at>slot.starts_at
          and (exists(select 1 from public.tournament_match_events published
                      where published.match_id=other.match_id)
               or public.tournament_final_plan_is_confirmed_manual(other.match_id))
      )
      and not exists (
        select 1 from public.tournament_matches previous
        join public.tournament_match_planning previous_plan on previous_plan.match_id=previous.id
        join public.reservable_resources previous_resource on previous_resource.id=previous_plan.resource_id
        where previous.tournament_id=target_tournament_id
          and previous.series_id=entry.series_id and previous.phase='finals'
          and (exists(select 1 from public.tournament_match_events published
                      where published.match_id=previous.id)
               or public.tournament_final_plan_is_confirmed_manual(previous.id))
          and public.tournament_final_node_depends_on(
            entry.series_id,entry.final_round_number,entry.display_order,
            previous.final_round_number,previous.display_order
          )
          and public.tournament_planning_starts_at(
            previous_plan.play_date,previous_plan.ends_at,previous_resource.timezone
          )>=public.tournament_planning_starts_at(
            slot.play_date,slot.starts_at,resource.timezone
          )
      )
      -- An unresolved node is merely a bracket position, not a reservation.
      -- Previously published match occupations remain protected above.
    order by
      case when entry.preferred_date=slot.play_date
        and entry.preferred_start=slot.starts_at
        and entry.preferred_resource=selected.resource_id then 0 else 1 end,
      slot.play_date,slot.starts_at,selected.display_order
    limit 1;
    if candidate.resource_id is null then
      delete from public.tournament_match_planning p
      where p.match_id=entry.id and
        (p.source='generated' or
         (p.source='manual' and not public.tournament_final_plan_is_confirmed_manual(entry.id)));
      update public.tournament_final_planning_nodes n
      set resource_id=null,play_date=null,starts_at=null,ends_at=null,
        source=null,updated_at=now()
      where n.tournament_id=target_tournament_id and n.series_id=entry.series_id
        and n.round_number=entry.final_round_number
        and n.display_order=entry.display_order
        and (n.source='generated' or
             (n.source='manual' and not public.tournament_final_plan_is_confirmed_manual(entry.id)));
      update public.tournament_matches set status='to_schedule',updated_at=now()
      where id=entry.id and status='scheduled'
        and not exists(select 1 from public.tournament_match_events e where e.match_id=entry.id);
      continue;
    end if;

    insert into public.tournament_match_planning (
      match_id,tournament_id,resource_id,play_date,starts_at,ends_at,source,updated_at
    ) values (
      entry.id,target_tournament_id,candidate.resource_id,
      candidate.play_date,candidate.starts_at,candidate.ends_at,'generated',now()
    ) on conflict(match_id) do update set
      resource_id=excluded.resource_id,play_date=excluded.play_date,
      starts_at=excluded.starts_at,ends_at=excluded.ends_at,
      source='generated',updated_at=now();

    update public.tournament_final_planning_nodes
    set resource_id=candidate.resource_id,
      play_date=candidate.play_date,starts_at=candidate.starts_at,
      ends_at=candidate.ends_at,source='generated',updated_at=now()
    where tournament_id=target_tournament_id
      and series_id=entry.series_id
      and round_number=entry.final_round_number
      and display_order=entry.display_order
      and (source is distinct from 'manual'
           or not public.tournament_final_plan_is_confirmed_manual(entry.id));
    update public.tournament_matches set status='scheduled',updated_at=now()
    where id=entry.id and status='to_schedule';
    placed:=placed+1;
  end loop;
  return placed;
end;
$function$
;

CREATE OR REPLACE FUNCTION public.tournament_match_reschedule_latest_play_date(target_match_id uuid)
 RETURNS date
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  target_match public.tournament_matches%rowtype;
  general_deadline date;
  dependent_deadline date;
begin
  select m.* into target_match from public.tournament_matches m where m.id = target_match_id;
  if target_match.id is null then return null; end if;

  if target_match.phase='pools' then
    return pilotoki_private.tournament_series_pool_end(target_match.tournament_id,target_match.series_id);
  end if;
  general_deadline := public.tournament_final_reschedule_last_play_date(
    target_match.tournament_id, target_match.final_round
  );
  if target_match.phase = 'finals' and target_match.final_round_number is not null then
    select min(node.play_date - 1)
    into dependent_deadline
    from public.tournament_final_planning_nodes node
    where node.tournament_id = target_match.tournament_id
      and node.series_id = target_match.series_id
      and node.play_date is not null
      and node.round_number > target_match.final_round_number
      and public.tournament_final_node_depends_on(
        target_match.series_id, node.round_number, node.display_order,
        target_match.final_round_number, target_match.display_order
      );
  end if;

  if general_deadline is null then return dependent_deadline; end if;
  if dependent_deadline is null then return general_deadline; end if;
  return least(general_deadline, dependent_deadline);
end;
$function$
;

CREATE OR REPLACE FUNCTION public.get_my_tournament_reschedule_options_engine(target_match_id uuid, requester_team_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  target_match public.tournament_matches%rowtype;
  target_planning public.tournament_match_planning%rowtype;
  target_tournament public.tournaments%rowtype;
  target_resource public.reservable_resources%rowtype;
  opponent_team_id uuid;
  requester_label text;
  opponent_label text;
  original_starts_at timestamptz;
begin
  if auth.uid() is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;

  select match.*
  into target_match
  from public.tournament_matches as match
  where match.id = target_match_id;

  if target_match.id is null then
    raise exception 'Tournament match not found' using errcode = 'P0002';
  end if;

  if requester_team_id not in (target_match.team_a_id, target_match.team_b_id)
    or not public.tournament_profile_can_act_for_team(requester_team_id, auth.uid()) then
    raise exception 'Tournament team cannot request this reschedule'
      using errcode = '42501';
  end if;

  select tournament.*
  into target_tournament
  from public.tournaments as tournament
  where tournament.id = target_match.tournament_id;

  if target_tournament.id is null
    or target_tournament.status not in ('planning_published', 'in_progress') then
    raise exception 'Tournament reschedule is not available at this stage'
      using errcode = 'P0001';
  end if;

  select planning.*
  into target_planning
  from public.tournament_match_planning as planning
  where planning.match_id = target_match.id;

  if target_planning.match_id is null then
    raise exception 'Tournament match is not scheduled' using errcode = 'P0001';
  end if;

  select resource.*
  into target_resource
  from public.reservable_resources as resource
  where resource.id = target_planning.resource_id;

  if target_resource.id is null then
    raise exception 'Tournament match resource is invalid' using errcode = 'P0001';
  end if;

  if not exists (
    select 1
    from public.tournament_match_events as link
    join public.events as event on event.id = link.event_id
    where link.match_id = target_match.id
      and event.publication_status = 'published'
  ) then
    raise exception 'Tournament match is not published' using errcode = 'P0001';
  end if;

  if exists (
    select 1
    from public.tournament_match_results as result
    where result.match_id = target_match.id
  ) then
    raise exception 'Tournament match already has a result' using errcode = 'P0001';
  end if;

  original_starts_at := public.tournament_planning_starts_at(
    target_planning.play_date,
    target_planning.starts_at,
    target_resource.timezone
  );

  if original_starts_at <= now() then
    raise exception 'Tournament match has already started' using errcode = 'P0001';
  end if;

  opponent_team_id := case
    when target_match.team_a_id = requester_team_id then target_match.team_b_id
    else target_match.team_a_id
  end;
  requester_label := public.tournament_team_public_label(requester_team_id);
  opponent_label := public.tournament_team_public_label(opponent_team_id);

  return jsonb_build_object(
    'match', jsonb_build_object(
      'id', target_match.id,
      'phase', target_match.phase,
      'requester_team_id', requester_team_id,
      'requester_label', requester_label,
      'opponent_team_id', opponent_team_id,
      'opponent_label', opponent_label,
      'resource_id', target_planning.resource_id,
      'resource_name', target_resource.name,
      'play_date', target_planning.play_date,
      'starts_at', target_planning.starts_at,
      'ends_at', target_planning.ends_at
    ),
    'policy', jsonb_build_object(
      'minimum_rest_enforced', false,
      'requester_may_take_extra_same_day_match', true,
      'other_teams_same_day_load_protected', true
    ),
    'free_slots', (
      with candidate_slots as (
        select
          selected.resource_id,
          resource.name as resource_name,
          resource.timezone as resource_timezone,
          generated.play_date,
          generated.starts_at,
          generated.ends_at,
          public.tournament_planning_starts_at(
            generated.play_date,
            generated.starts_at,
            resource.timezone
          ) as absolute_starts_at,
          public.tournament_planning_starts_at(
            generated.play_date,
            generated.ends_at,
            resource.timezone
          ) as absolute_ends_at
        from (
          select * from pilotoki_private.tournament_pool_planning_slots(target_tournament.id) where target_match.phase='pools'
          union all
          select * from public.tournament_generated_slots(target_tournament.id) where target_match.phase='finals' and phase='finals'
        ) as generated
        join public.tournament_resources as selected
          on selected.tournament_id = target_tournament.id
        join public.reservable_resources as resource
          on resource.id = selected.resource_id
         and resource.is_active
        where generated.phase = target_match.phase
          and (target_match.phase <> 'pools' or generated.play_date <= pilotoki_private.tournament_series_pool_end(target_tournament.id,target_match.series_id))
          and not exists (select 1 from public.tournament_series s where s.id=target_match.series_id
            and s.pool_ends_on_override is not null and target_match.phase='finals' and generated.play_date<=s.pool_ends_on_override)
      ),
      measured as (
        select
          candidate.*,
          (
            select count(*)::integer
            from public.tournament_matches as other_match
            join public.tournament_match_planning as other_planning
              on other_planning.match_id = other_match.id
            where other_match.tournament_id = target_tournament.id
              and other_match.id <> target_match.id
              and requester_team_id in (other_match.team_a_id, other_match.team_b_id)
              and other_planning.play_date = target_planning.play_date
          ) as requester_original_other_matches,
          (
            select count(*)::integer
            from public.tournament_matches as other_match
            join public.tournament_match_planning as other_planning
              on other_planning.match_id = other_match.id
            where other_match.tournament_id = target_tournament.id
              and other_match.id <> target_match.id
              and requester_team_id in (other_match.team_a_id, other_match.team_b_id)
              and other_planning.play_date = candidate.play_date
          ) as requester_target_other_matches,
          (
            select count(*)::integer
            from public.tournament_matches as other_match
            join public.tournament_match_planning as other_planning
              on other_planning.match_id = other_match.id
            where other_match.tournament_id = target_tournament.id
              and other_match.id <> target_match.id
              and opponent_team_id in (other_match.team_a_id, other_match.team_b_id)
              and other_planning.play_date = target_planning.play_date
          ) as opponent_original_other_matches,
          (
            select count(*)::integer
            from public.tournament_matches as other_match
            join public.tournament_match_planning as other_planning
              on other_planning.match_id = other_match.id
            where other_match.tournament_id = target_tournament.id
              and other_match.id <> target_match.id
              and opponent_team_id in (other_match.team_a_id, other_match.team_b_id)
              and other_planning.play_date = candidate.play_date
          ) as opponent_target_other_matches,
          exists (
            select 1
            from public.tournament_team_availability_slots as availability
            where availability.team_id = requester_team_id
          ) as requester_has_availability,
          exists (
            select 1
            from public.tournament_team_availability_slots as availability
            where availability.team_id = requester_team_id
              and availability.play_date = candidate.play_date
              and availability.starts_at = candidate.starts_at
              and availability.ends_at = candidate.ends_at
          ) as requester_declared_available,
          exists (
            select 1
            from public.tournament_team_availability_slots as availability
            where availability.team_id = opponent_team_id
          ) as opponent_has_availability,
          exists (
            select 1
            from public.tournament_team_availability_slots as availability
            where availability.team_id = opponent_team_id
              and availability.play_date = candidate.play_date
              and availability.starts_at = candidate.starts_at
              and availability.ends_at = candidate.ends_at
          ) as opponent_declared_available
        from candidate_slots as candidate
        where candidate.absolute_starts_at > now()
          and not (
            candidate.resource_id = target_planning.resource_id
            and candidate.play_date = target_planning.play_date
            and candidate.starts_at = target_planning.starts_at
            and candidate.ends_at = target_planning.ends_at
          )
          and not exists (
            select 1
            from public.calendar_occupations as occupation
            where occupation.resource_id = candidate.resource_id
              and occupation.cancelled_at is null
              and occupation.starts_at < candidate.absolute_ends_at
              and occupation.ends_at > candidate.absolute_starts_at
              and occupation.id not in (
                select event_resource.calendar_occupation_id
                from public.tournament_match_events as own_link
                join public.event_resources as event_resource
                  on event_resource.event_id = own_link.event_id
                where own_link.match_id = target_match.id
                  and event_resource.calendar_occupation_id is not null
              )
          )
          and not exists (
            select 1
            from public.tournament_matches as other_match
            join public.tournament_match_planning as other_planning
              on other_planning.match_id = other_match.id
            where other_match.tournament_id = target_tournament.id
              and other_match.id <> target_match.id
              and (
                requester_team_id in (other_match.team_a_id, other_match.team_b_id)
                or opponent_team_id in (other_match.team_a_id, other_match.team_b_id)
              )
              and other_planning.play_date = candidate.play_date
              and other_planning.starts_at < candidate.ends_at
              and other_planning.ends_at > candidate.starts_at
          )
      ),
      eligible as (
        select
          measured.*,
          greatest(
            measured.requester_target_other_matches
              - measured.requester_original_other_matches,
            0
          ) as requester_day_penalty,
          measured.requester_has_availability
            and not measured.requester_declared_available
            as requester_outside_declared_availability
        from measured
        where measured.opponent_target_other_matches
              <= measured.opponent_original_other_matches
          and (
            target_match.phase = 'finals'
            or not measured.opponent_has_availability
            or measured.opponent_declared_available
          )
      )
      select coalesce(
        jsonb_agg(
          jsonb_build_object(
            'kind', 'free_slot',
            'resource_id', eligible.resource_id,
            'resource_name', eligible.resource_name,
            'play_date', eligible.play_date,
            'starts_at', eligible.starts_at,
            'ends_at', eligible.ends_at,
            'requester_same_day_penalty', eligible.requester_day_penalty,
            'requester_outside_declared_availability',
              eligible.requester_outside_declared_availability,
            'opponent_availability_known', eligible.opponent_has_availability,
            'opponent_outside_declared_availability',
              eligible.opponent_has_availability and not eligible.opponent_declared_available,
            'preference', case
              when eligible.requester_day_penalty = 0
                and not eligible.requester_outside_declared_availability
                then 'recommended'
              else 'requester_compromise'
            end
          )
          order by
            eligible.requester_outside_declared_availability,
            eligible.requester_day_penalty,
            abs(eligible.play_date - target_planning.play_date),
            abs(extract(epoch from (eligible.starts_at - target_planning.starts_at))),
            eligible.play_date,
            eligible.starts_at,
            eligible.resource_name
        ),
        '[]'::jsonb
      )
      from eligible
    ),
    'swaps', (
      with swap_candidates as (
        select
          other_match.id as swap_match_id,
          other_match.team_a_id as swap_team_a_id,
          other_match.team_b_id as swap_team_b_id,
          public.tournament_team_public_label(other_match.team_a_id) as swap_team_a_label,
          public.tournament_team_public_label(other_match.team_b_id) as swap_team_b_label,
          other_planning.resource_id,
          other_resource.name as resource_name,
          other_resource.timezone as resource_timezone,
          other_planning.play_date,
          other_planning.starts_at,
          other_planning.ends_at,
          public.tournament_planning_starts_at(
            other_planning.play_date,
            other_planning.starts_at,
            other_resource.timezone
          ) as absolute_starts_at,
          public.tournament_planning_starts_at(
            other_planning.play_date,
            other_planning.ends_at,
            other_resource.timezone
          ) as absolute_ends_at
        from public.tournament_matches as other_match
        join public.tournament_match_planning as other_planning
          on other_planning.match_id = other_match.id
        join public.reservable_resources as other_resource
          on other_resource.id = other_planning.resource_id
        join public.tournament_match_events as other_link
          on other_link.match_id = other_match.id
        join public.events as other_event
          on other_event.id = other_link.event_id
         and other_event.publication_status = 'published'
        left join public.tournament_match_results as other_result
          on other_result.match_id = other_match.id
        where other_match.tournament_id = target_tournament.id
          and other_match.id <> target_match.id
          and other_match.phase = target_match.phase
          and (target_match.phase <> 'pools' or (
            other_planning.play_date <= pilotoki_private.tournament_series_pool_end(target_tournament.id,target_match.series_id)
            and target_planning.play_date <= pilotoki_private.tournament_series_pool_end(target_tournament.id,other_match.series_id)
          ))
          and not exists (select 1 from public.tournament_series s where s.id in (target_match.series_id,other_match.series_id)
            and target_match.phase='finals' and s.pool_ends_on_override is not null
            and ((s.id=target_match.series_id and other_planning.play_date<=s.pool_ends_on_override)
              or (s.id=other_match.series_id and target_planning.play_date<=s.pool_ends_on_override)))
          and other_result.id is null
          and requester_team_id not in (other_match.team_a_id, other_match.team_b_id)
          and opponent_team_id not in (other_match.team_a_id, other_match.team_b_id)
      ),
      measured as (
        select
          candidate.*,
          (
            select count(*)::integer
            from public.tournament_matches as other_match
            join public.tournament_match_planning as other_planning
              on other_planning.match_id = other_match.id
            where other_match.tournament_id = target_tournament.id
              and other_match.id not in (target_match.id, candidate.swap_match_id)
              and requester_team_id in (other_match.team_a_id, other_match.team_b_id)
              and other_planning.play_date = target_planning.play_date
          ) as requester_original_other_matches,
          (
            select count(*)::integer
            from public.tournament_matches as other_match
            join public.tournament_match_planning as other_planning
              on other_planning.match_id = other_match.id
            where other_match.tournament_id = target_tournament.id
              and other_match.id not in (target_match.id, candidate.swap_match_id)
              and requester_team_id in (other_match.team_a_id, other_match.team_b_id)
              and other_planning.play_date = candidate.play_date
          ) as requester_target_other_matches,
          (
            select count(*)::integer
            from public.tournament_matches as other_match
            join public.tournament_match_planning as other_planning
              on other_planning.match_id = other_match.id
            where other_match.tournament_id = target_tournament.id
              and other_match.id not in (target_match.id, candidate.swap_match_id)
              and opponent_team_id in (other_match.team_a_id, other_match.team_b_id)
              and other_planning.play_date = target_planning.play_date
          ) as opponent_original_other_matches,
          (
            select count(*)::integer
            from public.tournament_matches as other_match
            join public.tournament_match_planning as other_planning
              on other_planning.match_id = other_match.id
            where other_match.tournament_id = target_tournament.id
              and other_match.id not in (target_match.id, candidate.swap_match_id)
              and opponent_team_id in (other_match.team_a_id, other_match.team_b_id)
              and other_planning.play_date = candidate.play_date
          ) as opponent_target_other_matches,
          (
            select count(*)::integer
            from public.tournament_matches as other_match
            join public.tournament_match_planning as other_planning
              on other_planning.match_id = other_match.id
            where other_match.tournament_id = target_tournament.id
              and other_match.id not in (target_match.id, candidate.swap_match_id)
              and candidate.swap_team_a_id in (other_match.team_a_id, other_match.team_b_id)
              and other_planning.play_date = candidate.play_date
          ) as swap_a_original_other_matches,
          (
            select count(*)::integer
            from public.tournament_matches as other_match
            join public.tournament_match_planning as other_planning
              on other_planning.match_id = other_match.id
            where other_match.tournament_id = target_tournament.id
              and other_match.id not in (target_match.id, candidate.swap_match_id)
              and candidate.swap_team_a_id in (other_match.team_a_id, other_match.team_b_id)
              and other_planning.play_date = target_planning.play_date
          ) as swap_a_target_other_matches,
          (
            select count(*)::integer
            from public.tournament_matches as other_match
            join public.tournament_match_planning as other_planning
              on other_planning.match_id = other_match.id
            where other_match.tournament_id = target_tournament.id
              and other_match.id not in (target_match.id, candidate.swap_match_id)
              and candidate.swap_team_b_id in (other_match.team_a_id, other_match.team_b_id)
              and other_planning.play_date = candidate.play_date
          ) as swap_b_original_other_matches,
          (
            select count(*)::integer
            from public.tournament_matches as other_match
            join public.tournament_match_planning as other_planning
              on other_planning.match_id = other_match.id
            where other_match.tournament_id = target_tournament.id
              and other_match.id not in (target_match.id, candidate.swap_match_id)
              and candidate.swap_team_b_id in (other_match.team_a_id, other_match.team_b_id)
              and other_planning.play_date = target_planning.play_date
          ) as swap_b_target_other_matches,
          exists (
            select 1 from public.tournament_team_availability_slots as availability
            where availability.team_id = requester_team_id
          ) as requester_has_availability,
          exists (
            select 1 from public.tournament_team_availability_slots as availability
            where availability.team_id = requester_team_id
              and availability.play_date = candidate.play_date
              and availability.starts_at = candidate.starts_at
              and availability.ends_at = candidate.ends_at
          ) as requester_declared_available,
          exists (
            select 1 from public.tournament_team_availability_slots as availability
            where availability.team_id = opponent_team_id
          ) as opponent_has_availability,
          exists (
            select 1 from public.tournament_team_availability_slots as availability
            where availability.team_id = opponent_team_id
              and availability.play_date = candidate.play_date
              and availability.starts_at = candidate.starts_at
              and availability.ends_at = candidate.ends_at
          ) as opponent_declared_available,
          exists (
            select 1 from public.tournament_team_availability_slots as availability
            where availability.team_id = candidate.swap_team_a_id
          ) as swap_a_has_availability,
          exists (
            select 1 from public.tournament_team_availability_slots as availability
            where availability.team_id = candidate.swap_team_a_id
              and availability.play_date = target_planning.play_date
              and availability.starts_at = target_planning.starts_at
              and availability.ends_at = target_planning.ends_at
          ) as swap_a_declared_available,
          exists (
            select 1 from public.tournament_team_availability_slots as availability
            where availability.team_id = candidate.swap_team_b_id
          ) as swap_b_has_availability,
          exists (
            select 1 from public.tournament_team_availability_slots as availability
            where availability.team_id = candidate.swap_team_b_id
              and availability.play_date = target_planning.play_date
              and availability.starts_at = target_planning.starts_at
              and availability.ends_at = target_planning.ends_at
          ) as swap_b_declared_available
        from swap_candidates as candidate
        where candidate.absolute_starts_at > now()
          and not exists (
            select 1
            from public.tournament_matches as third_match
            join public.tournament_match_planning as third_planning
              on third_planning.match_id = third_match.id
            where third_match.tournament_id = target_tournament.id
              and third_match.id not in (target_match.id, candidate.swap_match_id)
              and (
                requester_team_id in (third_match.team_a_id, third_match.team_b_id)
                or opponent_team_id in (third_match.team_a_id, third_match.team_b_id)
              )
              and third_planning.play_date = candidate.play_date
              and third_planning.starts_at < candidate.ends_at
              and third_planning.ends_at > candidate.starts_at
          )
          and not exists (
            select 1
            from public.tournament_matches as third_match
            join public.tournament_match_planning as third_planning
              on third_planning.match_id = third_match.id
            where third_match.tournament_id = target_tournament.id
              and third_match.id not in (target_match.id, candidate.swap_match_id)
              and (
                candidate.swap_team_a_id in (third_match.team_a_id, third_match.team_b_id)
                or candidate.swap_team_b_id in (third_match.team_a_id, third_match.team_b_id)
              )
              and third_planning.play_date = target_planning.play_date
              and third_planning.starts_at < target_planning.ends_at
              and third_planning.ends_at > target_planning.starts_at
          )
          and not exists (
            select 1
            from public.calendar_occupations as occupation
            where occupation.resource_id = candidate.resource_id
              and occupation.cancelled_at is null
              and occupation.starts_at < candidate.absolute_ends_at
              and occupation.ends_at > candidate.absolute_starts_at
              and occupation.id not in (
                select event_resource.calendar_occupation_id
                from public.tournament_match_events as affected_link
                join public.event_resources as event_resource
                  on event_resource.event_id = affected_link.event_id
                where affected_link.match_id in (target_match.id, candidate.swap_match_id)
                  and event_resource.calendar_occupation_id is not null
              )
          )
          and not exists (
            select 1
            from public.calendar_occupations as occupation
            where occupation.resource_id = target_planning.resource_id
              and occupation.cancelled_at is null
              and occupation.starts_at < public.tournament_planning_starts_at(
                target_planning.play_date,
                target_planning.ends_at,
                target_resource.timezone
              )
              and occupation.ends_at > public.tournament_planning_starts_at(
                target_planning.play_date,
                target_planning.starts_at,
                target_resource.timezone
              )
              and occupation.id not in (
                select event_resource.calendar_occupation_id
                from public.tournament_match_events as affected_link
                join public.event_resources as event_resource
                  on event_resource.event_id = affected_link.event_id
                where affected_link.match_id in (target_match.id, candidate.swap_match_id)
                  and event_resource.calendar_occupation_id is not null
              )
          )
      ),
      eligible as (
        select
          measured.*,
          greatest(
            measured.requester_target_other_matches
              - measured.requester_original_other_matches,
            0
          ) as requester_day_penalty,
          measured.requester_has_availability
            and not measured.requester_declared_available
            as requester_outside_declared_availability
        from measured
        where measured.opponent_target_other_matches
              <= measured.opponent_original_other_matches
          and measured.swap_a_target_other_matches
              <= measured.swap_a_original_other_matches
          and measured.swap_b_target_other_matches
              <= measured.swap_b_original_other_matches
          and (
            not measured.opponent_has_availability
            or measured.opponent_declared_available
          )
          and (
            not measured.swap_a_has_availability
            or measured.swap_a_declared_available
          )
          and (
            not measured.swap_b_has_availability
            or measured.swap_b_declared_available
          )
      )
      select coalesce(
        jsonb_agg(
          jsonb_build_object(
            'kind', 'swap',
            'swap_match_id', eligible.swap_match_id,
            'swap_team_a_id', eligible.swap_team_a_id,
            'swap_team_b_id', eligible.swap_team_b_id,
            'swap_team_a_label', eligible.swap_team_a_label,
            'swap_team_b_label', eligible.swap_team_b_label,
            'resource_id', eligible.resource_id,
            'resource_name', eligible.resource_name,
            'play_date', eligible.play_date,
            'starts_at', eligible.starts_at,
            'ends_at', eligible.ends_at,
            'swap_moves_to_resource_id', target_planning.resource_id,
            'swap_moves_to_resource_name', target_resource.name,
            'swap_moves_to_play_date', target_planning.play_date,
            'swap_moves_to_starts_at', target_planning.starts_at,
            'swap_moves_to_ends_at', target_planning.ends_at,
            'requester_same_day_penalty', eligible.requester_day_penalty,
            'requester_outside_declared_availability',
              eligible.requester_outside_declared_availability,
            'preference', case
              when eligible.requester_day_penalty = 0
                and not eligible.requester_outside_declared_availability
                then 'recommended'
              else 'requester_compromise'
            end
          )
          order by
            eligible.requester_outside_declared_availability,
            eligible.requester_day_penalty,
            abs(eligible.play_date - target_planning.play_date),
            abs(extract(epoch from (eligible.starts_at - target_planning.starts_at))),
            eligible.play_date,
            eligible.starts_at,
            eligible.resource_name,
            eligible.swap_match_id
        ),
        '[]'::jsonb
      )
      from eligible
    )
  );
end;
$function$
;
