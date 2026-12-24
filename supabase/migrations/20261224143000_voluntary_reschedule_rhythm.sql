-- Published schedules: only actual simultaneous fixtures are impossible.
-- Resolve identities across the club's tournaments and use absolute timestamps.
create or replace function pilotoki_private.reschedule_player_slot_overlap(
  target_match_id uuid, ignored_match_id uuid, slot_resource_id uuid,
  slot_date date, slot_start time, slot_end time
)
returns boolean language sql stable set search_path='' as $$
  with proposed as materialized (
    select m.id,m.team_a_id,m.team_b_id,t.club_id,
      (slot_date+slot_start) at time zone r.timezone as starts_at,
      (slot_date+slot_end) at time zone r.timezone as ends_at,
      pilotoki_private.operational_planning_team_keys(t.club_id,m.team_a_id)
        ||pilotoki_private.operational_planning_team_keys(t.club_id,m.team_b_id) keys
    from public.tournament_matches m
    join public.tournaments t on t.id=m.tournament_id
    join public.reservable_resources r on r.id=slot_resource_id and r.club_id=t.club_id
    where m.id=target_match_id and t.status not in ('cancelled','archived')
  )
  select exists (
    select 1 from proposed c
    join public.tournaments t on t.club_id=c.club_id and t.status not in ('cancelled','archived')
    join public.tournament_match_planning p on p.tournament_id=t.id and p.play_date between slot_date-2 and slot_date+2
    join public.tournament_matches m on m.id=p.match_id and m.id<>c.id
      and (ignored_match_id is null or m.id<>ignored_match_id)
    join public.reservable_resources r on r.id=p.resource_id
    where ((p.play_date+p.starts_at) at time zone r.timezone)<c.ends_at
      and ((p.play_date+p.ends_at) at time zone r.timezone)>c.starts_at
      and (m.team_a_id in (c.team_a_id,c.team_b_id) or m.team_b_id in (c.team_a_id,c.team_b_id)
        or c.keys && (pilotoki_private.operational_planning_team_keys(c.club_id,m.team_a_id)
          ||pilotoki_private.operational_planning_team_keys(c.club_id,m.team_b_id)))
  )
$$;
revoke all on function pilotoki_private.reschedule_player_slot_overlap(uuid,uuid,uuid,date,time,time) from public,anon,authenticated;

-- Keep the existing club lock and deferred trigger. Initial planning and publication
-- still enforce the unchanged 24-hour rest rule; post-publication writes only
-- require that no player is booked in two overlapping fixtures.
create or replace function pilotoki_private.guard_operational_player_rest()
returns trigger language plpgsql security definer set search_path='' as $$
declare
  actual public.tournament_match_planning%rowtype;
  stage text;
begin
  select p.* into actual from public.tournament_match_planning p where p.match_id=new.match_id;
  if not found then return new; end if;
  select t.status::text into stage from public.tournaments t where t.id=actual.tournament_id;
  if stage in ('cancelled','archived') then return new; end if;
  if stage in ('planning_published','in_progress','completed') then
    if pilotoki_private.reschedule_player_slot_overlap(actual.match_id,null,actual.resource_id,
       actual.play_date,actual.starts_at,actual.ends_at) then
      raise exception 'Tournament player has overlapping fixtures' using errcode='23514';
    end if;
  elsif pilotoki_private.operational_player_rest_conflict(new.match_id) then
    raise exception 'Tournament player needs 24 hours of rest' using errcode='23514';
  end if;
  return new;
end;
$$;
revoke all on function pilotoki_private.guard_operational_player_rest() from public,anon,authenticated;

create or replace function pilotoki_private.shared_pool_reschedule_swap_allowed(first_match_id uuid, second_match_id uuid)
returns boolean language sql stable set search_path='' as $$
  with pair as (
    select a.id as first_id, b.id as second_id, t.club_id,
      a.team_a_id as a1, a.team_b_id as a2, b.team_a_id as b1, b.team_b_id as b2
    from public.tournament_matches a
    join public.tournament_matches b on b.id=second_match_id and b.tournament_id=a.tournament_id
    join public.tournaments t on t.id=a.tournament_id
    where a.id=first_match_id and a.id<>b.id
      and a.phase='pools' and b.phase='pools'
      and a.pool_id is not null and a.pool_id=b.pool_id
      and t.status not in ('cancelled','archived')
      and ((a.team_a_id in (b.team_a_id,b.team_b_id))::integer
         + (a.team_b_id in (b.team_a_id,b.team_b_id))::integer)=1
  ), projected as (
    select moves.match_id, pair.club_id, moves.team1, moves.team2, p.play_date,
      (p.play_date+p.starts_at) at time zone r.timezone as starts_at,
      (p.play_date+p.ends_at) at time zone r.timezone as ends_at,
      pilotoki_private.operational_planning_team_keys(pair.club_id,moves.team1)
        ||pilotoki_private.operational_planning_team_keys(pair.club_id,moves.team2) as keys
    from pair
    cross join lateral (values
      (pair.first_id,pair.second_id,pair.a1,pair.a2),
      (pair.second_id,pair.first_id,pair.b1,pair.b2)
    ) moves(match_id,slot_match_id,team1,team2)
    join public.tournament_match_planning p on p.match_id=moves.slot_match_id
    join public.reservable_resources r on r.id=p.resource_id and r.club_id=pair.club_id
  )
  select (select count(*)=2 from projected)
    and not exists (
      -- The common team may play both on the same day, but not simultaneously.
      select 1 from projected a join projected b on a.match_id<>b.match_id
      where a.starts_at < b.ends_at
        and a.ends_at > b.starts_at
    )
    and not exists (
      select 1 from projected c
      join public.tournaments t on t.club_id=c.club_id and t.status not in ('cancelled','archived')
      join public.tournament_match_planning p on p.tournament_id=t.id and p.play_date between c.play_date-2 and c.play_date+2
      join public.tournament_matches m on m.id=p.match_id and m.id not in (first_match_id,second_match_id)
      join public.reservable_resources r on r.id=p.resource_id
      where ((p.play_date+p.starts_at) at time zone r.timezone)<c.ends_at
        and ((p.play_date+p.ends_at) at time zone r.timezone)>c.starts_at
        and (m.team_a_id in (c.team1,c.team2) or m.team_b_id in (c.team1,c.team2)
          or c.keys && (pilotoki_private.operational_planning_team_keys(c.club_id,m.team_a_id)
            ||pilotoki_private.operational_planning_team_keys(c.club_id,m.team_b_id)))
    )
$$;
revoke all on function pilotoki_private.shared_pool_reschedule_swap_allowed(uuid,uuid) from public,anon,authenticated;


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
      'other_teams_same_day_load_protected', false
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
          and not pilotoki_private.reschedule_player_slot_overlap(
            target_match.id,null,candidate.resource_id,candidate.play_date,candidate.starts_at,candidate.ends_at)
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
        where (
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
          and case
            when requester_team_id in (other_match.team_a_id, other_match.team_b_id)
              or opponent_team_id in (other_match.team_a_id, other_match.team_b_id)
            then pilotoki_private.shared_pool_reschedule_swap_allowed(target_match.id,other_match.id)
            else true
          end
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
          and not pilotoki_private.reschedule_player_slot_overlap(
            target_match.id,candidate.swap_match_id,candidate.resource_id,candidate.play_date,candidate.starts_at,candidate.ends_at)
          and not pilotoki_private.reschedule_player_slot_overlap(
            candidate.swap_match_id,target_match.id,target_planning.resource_id,target_planning.play_date,target_planning.starts_at,target_planning.ends_at)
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
          case when requester_team_id in (measured.swap_team_a_id,measured.swap_team_b_id)
            then 0 else greatest(
              measured.requester_target_other_matches - measured.requester_original_other_matches, 0
            ) end as requester_day_penalty,
          measured.requester_has_availability
            and not measured.requester_declared_available
            as requester_outside_declared_availability
        from measured
        -- Daily workload is advisory only once the schedule is published.
        where (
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
$function$;


-- Update both application implementations without dropping any other guard.
do $migration$
declare signature regprocedure; source text; before_patch text; after_patch text;
begin
  foreach signature in array array[
    'public.admin_apply_tournament_reschedule_request(uuid)'::regprocedure,
    'public.admin_apply_tournament_reschedule_request_for_club(uuid,uuid)'::regprocedure
  ] loop
    source := replace(pg_get_functiondef(signature), E'\r\n', E'\n');
    before_patch := $old$  select count(*)::integer into opponent_original_other
  from public.tournament_matches as match
  join public.tournament_match_planning as planning on planning.match_id = match.id
  where match.tournament_id = request.tournament_id
    and match.id <> request.match_id
    and (request.swap_match_id is null or match.id <> request.swap_match_id)
    and opponent_team_id in (match.team_a_id, match.team_b_id)
    and planning.play_date = target_plan.play_date;

  select count(*)::integer into opponent_target_other
  from public.tournament_matches as match
  join public.tournament_match_planning as planning on planning.match_id = match.id
  where match.tournament_id = request.tournament_id
    and match.id <> request.match_id
    and (request.swap_match_id is null or match.id <> request.swap_match_id)
    and opponent_team_id in (match.team_a_id, match.team_b_id)
    and planning.play_date = request.target_play_date;

  if opponent_target_other > opponent_original_other
    and not (request.proposal_kind = 'swap'
      and opponent_team_id in (swap_team_a_id,swap_team_b_id)) then
    perform public.mark_tournament_reschedule_stale(request.id, 'other_team_daily_load_increased');
    return jsonb_build_object('status', 'stale', 'reason', 'other_team_daily_load_increased');
  end if;

$old$;
    after_patch := $new$$new$;
    if strpos(source,before_patch)=0
      or strpos(substr(source,strpos(source,before_patch)+length(before_patch)),before_patch)>0 then
      raise exception 'Unexpected reschedule application definition: %',signature;
    end if;
    source := replace(source,before_patch,after_patch);
    before_patch := $old$    select count(*)::integer into swap_a_original_other
    from public.tournament_matches as match
    join public.tournament_match_planning as planning on planning.match_id = match.id
    where match.tournament_id = request.tournament_id
      and match.id not in (request.match_id, request.swap_match_id)
      and swap_team_a_id in (match.team_a_id, match.team_b_id)
      and planning.play_date = swap_plan.play_date;

    select count(*)::integer into swap_a_target_other
    from public.tournament_matches as match
    join public.tournament_match_planning as planning on planning.match_id = match.id
    where match.tournament_id = request.tournament_id
      and match.id not in (request.match_id, request.swap_match_id)
      and swap_team_a_id in (match.team_a_id, match.team_b_id)
      and planning.play_date = request.swap_return_play_date;

    select count(*)::integer into swap_b_original_other
    from public.tournament_matches as match
    join public.tournament_match_planning as planning on planning.match_id = match.id
    where match.tournament_id = request.tournament_id
      and match.id not in (request.match_id, request.swap_match_id)
      and swap_team_b_id in (match.team_a_id, match.team_b_id)
      and planning.play_date = swap_plan.play_date;

    select count(*)::integer into swap_b_target_other
    from public.tournament_matches as match
    join public.tournament_match_planning as planning on planning.match_id = match.id
    where match.tournament_id = request.tournament_id
      and match.id not in (request.match_id, request.swap_match_id)
      and swap_team_b_id in (match.team_a_id, match.team_b_id)
      and planning.play_date = request.swap_return_play_date;

    if (swap_a_target_other > swap_a_original_other
      and swap_team_a_id not in (request.requester_team_id,opponent_team_id))
      or (swap_b_target_other > swap_b_original_other
      and swap_team_b_id not in (request.requester_team_id,opponent_team_id)) then
      perform public.mark_tournament_reschedule_stale(request.id, 'other_team_daily_load_increased');
      return jsonb_build_object('status', 'stale', 'reason', 'other_team_daily_load_increased');
    end if;

$old$;
    after_patch := $new$$new$;
    if strpos(source,before_patch)=0
      or strpos(substr(source,strpos(source,before_patch)+length(before_patch)),before_patch)>0 then
      raise exception 'Unexpected reschedule application definition: %',signature;
    end if;
    source := replace(source,before_patch,after_patch);
    before_patch := $old$  -- Recheck after approvals: an older request cannot bypass a new$old$;
    after_patch := $new$  -- A second fixture the same day is allowed by agreement. An actual overlap is not.
  if pilotoki_private.reschedule_player_slot_overlap(
       target_match.id,request.swap_match_id,request.target_resource_id,
       request.target_play_date,request.target_starts_at,request.target_ends_at)
     or (request.proposal_kind='swap' and pilotoki_private.reschedule_player_slot_overlap(
       swap_match.id,target_match.id,request.swap_return_resource_id,
       request.swap_return_play_date,request.swap_return_starts_at,request.swap_return_ends_at)) then
    perform public.mark_tournament_reschedule_stale(request.id, 'team_overlap');
    return jsonb_build_object('status','stale','reason','team_overlap');
  end if;

  -- Recheck after approvals: an older request cannot bypass a new$new$;
    if strpos(source,before_patch)=0
      or strpos(substr(source,strpos(source,before_patch)+length(before_patch)),before_patch)>0 then
      raise exception 'Unexpected reschedule application definition: %',signature;
    end if;
    source := replace(source,before_patch,after_patch);
    execute source;
  end loop;
end
$migration$;
revoke all on function public.get_my_tournament_reschedule_options_engine(uuid,uuid) from public,anon,authenticated;
