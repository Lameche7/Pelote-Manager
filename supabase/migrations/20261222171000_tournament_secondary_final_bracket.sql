-- Secondary final bracket: an internal, non-registerable series identity.
-- Reuse the existing final seeds, matches, planning nodes and progression engine.
-- No data is backfilled and all existing series remain single-bracket by default.
begin;

alter table public.tournament_series
  add column if not exists finals_parent_series_id uuid references public.tournament_series(id) on delete cascade;
alter table public.tournament_series
  add constraint tournament_series_final_child_check check (
    finals_parent_series_id is null or
    (finals_parent_series_id <> id and not enabled and not finals_cross_pools and finals_qualifier_count >= 2)
  );
create unique index if not exists tournament_series_one_secondary_bracket
  on public.tournament_series(finals_parent_series_id)
  where finals_parent_series_id is not null;

-- The child belongs to the same tournament; its dates, colour and name follow
-- the original series. It cannot receive registrations or a pool of its own.
create or replace function pilotoki_private.guard_tournament_secondary_bracket()
returns trigger language plpgsql security definer set search_path = '' as $$
declare parent public.tournament_series;
begin
  if new.finals_parent_series_id is not null then
    select s.* into parent from public.tournament_series s
      where s.id=new.finals_parent_series_id
        and s.tournament_id=new.tournament_id and s.enabled
        and s.finals_parent_series_id is null;
    if not found or new.enabled or new.finals_cross_pools then
      raise exception 'Invalid secondary final bracket' using errcode='23514';
    end if;
    new.name := parent.name || ' · Tableau secondaire';
    new.color := parent.color;
    new.display_order := parent.display_order;
    new.pool_ends_on_override := parent.pool_ends_on_override;
  end if;
  return new;
end $$;
revoke all on function pilotoki_private.guard_tournament_secondary_bracket() from public, anon, authenticated;
drop trigger if exists tournament_secondary_bracket_guard on public.tournament_series;
create trigger tournament_secondary_bracket_guard before insert or update on public.tournament_series
for each row execute function pilotoki_private.guard_tournament_secondary_bracket();

create or replace function pilotoki_private.sync_tournament_secondary_bracket()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.finals_parent_series_id is null then
    update public.tournament_series s
    set name=new.name || ' · Tableau secondaire', color=new.color,
        display_order=new.display_order, pool_ends_on_override=new.pool_ends_on_override
    where s.finals_parent_series_id=new.id;
  end if;
  return new;
end $$;
revoke all on function pilotoki_private.sync_tournament_secondary_bracket() from public, anon, authenticated;
drop trigger if exists tournament_secondary_bracket_sync on public.tournament_series;
create trigger tournament_secondary_bracket_sync after update of name,color,display_order,pool_ends_on_override
on public.tournament_series for each row
when (old.name is distinct from new.name or old.color is distinct from new.color
  or old.display_order is distinct from new.display_order
  or old.pool_ends_on_override is distinct from new.pool_ends_on_override)
execute function pilotoki_private.sync_tournament_secondary_bracket();


CREATE OR REPLACE FUNCTION public.admin_get_tournament_series_qualifiers(target_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  target_club_id uuid := public.admin_current_club_id();
  target_tournament public.tournaments;
begin
  if not public.has_club_permission(target_club_id, 'tournaments.manage') then
    raise exception 'Forbidden' using errcode = '42501';
  end if;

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


CREATE OR REPLACE FUNCTION public.admin_save_tournament_series_qualifiers(target_id uuid, payload jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  target_club_id uuid := public.admin_current_club_id();
  target_tournament public.tournaments;
  item jsonb;
  target_series public.tournament_series;
  qualifier_count integer;
  secondary_count integer;
  pool_team_count integer;
  child public.tournament_series;
begin
  if not public.has_club_permission(target_club_id, 'tournaments.manage') then
    raise exception 'Forbidden' using errcode = '42501';
  end if;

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


CREATE OR REPLACE FUNCTION public.tournament_general_ranking_rows(target_tournament_id uuid, target_series_id uuid)
 RETURNS TABLE("position" integer, team_id uuid, team_label text, pool_number integer, matches_played integer, total_matches integer, wins integer, losses integer, ranking_points integer, ranking_value numeric, points_for integer, points_against integer, point_difference integer, goal_average_value numeric, points_for_per_match numeric, win_percentage numeric, tie_count integer, tie_first_position integer, tie_last_position integer)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with bracket as (
    select coalesce(s.finals_parent_series_id,s.id) as source_series_id,
           coalesce(parent.finals_qualifier_count,0) as rank_offset
    from public.tournament_series s
    left join public.tournament_series parent on parent.id=s.finals_parent_series_id
    where s.id=target_series_id and s.tournament_id=target_tournament_id
  ), rules as (
    select sporting_rules.*
    from public.tournament_sporting_rules as sporting_rules
    where sporting_rules.tournament_id = target_tournament_id
  ), team_stats as (
    select
      assignment.team_id,
      min(pool.display_order + 1)::integer as pool_number,
      coalesce((
        select string_agg(
          coalesce(nullif(player.nickname, ''), btrim(concat_ws(' ', player.first_name, player.last_name))),
          ' / '
          order by player.display_order
        )
        from public.tournament_team_players as player
        where player.team_id = assignment.team_id
      ), 'Équipe') as team_label,
      count(distinct match.id)::integer as total_matches,
      count(distinct result.id)::integer as matches_played,
      count(distinct result.id) filter (
        where result.winner_team_id = assignment.team_id
      )::integer as wins,
      count(distinct result.id) filter (
        where result.winner_team_id <> assignment.team_id
      )::integer as losses,
      coalesce(sum(
        case
          when result.id is null then 0
          when match.team_a_id = assignment.team_id then result.team_a_ranking_points
          when match.team_b_id = assignment.team_id then result.team_b_ranking_points
          else 0
        end
      ), 0)::integer as ranking_points,
      coalesce(sum(
        case
          when result.id is null then 0
          when match.team_a_id = assignment.team_id then result.team_a_points
          when match.team_b_id = assignment.team_id then result.team_b_points
          else 0
        end
      ), 0)::integer as points_for,
      coalesce(sum(
        case
          when result.id is null then 0
          when match.team_a_id = assignment.team_id then result.team_b_points
          when match.team_b_id = assignment.team_id then result.team_a_points
          else 0
        end
      ), 0)::integer as points_against
    from public.tournament_pool_teams as assignment
    join public.tournament_pools as pool
      on pool.id = assignment.pool_id
     and pool.tournament_id = target_tournament_id
     and pool.series_id = (select source_series_id from bracket)
    left join public.tournament_matches as match
      on match.pool_id = assignment.pool_id
     and assignment.team_id in (match.team_a_id, match.team_b_id)
    left join public.tournament_match_results as result
      on result.match_id = match.id
     and result.status = 'validated'
    group by assignment.team_id
  ), calculated as (
    select
      team_stats.*,
      team_stats.points_for - team_stats.points_against as point_difference,
      case
        when rules.ranking_mode = 'points_per_match'
          and team_stats.matches_played > 0
          then team_stats.ranking_points::numeric / team_stats.matches_played
        when rules.ranking_mode = 'points_per_match'
          then 0::numeric
        else team_stats.ranking_points::numeric
      end as ranking_value,
      case
        when rules.goal_average_mode = 'point_difference_per_match'
          and team_stats.matches_played > 0
          then (team_stats.points_for - team_stats.points_against)::numeric
            / team_stats.matches_played
        when rules.goal_average_mode = 'point_difference_per_match'
          then 0::numeric
        else (team_stats.points_for - team_stats.points_against)::numeric
      end as goal_average_value,
      case
        when team_stats.matches_played > 0
          then team_stats.points_for::numeric / team_stats.matches_played
        else 0::numeric
      end as points_for_per_match,
      case
        when team_stats.matches_played > 0
          then team_stats.wins::numeric / team_stats.matches_played
        else 0::numeric
      end as win_percentage
    from team_stats
    cross join rules
  ), official_pool_positions as (
    -- Reuse the exact positions displayed in each pool, including
    -- head-to-head tie breakers. Do not independently rank pool teams.
    select
      (team.value->>'team_id')::uuid as team_id,
      (team.value->>'position')::integer as pool_rank
    from jsonb_array_elements(
      coalesce(public.get_tournament_rankings(target_tournament_id)->'series', '[]'::jsonb)
    ) as series(value)
    cross join lateral jsonb_array_elements(
      coalesce(series.value->'pools', '[]'::jsonb)
    ) as pool(value)
    cross join lateral jsonb_array_elements(
      coalesce(pool.value->'teams', '[]'::jsonb)
    ) as team(value)
    where (series.value->>'id')::uuid = (select source_series_id from bracket)
  ), pool_ranked as (
    select calculated.*, official.pool_rank
    from calculated
    join official_pool_positions as official
      on official.team_id = calculated.team_id
  ), seeded as (
    select
      calculated.*,
      row_number() over (
        order by
          calculated.pool_rank asc,
          calculated.ranking_value desc,
          calculated.goal_average_value desc,
          calculated.points_for_per_match desc,
          calculated.win_percentage desc,
          calculated.team_label,
          calculated.team_id
      )::integer as seed,
      count(*) over (
        partition by
          calculated.pool_rank,
          calculated.ranking_value,
          calculated.goal_average_value,
          calculated.points_for_per_match,
          calculated.win_percentage
      )::integer as tie_count,
      min(row_number_placeholder) over () as unused
    from (
      select calculated.*, 1 as row_number_placeholder
      from pool_ranked as calculated
    ) as calculated
  ), tie_bounds as (
    select
      seeded.*,
      min(seeded.seed) over (
        partition by
          seeded.pool_rank,
          seeded.ranking_value,
          seeded.goal_average_value,
          seeded.points_for_per_match,
          seeded.win_percentage
      )::integer as tie_first_position,
      max(seeded.seed) over (
        partition by
          seeded.pool_rank,
          seeded.ranking_value,
          seeded.goal_average_value,
          seeded.points_for_per_match,
          seeded.win_percentage
      )::integer as tie_last_position
    from seeded
  )
  select
    tie_bounds.seed - bracket.rank_offset,
    tie_bounds.team_id,
    tie_bounds.team_label,
    tie_bounds.pool_number,
    tie_bounds.matches_played,
    tie_bounds.total_matches,
    tie_bounds.wins,
    tie_bounds.losses,
    tie_bounds.ranking_points,
    round(tie_bounds.ranking_value, 3),
    tie_bounds.points_for,
    tie_bounds.points_against,
    tie_bounds.point_difference,
    round(tie_bounds.goal_average_value, 3),
    round(tie_bounds.points_for_per_match, 3),
    round(tie_bounds.win_percentage * 100, 1),
    tie_bounds.tie_count,
    tie_bounds.tie_first_position - bracket.rank_offset,
    tie_bounds.tie_last_position - bracket.rank_offset
  from tie_bounds cross join bracket
  where tie_bounds.seed > bracket.rank_offset
  order by tie_bounds.seed;
$function$;


CREATE OR REPLACE FUNCTION public.admin_generate_tournament_final_stage(target_tournament_id uuid, target_series_id uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  target_club_id uuid := (select t.club_id from public.tournaments t where t.id=target_tournament_id);
  target_tournament public.tournaments;
  target_series public.tournament_series;
  parent_series_id uuid;
  split_exists boolean;
  qualifier_count integer;
  main_bracket_size integer;
  direct_count integer;
  seed_order integer[];
  seed_index integer;
  seed_a integer;
  seed_b integer;
  team_a uuid;
  team_b uuid;
  display_index integer;
  round_key text;
  inserted_count integer := 0;
  pool_match_count integer;
  validated_match_count integer;
begin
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

  select coalesce(s.finals_parent_series_id,s.id) into parent_series_id
    from public.tournament_series s where s.id=target_series_id and s.tournament_id=target_tournament.id
      and (s.enabled or s.finals_parent_series_id is not null);
  if parent_series_id is null then
    raise exception 'Tournament series not found' using errcode = 'P0002';
  end if;
  split_exists := exists(select 1 from public.tournament_series s where s.finals_parent_series_id=parent_series_id);

  if target_tournament.status not in ('planning_published', 'in_progress') then
    raise exception 'Tournament pools are not in progress or completed'
      using errcode = 'P0001';
  end if;

  if target_tournament.finals_starts_on is null
    or target_tournament.finals_ends_on is null then
    raise exception 'Tournament finals dates are missing' using errcode = 'P0001';
  end if;

  if not split_exists and exists (
    select 1
    from public.tournament_final_seeds as seed
    where seed.tournament_id = target_tournament.id
      and seed.series_id = target_series_id
  ) then
    raise exception 'Tournament final stage is already generated'
      using errcode = 'P0001';
  end if;

  for target_series in
    select series.*
    from public.tournament_series as series
    where series.tournament_id = target_tournament.id
      and (series.id=parent_series_id or series.finals_parent_series_id=parent_series_id)
      and not exists(select 1 from public.tournament_final_seeds seed
        where seed.tournament_id=target_tournament.id and seed.series_id=series.id)
    order by (series.finals_parent_series_id is not null), series.display_order, series.name
  loop
    qualifier_count := target_series.finals_qualifier_count;

    if qualifier_count < 2 then
      raise exception 'Tournament qualifier count is not configured for every series'
        using errcode = 'P0001';
    end if;

    select count(*)::integer
    into pool_match_count
    from public.tournament_matches as match
    where match.tournament_id = target_tournament.id
      and match.series_id = parent_series_id
      and match.phase = 'pools';

    select count(*)::integer
    into validated_match_count
    from public.tournament_matches as match
    join public.tournament_match_results as result
      on result.match_id = match.id
     and result.status = 'validated'
    where match.tournament_id = target_tournament.id
      and match.series_id = parent_series_id
      and match.phase = 'pools';

    if pool_match_count = 0 or validated_match_count <> pool_match_count then
      raise exception 'Every pool match must have a validated result before finals'
        using errcode = 'P0001';
    end if;

    if exists (
      select 1
      from public.tournament_general_ranking_rows(
        target_tournament.id,
        target_series.id
      ) as ranking
      where (ranking.tie_first_position <= qualifier_count
        and ranking.tie_last_position > qualifier_count)
        or (target_series.finals_parent_series_id is not null and ranking.tie_first_position <= 0 and ranking.tie_last_position > 0)
    ) then
      raise exception 'Tournament qualification cutoff contains an unresolved tie'
        using errcode = 'P0001';
    end if;

    if (
      select count(*)
      from public.tournament_general_ranking_rows(
        target_tournament.id,
        target_series.id
      )
    ) < qualifier_count then
      raise exception 'Tournament does not contain enough ranked teams'
        using errcode = 'P0001';
    end if;

    if target_series.finals_cross_pools then
      -- The official pool standings, not global ranking, determine the bracket.
      -- 1=P1 first, 2=P2 first, 3=P2 second, 4=P1 second,
      -- 5=P2 third, 6=P1 third.
      if qualifier_count not in (6,8)
        or (select count(*) from public.tournament_pools p
            where p.series_id=target_series.id) <> 2
        or exists (
          select 1 from public.tournament_pools p
          where p.series_id=target_series.id
            and (select count(*) from public.tournament_pool_teams pt
                 where pt.pool_id=p.id) <> qualifier_count/2
        ) then
        raise exception 'Cross-pool bracket requires two equal pools of three or four'
          using errcode='P0001';
      end if;

      insert into public.tournament_final_seeds (
        tournament_id, series_id, seed, team_id
      )
      select
        target_tournament.id,
        target_series.id,
        case when qualifier_count=8 then
          2*(team.value->>'position')::integer
            - case when (pool.value->>'number')::integer=1 then 1 else 0 end
        else case (pool.value->>'number')::integer
          when 1 then case (team.value->>'position')::integer
            when 1 then 1 when 2 then 4 when 3 then 6 end
          when 2 then case (team.value->>'position')::integer
            when 1 then 2 when 2 then 3 when 3 then 5 end
        end end,
        (team.value->>'team_id')::uuid
      from jsonb_array_elements(
        coalesce(public.get_tournament_rankings(target_tournament.id)->'series','[]'::jsonb)
      ) as serie(value)
      cross join lateral jsonb_array_elements(
        coalesce(serie.value->'pools','[]'::jsonb)
      ) as pool(value)
      cross join lateral jsonb_array_elements(
        coalesce(pool.value->'teams','[]'::jsonb)
      ) as team(value)
      where (serie.value->>'id')::uuid = target_series.id
        and (pool.value->>'number')::integer in (1,2)
        and (team.value->>'position')::integer between 1 and qualifier_count/2;

      if (select count(*) from public.tournament_final_seeds seed
          where seed.tournament_id=target_tournament.id
            and seed.series_id=target_series.id) <> qualifier_count then
        raise exception 'Pool standings are incomplete for cross-pool bracket'
          using errcode='P0001';
      end if;
    else
      insert into public.tournament_final_seeds (
        tournament_id,
        series_id,
        seed,
        team_id
      )
      select
        target_tournament.id,
        target_series.id,
        ranking.position,
        ranking.team_id
      from public.tournament_general_ranking_rows(
        target_tournament.id,
        target_series.id
      ) as ranking
      where ranking.position <= qualifier_count
      order by ranking.position;
    end if;

    main_bracket_size := public.tournament_main_bracket_size(qualifier_count);
    direct_count := case
      when qualifier_count = main_bracket_size then qualifier_count
      else 2 * main_bracket_size - qualifier_count
    end;

    display_index := 0;

    if qualifier_count <> main_bracket_size then
      seed_a := direct_count + 1;
      while seed_a <= main_bracket_size
      loop
        seed_b := qualifier_count + direct_count + 1 - seed_a;

        select seed.team_id into team_a
        from public.tournament_final_seeds as seed
        where seed.tournament_id = target_tournament.id
          and seed.series_id = target_series.id
          and seed.seed = seed_a;

        select seed.team_id into team_b
        from public.tournament_final_seeds as seed
        where seed.tournament_id = target_tournament.id
          and seed.series_id = target_series.id
          and seed.seed = seed_b;

        insert into public.tournament_matches (
          tournament_id,
          pool_id,
          series_id,
          team_a_id,
          team_b_id,
          display_order,
          status,
          phase,
          final_round,
          final_round_number,
          final_seed_a,
          final_seed_b,
          updated_at
        )
        values (
          target_tournament.id,
          null,
          target_series.id,
          team_a,
          team_b,
          display_index,
          'to_schedule',
          'finals',
          'preliminary',
          0,
          seed_a,
          seed_b,
          now()
        );

        inserted_count := inserted_count + 1;
        display_index := display_index + 1;
        seed_a := seed_a + 1;
      end loop;
    else
      seed_order := case
        when target_series.finals_cross_pools and qualifier_count=8
          then array[1,8,4,5,2,7,3,6]
        else public.tournament_final_seed_order(main_bracket_size)
      end;
      round_key := public.tournament_final_round_key(main_bracket_size);
      seed_index := 1;

      while seed_index <= array_length(seed_order, 1)
      loop
        seed_a := seed_order[seed_index];
        seed_b := seed_order[seed_index + 1];

        select seed.team_id into team_a
        from public.tournament_final_seeds as seed
        where seed.tournament_id = target_tournament.id
          and seed.series_id = target_series.id
          and seed.seed = seed_a;

        select seed.team_id into team_b
        from public.tournament_final_seeds as seed
        where seed.tournament_id = target_tournament.id
          and seed.series_id = target_series.id
          and seed.seed = seed_b;

        insert into public.tournament_matches (
          tournament_id,
          pool_id,
          series_id,
          team_a_id,
          team_b_id,
          display_order,
          status,
          phase,
          final_round,
          final_round_number,
          final_seed_a,
          final_seed_b,
          updated_at
        )
        values (
          target_tournament.id,
          null,
          target_series.id,
          team_a,
          team_b,
          display_index,
          'to_schedule',
          'finals',
          round_key,
          1,
          seed_a,
          seed_b,
          now()
        );

        inserted_count := inserted_count + 1;
        display_index := display_index + 1;
        seed_index := seed_index + 2;
      end loop;
    end if;
  end loop;

  if inserted_count=0 and split_exists then return 0; end if;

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
    'final_stage_generated',
    target_tournament.status,
    target_tournament.status,
    jsonb_build_object('matches_created', inserted_count),
    auth.uid()
  );

  return inserted_count;
end;
$function$;


CREATE OR REPLACE FUNCTION public.admin_generate_tournament_final_stage(target_tournament_id uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  target_club_id uuid := (select t.club_id from public.tournaments t where t.id=target_tournament_id);
  target_tournament public.tournaments;
  target_series public.tournament_series;
  inserted_count integer := 0;
begin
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

  if target_tournament.status not in ('planning_published', 'in_progress') then
    raise exception 'Tournament pools are not in progress or completed'
      using errcode = 'P0001';
  end if;

  if target_tournament.finals_starts_on is null
    or target_tournament.finals_ends_on is null then
    raise exception 'Tournament finals dates are missing' using errcode = 'P0001';
  end if;

  if exists (
    select 1
    from public.tournament_final_seeds as seed
    where seed.tournament_id = target_tournament.id
  ) then
    raise exception 'Tournament final stage is already generated'
      using errcode = 'P0001';
  end if;

  for target_series in
    select series.* from public.tournament_series series
    where series.tournament_id=target_tournament.id and series.enabled
    order by series.display_order,series.name
  loop
    if target_series.finals_cross_pools then
      raise exception 'Crossed pool brackets must be generated by series' using errcode='P0001';
    end if;
    inserted_count := inserted_count + public.admin_generate_tournament_final_stage(target_tournament.id,target_series.id);
  end loop;

  return inserted_count;
end;
$function$;


CREATE OR REPLACE FUNCTION public.admin_advance_tournament_final_stage(target_tournament_id uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  target_club_id uuid := public.admin_current_club_id();
  target_tournament public.tournaments;
  target_series record;
  current_round_number integer;
  current_round text;
  current_match_count integer;
  validated_count integer;
  qualifier_count integer;
  main_bracket_size integer;
  direct_count integer;
  seed_order integer[];
  seed_index integer;
  seed_a integer;
  seed_b integer;
  team_a uuid;
  team_b uuid;
  winner_teams uuid[];
  display_index integer;
  next_round text;
  inserted_count integer := 0;
begin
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

  for target_series in
    select series.id, series.finals_qualifier_count
    from public.tournament_series as series
    where series.tournament_id = target_tournament.id
      and (series.enabled or series.finals_parent_series_id is not null)
      and exists (
        select 1
        from public.tournament_final_seeds as seed
        where seed.tournament_id = target_tournament.id
          and seed.series_id = series.id
      )
    order by series.display_order, series.name
  loop
    select max(match.final_round_number)
    into current_round_number
    from public.tournament_matches as match
    where match.tournament_id = target_tournament.id
      and match.series_id = target_series.id
      and match.phase = 'finals';

    if current_round_number is null then
      continue;
    end if;

    select min(match.final_round), count(*)::integer
    into current_round, current_match_count
    from public.tournament_matches as match
    where match.tournament_id = target_tournament.id
      and match.series_id = target_series.id
      and match.phase = 'finals'
      and match.final_round_number = current_round_number;

    select count(*)::integer
    into validated_count
    from public.tournament_matches as match
    join public.tournament_match_results as result
      on result.match_id = match.id
     and result.status = 'validated'
    where match.tournament_id = target_tournament.id
      and match.series_id = target_series.id
      and match.phase = 'finals'
      and match.final_round_number = current_round_number;

    if current_match_count = 0 or validated_count <> current_match_count then
      continue;
    end if;

    if current_match_count = 1 and current_round = 'final' then
      continue;
    end if;

    if current_round_number = 0 then
      qualifier_count := target_series.finals_qualifier_count;
      main_bracket_size := public.tournament_main_bracket_size(qualifier_count);
      direct_count := 2 * main_bracket_size - qualifier_count;
      seed_order := public.tournament_final_seed_order(main_bracket_size);
      next_round := public.tournament_final_round_key(main_bracket_size);
      seed_index := 1;
      display_index := 0;

      while seed_index <= array_length(seed_order, 1)
      loop
        seed_a := seed_order[seed_index];
        seed_b := seed_order[seed_index + 1];

        if seed_a <= direct_count then
          select seed.team_id into team_a
          from public.tournament_final_seeds as seed
          where seed.tournament_id = target_tournament.id
            and seed.series_id = target_series.id
            and seed.seed = seed_a;
        else
          select result.winner_team_id into team_a
          from public.tournament_matches as match
          join public.tournament_match_results as result
            on result.match_id = match.id
           and result.status = 'validated'
          where match.tournament_id = target_tournament.id
            and match.series_id = target_series.id
            and match.phase = 'finals'
            and match.final_round_number = 0
            and match.final_seed_a = seed_a;
        end if;

        if seed_b <= direct_count then
          select seed.team_id into team_b
          from public.tournament_final_seeds as seed
          where seed.tournament_id = target_tournament.id
            and seed.series_id = target_series.id
            and seed.seed = seed_b;
        else
          select result.winner_team_id into team_b
          from public.tournament_matches as match
          join public.tournament_match_results as result
            on result.match_id = match.id
           and result.status = 'validated'
          where match.tournament_id = target_tournament.id
            and match.series_id = target_series.id
            and match.phase = 'finals'
            and match.final_round_number = 0
            and match.final_seed_a = seed_b;
        end if;

        select seed.seed into seed_a
        from public.tournament_final_seeds as seed
        where seed.tournament_id = target_tournament.id
          and seed.series_id = target_series.id
          and seed.team_id = team_a;

        select seed.seed into seed_b
        from public.tournament_final_seeds as seed
        where seed.tournament_id = target_tournament.id
          and seed.series_id = target_series.id
          and seed.team_id = team_b;

        insert into public.tournament_matches (
          tournament_id, pool_id, series_id, team_a_id, team_b_id,
          display_order, status, phase, final_round, final_round_number,
          final_seed_a, final_seed_b, updated_at
        ) values (
          target_tournament.id, null, target_series.id, team_a, team_b,
          display_index, 'to_schedule', 'finals', next_round, 1,
          seed_a, seed_b, now()
        );

        inserted_count := inserted_count + 1;
        display_index := display_index + 1;
        seed_index := seed_index + 2;
      end loop;
    else
      select array_agg(result.winner_team_id order by match.display_order)
      into winner_teams
      from public.tournament_matches as match
      join public.tournament_match_results as result
        on result.match_id = match.id
       and result.status = 'validated'
      where match.tournament_id = target_tournament.id
        and match.series_id = target_series.id
        and match.phase = 'finals'
        and match.final_round_number = current_round_number;

      next_round := public.tournament_final_round_key(current_match_count);
      display_index := 0;
      seed_index := 1;

      while seed_index <= array_length(winner_teams, 1)
      loop
        team_a := winner_teams[seed_index];
        team_b := winner_teams[seed_index + 1];

        select seed.seed into seed_a
        from public.tournament_final_seeds as seed
        where seed.tournament_id = target_tournament.id
          and seed.series_id = target_series.id
          and seed.team_id = team_a;

        select seed.seed into seed_b
        from public.tournament_final_seeds as seed
        where seed.tournament_id = target_tournament.id
          and seed.series_id = target_series.id
          and seed.team_id = team_b;

        insert into public.tournament_matches (
          tournament_id, pool_id, series_id, team_a_id, team_b_id,
          display_order, status, phase, final_round, final_round_number,
          final_seed_a, final_seed_b, updated_at
        ) values (
          target_tournament.id, null, target_series.id, team_a, team_b,
          display_index, 'to_schedule', 'finals', next_round,
          current_round_number + 1, seed_a, seed_b, now()
        );

        inserted_count := inserted_count + 1;
        display_index := display_index + 1;
        seed_index := seed_index + 2;
      end loop;
    end if;
  end loop;

  if inserted_count > 0 then
    insert into public.tournament_audit_log (
      tournament_id, action, before_status, after_status, payload, created_by
    ) values (
      target_tournament.id,
      'final_stage_advanced',
      target_tournament.status,
      target_tournament.status,
      jsonb_build_object('matches_created', inserted_count),
      auth.uid()
    );
  end if;

  return inserted_count;
end;
$function$;


CREATE OR REPLACE FUNCTION public.admin_advance_tournament_final_stage(target_tournament_id uuid, target_series_id uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  target_club_id uuid := public.admin_current_club_id();
  target_tournament public.tournaments;
  target_series record;
  current_round_number integer;
  current_round text;
  current_match_count integer;
  validated_count integer;
  qualifier_count integer;
  main_bracket_size integer;
  direct_count integer;
  seed_order integer[];
  seed_index integer;
  seed_a integer;
  seed_b integer;
  team_a uuid;
  team_b uuid;
  winner_teams uuid[];
  display_index integer;
  next_round text;
  inserted_count integer := 0;
begin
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

  for target_series in
    select series.id, series.finals_qualifier_count, series.finals_cross_pools
    from public.tournament_series as series
    where series.tournament_id = target_tournament.id
      and series.id = target_series_id
      and (series.enabled or series.finals_parent_series_id is not null)
      and exists (
        select 1
        from public.tournament_final_seeds as seed
        where seed.tournament_id = target_tournament.id
          and seed.series_id = series.id
      )
    order by series.display_order, series.name
  loop
    select max(match.final_round_number)
    into current_round_number
    from public.tournament_matches as match
    where match.tournament_id = target_tournament.id
      and match.series_id = target_series.id
      and match.phase = 'finals';

    if current_round_number is null then
      continue;
    end if;

    select min(match.final_round), count(*)::integer
    into current_round, current_match_count
    from public.tournament_matches as match
    where match.tournament_id = target_tournament.id
      and match.series_id = target_series.id
      and match.phase = 'finals'
      and match.final_round_number = current_round_number;

    select count(*)::integer
    into validated_count
    from public.tournament_matches as match
    join public.tournament_match_results as result
      on result.match_id = match.id
     and result.status = 'validated'
    where match.tournament_id = target_tournament.id
      and match.series_id = target_series.id
      and match.phase = 'finals'
      and match.final_round_number = current_round_number;

    if current_match_count = 0 or validated_count <> current_match_count then
      continue;
    end if;

    if current_match_count = 1 and current_round = 'final' then
      continue;
    end if;

    if current_round_number = 0 then
      qualifier_count := target_series.finals_qualifier_count;
      main_bracket_size := public.tournament_main_bracket_size(qualifier_count);
      direct_count := 2 * main_bracket_size - qualifier_count;
      seed_order := case
        when target_series.finals_cross_pools
          then array[1,3,2,4]::integer[]
        else public.tournament_final_seed_order(main_bracket_size)
      end;
      next_round := public.tournament_final_round_key(main_bracket_size);
      seed_index := 1;
      display_index := 0;

      while seed_index <= array_length(seed_order, 1)
      loop
        seed_a := seed_order[seed_index];
        seed_b := seed_order[seed_index + 1];

        if seed_a <= direct_count then
          select seed.team_id into team_a
          from public.tournament_final_seeds as seed
          where seed.tournament_id = target_tournament.id
            and seed.series_id = target_series.id
            and seed.seed = seed_a;
        else
          select result.winner_team_id into team_a
          from public.tournament_matches as match
          join public.tournament_match_results as result
            on result.match_id = match.id
           and result.status = 'validated'
          where match.tournament_id = target_tournament.id
            and match.series_id = target_series.id
            and match.phase = 'finals'
            and match.final_round_number = 0
            and match.final_seed_a = seed_a;
        end if;

        if seed_b <= direct_count then
          select seed.team_id into team_b
          from public.tournament_final_seeds as seed
          where seed.tournament_id = target_tournament.id
            and seed.series_id = target_series.id
            and seed.seed = seed_b;
        else
          select result.winner_team_id into team_b
          from public.tournament_matches as match
          join public.tournament_match_results as result
            on result.match_id = match.id
           and result.status = 'validated'
          where match.tournament_id = target_tournament.id
            and match.series_id = target_series.id
            and match.phase = 'finals'
            and match.final_round_number = 0
            and match.final_seed_a = seed_b;
        end if;

        select seed.seed into seed_a
        from public.tournament_final_seeds as seed
        where seed.tournament_id = target_tournament.id
          and seed.series_id = target_series.id
          and seed.team_id = team_a;

        select seed.seed into seed_b
        from public.tournament_final_seeds as seed
        where seed.tournament_id = target_tournament.id
          and seed.series_id = target_series.id
          and seed.team_id = team_b;

        insert into public.tournament_matches (
          tournament_id, pool_id, series_id, team_a_id, team_b_id,
          display_order, status, phase, final_round, final_round_number,
          final_seed_a, final_seed_b, updated_at
        ) values (
          target_tournament.id, null, target_series.id, team_a, team_b,
          display_index, 'to_schedule', 'finals', next_round, 1,
          seed_a, seed_b, now()
        );

        inserted_count := inserted_count + 1;
        display_index := display_index + 1;
        seed_index := seed_index + 2;
      end loop;
    else
      select array_agg(result.winner_team_id order by match.display_order)
      into winner_teams
      from public.tournament_matches as match
      join public.tournament_match_results as result
        on result.match_id = match.id
       and result.status = 'validated'
      where match.tournament_id = target_tournament.id
        and match.series_id = target_series.id
        and match.phase = 'finals'
        and match.final_round_number = current_round_number;

      next_round := public.tournament_final_round_key(current_match_count);
      display_index := 0;
      seed_index := 1;

      while seed_index <= array_length(winner_teams, 1)
      loop
        team_a := winner_teams[seed_index];
        team_b := winner_teams[seed_index + 1];

        select seed.seed into seed_a
        from public.tournament_final_seeds as seed
        where seed.tournament_id = target_tournament.id
          and seed.series_id = target_series.id
          and seed.team_id = team_a;

        select seed.seed into seed_b
        from public.tournament_final_seeds as seed
        where seed.tournament_id = target_tournament.id
          and seed.series_id = target_series.id
          and seed.team_id = team_b;

        insert into public.tournament_matches (
          tournament_id, pool_id, series_id, team_a_id, team_b_id,
          display_order, status, phase, final_round, final_round_number,
          final_seed_a, final_seed_b, updated_at
        ) values (
          target_tournament.id, null, target_series.id, team_a, team_b,
          display_index, 'to_schedule', 'finals', next_round,
          current_round_number + 1, seed_a, seed_b, now()
        );

        inserted_count := inserted_count + 1;
        display_index := display_index + 1;
        seed_index := seed_index + 2;
      end loop;
    end if;
  end loop;

  if inserted_count > 0 then
    insert into public.tournament_audit_log (
      tournament_id, action, before_status, after_status, payload, created_by
    ) values (
      target_tournament.id,
      'final_stage_advanced',
      target_tournament.status,
      target_tournament.status,
      jsonb_build_object('matches_created', inserted_count),
      auth.uid()
    );
  end if;

  return inserted_count;
end;
$function$;


CREATE OR REPLACE FUNCTION public.admin_publish_tournament_final_round(target_tournament_id uuid, target_series_id uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  target_club_id uuid := public.admin_current_club_id();
  target_tournament public.tournaments;
  tournament_event_type_id uuid;
  item record;
  target_event_id uuid;
  published_count integer := 0;
begin
  if not public.has_club_permission(target_club_id, 'tournaments.manage') then
    raise exception 'Forbidden' using errcode = '42501';
  end if;

  select tournament.* into target_tournament
  from public.tournaments as tournament
  where tournament.id = target_tournament_id
    and tournament.club_id = target_club_id
  for update;

  if target_tournament.id is null then
    raise exception 'Tournament not found' using errcode = 'P0002';
  end if;

  if not exists (select 1 from public.tournament_series s where s.id = target_series_id and s.tournament_id = target_tournament.id and (s.enabled or s.finals_parent_series_id is not null)) then
    raise exception 'Tournament series not found' using errcode = 'P0002';
  end if;

  if exists (
    select 1
    from public.tournament_matches as match
    where match.tournament_id = target_tournament.id
      and match.series_id = target_series_id
      and match.phase = 'finals'
      and match.final_round_number = (
        select max(current_match.final_round_number)
        from public.tournament_matches as current_match
        where current_match.tournament_id = match.tournament_id
          and current_match.series_id = match.series_id
          and current_match.phase = 'finals'
      )
      and not exists (
        select 1 from public.tournament_match_results as result
        where result.match_id = match.id and result.status = 'validated'
      )
      and not exists (
        select 1 from public.tournament_match_planning as planning
        where planning.match_id = match.id
      )
  ) then
    raise exception 'Every current finals match must be planned before publication'
      using errcode = 'P0001';
  end if;

  -- Contrôle des conflits au dernier moment, juste avant la projection calendrier.
  if exists (
    select 1
    from public.tournament_matches as match
    join public.tournament_match_planning as planning on planning.match_id = match.id
    join public.reservable_resources as resource on resource.id = planning.resource_id
    join public.calendar_occupations as occupation
      on occupation.resource_id = planning.resource_id
     and occupation.cancelled_at is null
     and occupation.starts_at < public.tournament_planning_starts_at(
       planning.play_date, planning.ends_at, resource.timezone
     )
     and occupation.ends_at > public.tournament_planning_starts_at(
       planning.play_date, planning.starts_at, resource.timezone
     )
    where match.tournament_id = target_tournament.id
      and match.series_id = target_series_id
      and match.phase = 'finals'
      and not exists (
        select 1 from public.tournament_match_events as own_link
        where own_link.match_id = match.id
      )
  ) then
    raise exception 'Tournament finals publication conflicts with calendar'
      using errcode = '23P01';
  end if;

  select event_type.id into tournament_event_type_id
  from public.event_types as event_type
  where event_type.club_id = target_club_id
    and lower(event_type.name) = lower('Tournoi')
  order by event_type.display_order, event_type.id
  limit 1;

  if tournament_event_type_id is null then
    insert into public.event_types (club_id, name, color, icon, display_order)
    values (target_club_id, 'Tournoi', '#DC2626', 'trophy', 10)
    returning id into tournament_event_type_id;
  end if;

  for item in
    select
      match.id as match_id,
      match.final_round,
      match.team_a_id,
      match.team_b_id,
      series.name as series_name,
      series.color as series_color,
      planning.resource_id,
      resource.timezone as resource_timezone,
      planning.play_date,
      planning.starts_at,
      planning.ends_at
    from public.tournament_matches as match
    join public.tournament_series as series on series.id = match.series_id
    join public.tournament_match_planning as planning on planning.match_id = match.id
    join public.reservable_resources as resource on resource.id = planning.resource_id
    where match.tournament_id = target_tournament.id
      and match.series_id = target_series_id
      and match.phase = 'finals'
      and not exists (
        select 1 from public.tournament_match_events as event_link
        where event_link.match_id = match.id
      )
      and not exists (
        select 1 from public.tournament_match_results as result
        where result.match_id = match.id and result.status = 'validated'
      )
    order by planning.play_date, planning.starts_at, series.display_order, match.display_order
  loop
    insert into public.events (
      club_id, event_type_id, name, description, color,
      starts_at, ends_at, is_blocking, visibility, publication_status,
      registration_required, created_by, updated_by
    ) values (
      target_club_id,
      tournament_event_type_id,
      concat(
        item.series_name,
        ' · ',
        public.tournament_team_public_label(item.team_a_id),
        ' — ',
        public.tournament_team_public_label(item.team_b_id)
      ),
      concat(target_tournament.name, ' · Phase finale · ', item.final_round),
      item.series_color,
      public.tournament_planning_starts_at(item.play_date, item.starts_at, item.resource_timezone),
      public.tournament_planning_starts_at(item.play_date, item.ends_at, item.resource_timezone),
      true,
      'public',
      'published',
      false,
      auth.uid(),
      auth.uid()
    ) returning id into target_event_id;

    insert into public.event_resources (event_id, resource_id)
    values (target_event_id, item.resource_id);

    insert into public.tournament_match_events (match_id, event_id)
    values (item.match_id, target_event_id);

    perform public.sync_event_occupations(target_event_id);

    insert into public.event_audit_log (
      club_id, event_id, action, actor_id, previous_data, new_data
    )
    select
      target_club_id,
      target_event_id,
      'created',
      auth.uid(),
      null,
      to_jsonb(event) || jsonb_build_object('resource_ids', jsonb_build_array(item.resource_id))
    from public.events as event
    where event.id = target_event_id;

    published_count := published_count + 1;
  end loop;

  if published_count > 0 then
    insert into public.tournament_audit_log (
      tournament_id, action, before_status, after_status, payload, created_by
    ) values (
      target_tournament.id,
      'final_round_published',
      target_tournament.status,
      target_tournament.status,
      jsonb_build_object('matches_published', published_count),
      auth.uid()
    );
  end if;

  return published_count;
end;
$function$;


CREATE OR REPLACE FUNCTION public.admin_prepare_tournament_final_planning_grid(target_tournament_id uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  target_club_id uuid := public.admin_current_club_id();
  target_tournament public.tournaments;
  target_series record;
  qualifier_count integer;
  main_bracket_size integer;
  preliminary_count integer;
  bracket_size integer;
  current_round_number integer;
  match_count integer;
  target_round text;
  prepared_count integer;
  target_match record;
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

  if not exists (
    select 1
    from public.tournament_final_seeds as seed
    where seed.tournament_id = target_tournament.id
  ) then
    raise exception 'Tournament final stage has not been generated'
      using errcode = 'P0001';
  end if;

  for target_series in
    select series.id
    from public.tournament_series as series
    where series.tournament_id = target_tournament.id
      and (series.enabled or series.finals_parent_series_id is not null)
      and exists (
        select 1
        from public.tournament_final_seeds as seed
        where seed.tournament_id = target_tournament.id
          and seed.series_id = series.id
      )
    order by series.display_order, series.name
  loop
    select count(*)::integer
    into qualifier_count
    from public.tournament_final_seeds as seed
    where seed.tournament_id = target_tournament.id
      and seed.series_id = target_series.id;

    main_bracket_size := public.tournament_main_bracket_size(qualifier_count);
    preliminary_count := qualifier_count - main_bracket_size;

    if preliminary_count > 0 then
      insert into public.tournament_final_planning_nodes (
        tournament_id,
        series_id,
        round,
        round_number,
        display_order
      )
      select
        target_tournament.id,
        target_series.id,
        'preliminary',
        0,
        generated.display_order
      from generate_series(0, preliminary_count - 1) as generated(display_order)
      on conflict on constraint tournament_final_planning_nodes_pkey
      do nothing;
    end if;

    bracket_size := main_bracket_size;
    current_round_number := 1;

    while bracket_size >= 2
    loop
      target_round := public.tournament_final_round_key(bracket_size);
      match_count := bracket_size / 2;

      insert into public.tournament_final_planning_nodes (
        tournament_id,
        series_id,
        round,
        round_number,
        display_order
      )
      select
        target_tournament.id,
        target_series.id,
        target_round,
        current_round_number,
        generated.display_order
      from generate_series(0, match_count - 1) as generated(display_order)
      on conflict on constraint tournament_final_planning_nodes_pkey
      do nothing;

      bracket_size := bracket_size / 2;
      current_round_number := current_round_number + 1;
    end loop;
  end loop;

  -- Un tournoi déjà engagé peut être migré sans perdre ses horaires existants.
  update public.tournament_final_planning_nodes as node
  set
    resource_id = planning.resource_id,
    play_date = planning.play_date,
    starts_at = planning.starts_at,
    ends_at = planning.ends_at,
    source = planning.source,
    updated_at = now()
  from public.tournament_matches as match
  join public.tournament_match_planning as planning
    on planning.match_id = match.id
  where node.tournament_id = target_tournament.id
    and match.tournament_id = node.tournament_id
    and match.series_id = node.series_id
    and match.phase = 'finals'
    and match.final_round_number = node.round_number
    and match.display_order = node.display_order;

  for target_match in
    select match.id
    from public.tournament_matches as match
    where match.tournament_id = target_tournament.id
      and match.phase = 'finals'
  loop
    perform public.sync_tournament_final_planning_node_to_match(target_match.id);
  end loop;

  select count(*)::integer
  into prepared_count
  from public.tournament_final_planning_nodes as node
  where node.tournament_id = target_tournament.id;

  return prepared_count;
end;
$function$;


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
          'name', case when exists(select 1 from public.tournament_series c where c.finals_parent_series_id=series.id) then series.name || ' · Tableau principal' else series.name end,
          'color', series.color,
          'pool_ends_on_override', series.pool_ends_on_override,
          'display_order', series.display_order
        ) order by series.display_order, series.name
      )
      from public.tournament_series as series
      where series.tournament_id = target_tournament.id
        and (series.enabled or series.finals_parent_series_id is not null)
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
$function$;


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
          'name', case when exists(select 1 from public.tournament_series c where c.finals_parent_series_id=series.id) then series.name || ' · Tableau principal' else series.name end,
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
        and (series.enabled or series.finals_parent_series_id is not null)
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
$function$;


CREATE OR REPLACE FUNCTION public.auto_progress_independent_tournament_final_branches(target_tournament_id uuid, target_series_id uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  chosen_tournament public.tournaments;
  chosen_series public.tournament_series;
  node record;
  next_match public.tournament_matches;
  qualifier_count integer;
  bracket_size integer := 1;
  direct_count integer;
  preliminary_count integer;
  seed_order integer[];
  seeds_pair integer[];
  seed_number integer;
  competitor uuid;
  entrants uuid[];
  competitor_seeds integer[];
  part integer;
  previous_round_number integer;
  previous_order integer;
  suitable record;
  tournament_event_type_id uuid;
  new_event_id uuid;
  created_count integer := 0;
  newly_known_matches uuid[] := array[]::uuid[];
  pending_notice_id uuid;
begin
  -- This internal function is deliberately not executable by API roles.
  select t.* into chosen_tournament
  from public.tournaments t
  where t.id=target_tournament_id
    and t.finals_auto_advance_enabled
    and t.status in ('planning_published','in_progress')
  for update;
  if not found then return 0; end if;

  select s.* into chosen_series
  from public.tournament_series s
  where s.id=target_series_id
    and s.tournament_id=target_tournament_id and (s.enabled or s.finals_parent_series_id is not null);
  if not found then return 0; end if;

  select count(*)::integer into qualifier_count
  from public.tournament_final_seeds seeds
  where seeds.series_id=target_series_id
    and seeds.tournament_id=target_tournament_id;
  if qualifier_count<2 then return 0; end if;
  while bracket_size*2 <= qualifier_count loop
    bracket_size := bracket_size*2;
  end loop;
  preliminary_count := qualifier_count-bracket_size;
  direct_count := 2*bracket_size-qualifier_count;
  seed_order := case
    when chosen_series.finals_cross_pools and qualifier_count=6
      then array[1,3,2,4]::integer[]
    when chosen_series.finals_cross_pools and qualifier_count=8
      then array[1,8,4,5,2,7,3,6]::integer[]
    else public.tournament_final_seed_order(bracket_size)
  end;

  -- A position can be made an actual fixture without finishing the other
  -- branches of that round. Never rewrite an existing fixture or result.
  for node in
    select n.*
    from public.tournament_final_planning_nodes n
    where n.tournament_id=target_tournament_id
      and n.series_id=target_series_id
      and n.round_number>=1
      and not exists (
        select 1 from public.tournament_matches m
        where m.tournament_id=n.tournament_id
          and m.series_id=n.series_id
          and m.phase='finals'
          and m.final_round_number=n.round_number
          and m.display_order=n.display_order
      )
    order by n.round_number,n.display_order
  loop
    -- First regular round is generated at qualification time if there is no
    -- preliminary. A missing node should not be inferred from pool standings.
    if node.round_number=1 and preliminary_count=0 then continue; end if;
    entrants := array[]::uuid[];
    competitor_seeds := array[]::integer[];

    for part in 1..2 loop
      competitor := null;
      seed_number := null;
      if node.round_number=1 then
        seed_number := seed_order[node.display_order*2+part];
        if seed_number is null then exit; end if;
        if seed_number<=direct_count then
          select seeds.team_id into competitor
          from public.tournament_final_seeds seeds
          where seeds.tournament_id=target_tournament_id
            and seeds.series_id=target_series_id and seeds.seed=seed_number;
        else
          select result.winner_team_id into competitor
          from public.tournament_matches m
          join public.tournament_match_results result
            on result.match_id=m.id and result.status='validated'
          where m.tournament_id=target_tournament_id
            and m.series_id=target_series_id and m.phase='finals'
            and m.final_round_number=0 and m.final_seed_a=seed_number;
        end if;
      else
        previous_round_number := node.round_number-1;
        previous_order := node.display_order*2+(part-1);
        select result.winner_team_id into competitor
        from public.tournament_matches m
        join public.tournament_match_results result
          on result.match_id=m.id and result.status='validated'
        where m.tournament_id=target_tournament_id
          and m.series_id=target_series_id and m.phase='finals'
          and m.final_round_number=previous_round_number
          and m.display_order=previous_order;
      end if;
      if competitor is null then exit; end if;
      select seeds.seed into seed_number
      from public.tournament_final_seeds seeds
      where seeds.tournament_id=target_tournament_id
        and seeds.series_id=target_series_id
        and seeds.team_id=competitor;
      if seed_number is null then exit; end if;
      entrants := array_append(entrants,competitor);
      competitor_seeds := array_append(competitor_seeds,seed_number);
    end loop;
    if coalesce(array_length(entrants,1),0)<>2
       or entrants[1]=entrants[2] then continue; end if;

    insert into public.tournament_matches (
      tournament_id,pool_id,series_id,team_a_id,team_b_id,
      display_order,status,phase,final_round,final_round_number,
      final_seed_a,final_seed_b,updated_at
    )
    values (
      target_tournament_id,null,target_series_id,
      entrants[1],entrants[2],node.display_order,
      'to_schedule','finals',node.round,node.round_number,
      competitor_seeds[1],competitor_seeds[2],now()
    )
    on conflict do nothing
    returning * into next_match;
    if found then
      created_count:=created_count+1;
      newly_known_matches:=array_append(newly_known_matches,next_match.id);
    end if;
  end loop;

  -- Match creation triggers only after both predecessors are validated.
  -- Use the newly confirmed teams' availability, not guessed future winners.
  perform public.auto_assign_ready_tournament_final_slots(
    target_tournament_id,target_series_id
  );

  select type.id into tournament_event_type_id
  from public.event_types type
  where type.club_id=chosen_tournament.club_id
    and lower(type.name)=lower('Tournoi')
  order by type.display_order,type.id limit 1;
  if tournament_event_type_id is null then
    foreach pending_notice_id in array newly_known_matches loop
      begin
        perform public.notify_tournament_final_admin_auto_outcome(pending_notice_id);
      exception when others then
        raise warning 'Unable to notify admins for finals match %: %',
          pending_notice_id,sqlerrm;
      end;
    end loop;
    return created_count;
  end if;

  -- Only publish an *already scheduled* future match when both participants
  -- declared the slot and neither occupation nor conflicting match exists.
  -- Later rounds without settled opponents remain purely provisional.
  for suitable in
    select m.id,m.team_a_id,m.team_b_id,m.final_round,
      s.name series_name,s.color series_color,
      p.resource_id,p.play_date,p.starts_at,p.ends_at,
      r.timezone
    from public.tournament_matches m
    join public.tournament_match_planning p on p.match_id=m.id
    join public.tournament_series s on s.id=m.series_id
    join public.reservable_resources r on r.id=p.resource_id
    where m.tournament_id=target_tournament_id
      and m.series_id=target_series_id and m.phase='finals'
      and not exists(select 1 from public.tournament_match_events me
        where me.match_id=m.id)
      and not exists(select 1 from public.tournament_match_results res
        where res.match_id=m.id and res.status='validated')
      and public.tournament_planning_starts_at(
        p.play_date,p.starts_at,r.timezone
      )>now()
      and exists (
        select 1 from public.tournament_team_availability_slots a
        where a.tournament_id=target_tournament_id
          and a.team_id=m.team_a_id and a.play_date=p.play_date
          and a.starts_at=p.starts_at and a.ends_at=p.ends_at
      )
      and exists (
        select 1 from public.tournament_team_availability_slots a
        where a.tournament_id=target_tournament_id
          and a.team_id=m.team_b_id and a.play_date=p.play_date
          and a.starts_at=p.starts_at and a.ends_at=p.ends_at
      )
      and not exists (
        select 1 from public.calendar_occupations occ
        where occ.resource_id=p.resource_id and occ.cancelled_at is null
          and occ.starts_at<public.tournament_planning_starts_at(
            p.play_date,p.ends_at,r.timezone)
          and occ.ends_at>public.tournament_planning_starts_at(
            p.play_date,p.starts_at,r.timezone)
      )
      and not exists (
        select 1 from public.tournament_match_planning other
        where other.match_id<>m.id and other.resource_id=p.resource_id
          and other.play_date=p.play_date
          and other.starts_at<p.ends_at and other.ends_at>p.starts_at
      )
      -- Unconfirmed bracket placeholders are not actual court occupations.
    order by p.play_date,p.starts_at,m.display_order
  loop
    insert into public.events (
      club_id,event_type_id,name,description,color,
      starts_at,ends_at,is_blocking,visibility,publication_status,
      registration_required,created_by,updated_by
    ) values (
      chosen_tournament.club_id,tournament_event_type_id,
      concat(suitable.series_name,' · ',
        public.tournament_team_public_label(suitable.team_a_id),
        ' — ',public.tournament_team_public_label(suitable.team_b_id)),
      concat(chosen_tournament.name,' · Phase finale · ',suitable.final_round),
      suitable.series_color,
      public.tournament_planning_starts_at(
        suitable.play_date,suitable.starts_at,suitable.timezone),
      public.tournament_planning_starts_at(
        suitable.play_date,suitable.ends_at,suitable.timezone),
      true,'public','published',false,auth.uid(),auth.uid()
    ) returning id into new_event_id;

    insert into public.event_resources(event_id,resource_id)
    values (new_event_id,suitable.resource_id);

    -- Existing match-event trigger sends both player notifications, with
    -- unique reminder keys preventing duplicates.
    insert into public.tournament_match_events(match_id,event_id)
    values (suitable.id,new_event_id);
    perform public.sync_event_occupations(new_event_id);
  end loop;

  -- Notify newly resolved brackets exactly once per outcome. Also emit a
  -- successful update if an earlier blocked fixture was later scheduled.
  for pending_notice_id in
    select distinct pending.id
    from public.tournament_matches pending
    where pending.tournament_id=target_tournament_id
      and pending.series_id=target_series_id and pending.phase='finals'
      and pending.team_a_id is not null and pending.team_b_id is not null
      and (
        pending.id=any(newly_known_matches)
        or exists (
          select 1 from public.tournament_final_admin_auto_outcomes notice
          where notice.match_id=pending.id and notice.outcome='blocked'
        )
      )
      and not exists (
        select 1 from public.tournament_final_admin_auto_outcomes notice
        where notice.match_id=pending.id
          and notice.outcome=case when exists (
            select 1 from public.tournament_match_events linked
            where linked.match_id=pending.id
          ) then 'scheduled' else 'blocked' end
      )
  loop
    begin
      perform public.notify_tournament_final_admin_auto_outcome(pending_notice_id);
    exception when others then
      raise warning 'Unable to notify club admins for finals match %: %',
        pending_notice_id,sqlerrm;
    end;
  end loop;
  return created_count;
end;
$function$;


CREATE OR REPLACE FUNCTION public.get_tournament_final_stage_shape(target_tournament_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  return coalesce((
    select jsonb_agg(
      jsonb_build_object(
        'series_id', series.id,
        'series_name', case when exists(select 1 from public.tournament_series c where c.finals_parent_series_id=series.id) then series.name || ' · Tableau principal' else series.name end,
        'qualifier_count', series.finals_qualifier_count,
        'main_bracket_size',
          public.tournament_main_bracket_size(series.finals_qualifier_count),
        'direct_qualifiers', case
          when series.finals_qualifier_count < 2 then 0
          when series.finals_qualifier_count = public.tournament_main_bracket_size(
            series.finals_qualifier_count
          ) then series.finals_qualifier_count
          else 2 * public.tournament_main_bracket_size(
            series.finals_qualifier_count
          ) - series.finals_qualifier_count
        end,
        'preliminary_matches', case
          when series.finals_qualifier_count < 2 then 0
          else series.finals_qualifier_count
            - public.tournament_main_bracket_size(
                series.finals_qualifier_count
              )
        end
      )
      order by series.display_order, series.name
    )
    from public.tournament_series as series
    where series.tournament_id = target_tournament_id
      and (series.enabled or series.finals_parent_series_id is not null)
  ), '[]'::jsonb);
end;
$function$;


CREATE OR REPLACE FUNCTION public.admin_get_tournament_final_stage(target_tournament_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  target_club_id uuid := public.admin_current_club_id();
  target_tournament public.tournaments;
begin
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
    'tournament_id', target_tournament.id,
    'status', target_tournament.status,
    'finals_starts_on', target_tournament.finals_starts_on,
    'finals_ends_on', target_tournament.finals_ends_on,
    'generated', exists (
      select 1
      from public.tournament_final_seeds as seed
      where seed.tournament_id = target_tournament.id
    ),
    'series', coalesce((
      select jsonb_agg(
        jsonb_build_object(
          'series_id', series.id,
          'series_name', case when exists(select 1 from public.tournament_series c where c.finals_parent_series_id=series.id) then series.name || ' · Tableau principal' else series.name end,
          'finals_parent_series_id', series.finals_parent_series_id,
          'qualifier_count', series.finals_qualifier_count,
          'pool_match_count', (
            select count(*)::integer
            from public.tournament_matches as match
            where match.tournament_id = target_tournament.id
              and match.series_id = coalesce(series.finals_parent_series_id,series.id)
              and match.phase = 'pools'
          ),
          'validated_pool_match_count', (
            select count(*)::integer
            from public.tournament_matches as match
            join public.tournament_match_results as result
              on result.match_id = match.id
             and result.status = 'validated'
            where match.tournament_id = target_tournament.id
              and match.series_id = coalesce(series.finals_parent_series_id,series.id)
              and match.phase = 'pools'
          ),
          'cutoff_tie', coalesce((
            select bool_or(
              ranking.tie_first_position <= series.finals_qualifier_count
              and ranking.tie_last_position > series.finals_qualifier_count
              or (series.finals_parent_series_id is not null and ranking.tie_first_position<=0 and ranking.tie_last_position>0)
            )
            from public.tournament_general_ranking_rows(
              target_tournament.id,
              series.id
            ) as ranking
          ), false),
          'generated', exists (
            select 1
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
          ), '[]'::jsonb),
          'current_round_number', (
            select max(match.final_round_number)
            from public.tournament_matches as match
            where match.tournament_id = target_tournament.id
              and match.series_id = series.id
              and match.phase = 'finals'
          ),
          'matches', coalesce((
            select jsonb_agg(
              jsonb_build_object(
                'id', match.id,
                'round', match.final_round,
                'round_number', match.final_round_number,
                'display_order', match.display_order,
                'seed_a', match.final_seed_a,
                'seed_b', match.final_seed_b,
                'team_a_id', match.team_a_id,
                'team_a_label', public.tournament_team_public_label(match.team_a_id),
                'team_b_id', match.team_b_id,
                'team_b_label', public.tournament_team_public_label(match.team_b_id),
                'result_status', result.status,
                'winner_team_id', result.winner_team_id,
                'planned', planning.match_id is not null,
                'published', event_link.match_id is not null,
                'play_date', planning.play_date,
                'starts_at', planning.starts_at,
                'ends_at', planning.ends_at,
                'resource_id', planning.resource_id,
                'resource_name', resource.name
              )
              order by match.final_round_number, match.display_order
            )
            from public.tournament_matches as match
            left join public.tournament_match_results as result
              on result.match_id = match.id
            left join public.tournament_match_planning as planning
              on planning.match_id = match.id
            left join public.reservable_resources as resource
              on resource.id = planning.resource_id
            left join public.tournament_match_events as event_link
              on event_link.match_id = match.id
            where match.tournament_id = target_tournament.id
              and match.series_id = series.id
              and match.phase = 'finals'
          ), '[]'::jsonb)
        )
        order by series.display_order, series.name
      )
      from public.tournament_series as series
      where series.tournament_id = target_tournament.id
        and (series.enabled or series.finals_parent_series_id is not null)
    ), '[]'::jsonb)
  );
end;
$function$;


CREATE OR REPLACE FUNCTION public.admin_get_tournament_final_cross_pools(target_tournament_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare target_club uuid := (select t.club_id from public.tournaments t where t.id=target_tournament_id);
begin
  if target_club is null
    or not public.has_club_permission(target_club,'tournaments.manage')
    or not exists (select 1 from public.tournaments t
                   where t.id=target_tournament_id and t.club_id=target_club) then
    raise exception 'Forbidden' using errcode='42501';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'series_id',s.id,
      'cross_pools',s.finals_cross_pools,
      'pool_count',(select count(*) from public.tournament_pools p where p.series_id=s.id),
      'eligible',s.finals_qualifier_count in (6,8)
        and not exists(select 1 from public.tournament_series child where child.finals_parent_series_id=s.id)
        and (select count(*) from public.tournament_pools p where p.series_id=s.id)=2
        and not exists(select 1 from public.tournament_pools p
          where p.series_id=s.id and
            (select count(*) from public.tournament_pool_teams pt where pt.pool_id=p.id)<>s.finals_qualifier_count/2),
      'generated',exists(select 1 from public.tournament_final_seeds seed
        where seed.tournament_id=target_tournament_id and seed.series_id=s.id),
      'reconfigurable',(s.finals_qualifier_count=6
        or not exists(select 1 from public.tournament_final_seeds seed
          where seed.series_id=s.id and seed.tournament_id=target_tournament_id))
        and not exists(
        select 1 from public.tournament_matches m
        where m.tournament_id=target_tournament_id
          and m.series_id=s.id and m.phase='finals'
          and (m.final_round_number<>0 or m.display_order not in (0,1))
      ) and not exists(
        select 1 from public.tournament_matches m
        join public.tournament_match_results res on res.match_id=m.id
        where m.tournament_id=target_tournament_id
          and m.series_id=s.id and m.phase='finals'
      ) and not exists(
        select 1 from public.tournament_matches m
        join public.tournament_match_events e on e.match_id=m.id
        where m.tournament_id=target_tournament_id
          and m.series_id=s.id and m.phase='finals'
      )
    ) order by s.display_order)
    from public.tournament_series s
    where s.tournament_id=target_tournament_id and s.enabled
  ),'[]'::jsonb);
end;
$function$;


CREATE OR REPLACE FUNCTION public.admin_set_tournament_final_cross_pools(target_tournament_id uuid, target_series_id uuid, enable_cross_pools boolean)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  target_club uuid := public.admin_current_club_id();
  selected public.tournament_series;
  existing_bracket boolean := false;
  target_seed_order uuid[];
  seed_i integer;
  first_team uuid;
  second_team uuid;
begin
  if target_club is null or
    not public.has_club_permission(target_club,'tournaments.manage') then
    raise exception 'Forbidden' using errcode='42501';
  end if;
  perform 1 from public.tournaments t
    where t.id=target_tournament_id and t.club_id=target_club for update;
  if not found then
    raise exception 'Tournament not found' using errcode='P0002';
  end if;
  select s.* into selected from public.tournament_series s
    where s.id=target_series_id and s.tournament_id=target_tournament_id
      and s.enabled for update;
  if selected.id is null then
    raise exception 'Tournament series not found' using errcode='P0002';
  end if;
  if enable_cross_pools and exists(select 1 from public.tournament_series child where child.finals_parent_series_id=selected.id) then
    raise exception 'Secondary final bracket requires general ranking and two qualifiers per bracket' using errcode='22023';
  end if;
  if selected.finals_cross_pools = enable_cross_pools then
    return enable_cross_pools;
  end if;
  existing_bracket := exists(
    select 1 from public.tournament_final_seeds seed
    where seed.tournament_id=target_tournament_id
      and seed.series_id=target_series_id
  );
  -- Eight-team bracket cannot be reconfigured after any generation.
  if existing_bracket and selected.finals_qualifier_count=8 then
    raise exception 'Eight-team crossed bracket is locked after generation'
      using errcode='P0001';
  end if;
  if existing_bracket and (
    exists(select 1 from public.tournament_matches m
      where m.tournament_id=target_tournament_id
        and m.series_id=target_series_id
        and m.phase='finals'
        and (m.final_round_number<>0 or m.display_order not in (0,1)))
    or (select count(*) from public.tournament_matches m
      where m.tournament_id=target_tournament_id
        and m.series_id=target_series_id and m.phase='finals') <> 2
    or exists(select 1 from public.tournament_matches m
      join public.tournament_match_results r on r.match_id=m.id
      where m.tournament_id=target_tournament_id and m.series_id=target_series_id
        and m.phase='finals')
    or exists(select 1 from public.tournament_matches m
      join public.tournament_match_events e on e.match_id=m.id
      where m.tournament_id=target_tournament_id and m.series_id=target_series_id
        and m.phase='finals')
  ) then
    raise exception 'Existing final bracket has results, publications or advanced rounds'
      using errcode='P0001';
  end if;
  if enable_cross_pools and (
      selected.finals_qualifier_count not in (6,8)
      or (select count(*) from public.tournament_pools p
          where p.series_id=target_series_id)<>2
      or exists(select 1 from public.tournament_pools p
          where p.series_id=target_series_id and
          (select count(*) from public.tournament_pool_teams pt
             where pt.pool_id=p.id)<>selected.finals_qualifier_count/2)
    ) then
    raise exception 'Cross-pool bracket requires two equal pools of three or four'
      using errcode='P0001';
  end if;
  if existing_bracket then
    -- Produce the full target seed order before touching any saved pairing.
    if enable_cross_pools then
      select array_agg(team_id order by desired_seed) into target_seed_order
      from (
        select
          (team.value->>'team_id')::uuid team_id,
          case (pool.value->>'number')::integer
            when 1 then case (team.value->>'position')::integer
              when 1 then 1 when 2 then 4 when 3 then 6 end
            when 2 then case (team.value->>'position')::integer
              when 1 then 2 when 2 then 3 when 3 then 5 end
          end desired_seed
        from jsonb_array_elements(
          coalesce(public.get_tournament_rankings(target_tournament_id)->'series','[]'::jsonb)
        ) serie(value)
        cross join lateral jsonb_array_elements(
          coalesce(serie.value->'pools','[]'::jsonb)
        ) pool(value)
        cross join lateral jsonb_array_elements(
          coalesce(pool.value->'teams','[]'::jsonb)
        ) team(value)
        where (serie.value->>'id')::uuid=target_series_id
      ) mapped;
    else
      select array_agg(r.team_id order by r.position)
      into target_seed_order
      from public.tournament_general_ranking_rows(
        target_tournament_id,target_series_id
      ) r where r.position<=6;
    end if;
    if cardinality(target_seed_order)<>6
      or exists(select 1 from unnest(target_seed_order) id
        where not exists(select 1 from public.tournament_final_seeds seed
          where seed.tournament_id=target_tournament_id
            and seed.series_id=target_series_id and seed.team_id=id))
    then
      raise exception 'Existing bracket and official pool standings are inconsistent'
        using errcode='P0001';
    end if;

    -- An existing MANUAL placement stays at its date and hour only when both
    -- newly paired teams explicitly declared that slot. Fail atomically otherwise.
    if exists(
      select 1 from public.tournament_matches m
      join public.tournament_match_planning mp on mp.match_id=m.id
      where m.tournament_id=target_tournament_id
        and m.series_id=target_series_id and m.phase='finals'
        and (
          not exists(select 1 from public.tournament_team_availability_slots a
            where a.tournament_id=target_tournament_id
              and a.team_id=case when m.display_order=0
                then target_seed_order[3] else target_seed_order[4] end
              and a.play_date=mp.play_date
              and a.starts_at=mp.starts_at and a.ends_at=mp.ends_at)
          or not exists(select 1 from public.tournament_team_availability_slots a
            where a.tournament_id=target_tournament_id
              and a.team_id=case when m.display_order=0
                then target_seed_order[6] else target_seed_order[5] end
              and a.play_date=mp.play_date
              and a.starts_at=mp.starts_at and a.ends_at=mp.ends_at)
        )
    ) then
      raise exception 'New cross-pool opponents are not both available for existing fixtures'
        using errcode='P0001';
    end if;

    update public.tournament_final_seeds seed set seed=seed.seed+100
      where seed.tournament_id=target_tournament_id
        and seed.series_id=target_series_id;
    for seed_i in 1..6 loop
      update public.tournament_final_seeds seed set seed=seed_i
      where seed.tournament_id=target_tournament_id
        and seed.series_id=target_series_id
        and seed.team_id=target_seed_order[seed_i];
    end loop;

    for seed_i in 0..1 loop
      first_team := target_seed_order[3+seed_i];
      second_team := target_seed_order[case when seed_i=0 then 6 else 5 end];
      update public.tournament_matches m set
        team_a_id=first_team, team_b_id=second_team,
        final_seed_a=3+seed_i,
        final_seed_b=case when seed_i=0 then 6 else 5 end,
        updated_at=now()
      where m.tournament_id=target_tournament_id
        and m.series_id=target_series_id
        and m.phase='finals' and m.final_round_number=0
        and m.display_order=seed_i;
    end loop;
  end if;

  update public.tournament_series set finals_cross_pools=enable_cross_pools
    where id=target_series_id;
  insert into public.tournament_audit_log(
    tournament_id,action,payload,created_by
  ) values(
    target_tournament_id,'final_cross_pools_changed',
    jsonb_build_object(
      'series_id',target_series_id,
      'enabled',enable_cross_pools,
      'existing_bracket_repaired',existing_bracket
    ),auth.uid()
  );
  return enable_cross_pools;
end;
$function$;


CREATE OR REPLACE FUNCTION public.get_public_tournament_results(target_tournament_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  target_tournament public.tournaments;
begin
  select tournament.*
  into target_tournament
  from public.tournaments as tournament
  where tournament.id = target_tournament_id;

  if target_tournament.id is null then
    return null;
  end if;

  if not (
    target_tournament.status in (
      'planning_published',
      'in_progress',
      'completed',
      'archived'
    )
    or exists (
      select 1
      from public.tournament_matches as match
      join public.tournament_match_events as link on link.match_id = match.id
      join public.events as event on event.id = link.event_id
      where match.tournament_id = target_tournament.id
        and event.publication_status = 'published'
    )
    or exists (
      select 1
      from public.tournament_matches as match
      join public.tournament_match_results as result
        on result.match_id = match.id
       and result.status = 'validated'
      where match.tournament_id = target_tournament.id
    )
    or exists (
      select 1
      from public.tournament_final_seeds as seed
      where seed.tournament_id = target_tournament.id
    )
  ) then
    return null;
  end if;

  return jsonb_build_object(
    'tournament_id', target_tournament.id,
    'tournament_name', target_tournament.name,
    'status', target_tournament.status,
    'series', coalesce((
      select jsonb_agg(
        jsonb_build_object(
          'id', series.id,
          'name', series.name,
          'finals_parent_series_id', series.finals_parent_series_id,
          'color', series.color,
          'display_order', series.display_order,
          'qualifier_count', series.finals_qualifier_count,
          'finals_cross_pools', series.finals_cross_pools,
          'finals_generated', exists (
            select 1
            from public.tournament_final_seeds as seed
            where seed.tournament_id = target_tournament.id
              and seed.series_id = series.id
          ),
          'final_seeds', coalesce((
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
          ), '[]'::jsonb),
          'final_matches', coalesce((
            select jsonb_agg(
              jsonb_build_object(
                'id', match.id,
                'round', match.final_round,
                'round_number', match.final_round_number,
                'display_order', match.display_order,
                'seed_a', match.final_seed_a,
                'seed_b', match.final_seed_b,
                'team_a_id', match.team_a_id,
                'team_a_label', public.tournament_team_public_label(match.team_a_id),
                'team_b_id', match.team_b_id,
                'team_b_label', public.tournament_team_public_label(match.team_b_id),
                'published', event.publication_status = 'published',
                'play_date', case
                  when event.publication_status = 'published'
                    or result.status = 'validated'
                    then planning.play_date
                  else null
                end,
                'starts_at', case
                  when event.publication_status = 'published'
                    or result.status = 'validated'
                    then planning.starts_at
                  else null
                end,
                'ends_at', case
                  when event.publication_status = 'published'
                    or result.status = 'validated'
                    then planning.ends_at
                  else null
                end,
                'resource_name', case
                  when event.publication_status = 'published'
                    or result.status = 'validated'
                    then resource.name
                  else null
                end,
                'result_status', result.status,
                'winner_team_id', case
                  when result.status = 'validated' then result.winner_team_id
                  else null
                end,
                'score', case
                  when result.status = 'validated' then result.score
                  else null
                end,
                'team_a_sets', case
                  when result.status = 'validated' then result.team_a_sets
                  else null
                end,
                'team_b_sets', case
                  when result.status = 'validated' then result.team_b_sets
                  else null
                end
              )
              order by match.final_round_number, match.display_order
            )
            from public.tournament_matches as match
            left join public.tournament_match_results as result
              on result.match_id = match.id
            left join public.tournament_match_planning as planning
              on planning.match_id = match.id
            left join public.reservable_resources as resource
              on resource.id = planning.resource_id
            left join public.tournament_match_events as event_link
              on event_link.match_id = match.id
            left join public.events as event
              on event.id = event_link.event_id
            where match.tournament_id = target_tournament.id
              and match.series_id = series.id
              and match.phase = 'finals'
          ), '[]'::jsonb),
          'pools', coalesce((
            select jsonb_agg(
              jsonb_build_object(
                'id', pool.id,
                'number', pool.display_order + 1,
                'matches', coalesce((
                  select jsonb_agg(
                    jsonb_build_object(
                      'id', match.id,
                      'display_order', match.display_order,
                      'team_a_id', match.team_a_id,
                      'team_a_label', public.tournament_team_public_label(match.team_a_id),
                      'team_b_id', match.team_b_id,
                      'team_b_label', public.tournament_team_public_label(match.team_b_id),
                      'play_date', planning.play_date,
                      'starts_at', planning.starts_at,
                      'ends_at', planning.ends_at,
                      'scheduled_start_at', public.tournament_planning_starts_at(
                        planning.play_date,
                        planning.starts_at,
                        resource.timezone
                      ),
                      'scheduled_end_at', public.tournament_planning_starts_at(
                        planning.play_date,
                        planning.ends_at,
                        resource.timezone
                      ),
                      'resource_name', resource.name,
                      'result_status', result.status,
                      'score', case
                        when result.status = 'validated' then result.score
                        else null
                      end,
                      'team_a_sets', case
                        when result.status = 'validated' then result.team_a_sets
                        else null
                      end,
                      'team_b_sets', case
                        when result.status = 'validated' then result.team_b_sets
                        else null
                      end
                    )
                    order by planning.play_date, planning.starts_at, match.display_order
                  )
                  from public.tournament_matches as match
                  join public.tournament_match_planning as planning
                    on planning.match_id = match.id
                  join public.reservable_resources as resource
                    on resource.id = planning.resource_id
                  left join public.tournament_match_results as result
                    on result.match_id = match.id
                  where match.pool_id = pool.id
                    and match.phase = 'pools'
                ), '[]'::jsonb)
              )
              order by pool.display_order
            )
            from public.tournament_pools as pool
            where pool.tournament_id = target_tournament.id
              and pool.series_id = series.id
          ), '[]'::jsonb)
        )
        order by series.display_order, series.name
      )
      from public.tournament_series as series
      where series.tournament_id = target_tournament.id
        and (series.enabled or series.finals_parent_series_id is not null)
    ), '[]'::jsonb)
  );
end;
$function$;


CREATE OR REPLACE FUNCTION public.prevent_pool_result_change_after_finals_generation()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  target_match_id uuid;
  target_match public.tournament_matches;
begin
  target_match_id := case
    when tg_op = 'DELETE' then old.match_id
    else new.match_id
  end;

  select match.*
  into target_match
  from public.tournament_matches as match
  where match.id = target_match_id;

  if target_match.id is not null
    and target_match.phase = 'pools'
    and exists (
      select 1
      from public.tournament_final_seeds as seed
      where seed.tournament_id = target_match.tournament_id
        and (seed.series_id = target_match.series_id or exists(select 1 from public.tournament_series c where c.id=seed.series_id and c.finals_parent_series_id=target_match.series_id))
    ) then
    raise exception 'Pool results are locked after finals generation'
      using errcode = 'P0001';
  end if;

  if tg_op = 'DELETE' then
    return old;
  end if;

  return new;
end;
$function$;


CREATE OR REPLACE FUNCTION public.admin_get_tournament(target_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  target_club_id uuid := public.admin_current_club_id();
  result jsonb;
begin
  if not public.has_club_permission(target_club_id, 'tournaments.manage') then
    raise exception 'Forbidden' using errcode = '42501';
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
      where series.tournament_id = tournament.id and series.finals_parent_series_id is null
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
  where tournament.id = target_id
    and tournament.club_id = target_club_id;

  if result is null then
    raise exception 'Tournament not found' using errcode = 'P0002';
  end if;

  return result;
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
      where series.tournament_id = tournament.id and series.finals_parent_series_id is null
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


CREATE OR REPLACE FUNCTION public.admin_list_tournament_teams(target_tournament_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  target_club_id uuid := public.admin_current_club_id();
  result jsonb;
begin
  if not public.has_club_permission(target_club_id, 'tournaments.manage') then
    raise exception 'Forbidden' using errcode = '42501';
  end if;

  perform public.sync_tournament_registration_states(target_club_id);

  select jsonb_build_object(
    'tournament', jsonb_build_object(
      'id', tournament.id,
      'name', tournament.name,
      'status', tournament.status,
      'registration_opens_at', tournament.registration_opens_at,
      'registration_closes_at', tournament.registration_closes_at
    ),
    'series', (
      select coalesce(
        jsonb_agg(
          jsonb_build_object(
            'id', series.id,
            'name', series.name,
            'capacity', series.capacity,
            'enabled', series.enabled,
            'reserved_count', public.tournament_series_reserved_count(series.id, null),
            'accepted_count', (
              select count(*)
              from public.tournament_teams as accepted_team
              where accepted_team.series_id = series.id
                and accepted_team.status = 'accepted'
            )
          )
          order by series.display_order, series.name
        ),
        '[]'::jsonb
      )
      from public.tournament_series as series
      where series.tournament_id = tournament.id and series.finals_parent_series_id is null
    ),
    'teams', (
      select coalesce(
        jsonb_agg(
          jsonb_build_object(
            'id', team.id,
            'series_id', team.series_id,
            'series_name', series.name,
            'status', team.status,
            'contact_email', team.contact_email,
            'contact_phone', team.contact_phone,
            'comments', team.comments,
            'submitted_by', team.submitted_by,
            'registered_at', team.registered_at,
            'updated_at', team.updated_at,
            'players', (
              select coalesce(
                jsonb_agg(
                  jsonb_build_object(
                    'member_id', player.member_id,
                    'nickname', player.nickname, 'first_name', player.first_name,
                    'last_name', player.last_name,
                    'email', player.email,
                    'phone', player.phone,
                    'role', player.role
                  )
                  order by player.display_order
                ),
                '[]'::jsonb
              )
              from public.tournament_team_players as player
              where player.team_id = team.id
            ),
            'availability_rules', (
              select coalesce(
                jsonb_agg(
                  jsonb_build_object(
                    'kind', rule.kind,
                    'weekday', rule.weekday,
                    'starts_at', rule.starts_at,
                    'ends_at', rule.ends_at
                  )
                  order by rule.display_order, rule.weekday, rule.starts_at
                ),
                '[]'::jsonb
              )
              from public.tournament_team_availability_rules as rule
              where rule.team_id = team.id
            )
          )
          order by series.display_order, team.registered_at, team.id
        ),
        '[]'::jsonb
      )
      from public.tournament_teams as team
      join public.tournament_series as series on series.id = team.series_id
      where team.tournament_id = tournament.id
    )
  )
  into result
  from public.tournaments as tournament
  where tournament.id = target_tournament_id
    and tournament.club_id = target_club_id;

  if result is null then
    raise exception 'Tournament not found' using errcode = 'P0002';
  end if;

  return result;
end;
$function$;


CREATE OR REPLACE FUNCTION public.admin_list_tournament_teams_for_club(target_club_id uuid, target_tournament_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  result jsonb;
begin
  if auth.uid() is null or target_club_id is null or not coalesce((public.can_administer_club(target_club_id, 'tournaments.manage') or pilotoki_private.has_active_platform_lease(auth.uid(), target_club_id)), false) then
    raise exception 'Forbidden' using errcode = '42501';
  end if;

  if not exists (select 1 from public.tournaments t where t.id = target_tournament_id and t.club_id = target_club_id) then
    raise exception 'Tournament not found' using errcode = 'P0002';
  end if;
  perform public.sync_tournament_registration_states(target_club_id);

  select jsonb_build_object(
    'tournament', jsonb_build_object(
      'id', tournament.id,
      'name', tournament.name,
      'status', tournament.status,
      'registration_opens_at', tournament.registration_opens_at,
      'registration_closes_at', tournament.registration_closes_at
    ),
    'series', (
      select coalesce(
        jsonb_agg(
          jsonb_build_object(
            'id', series.id,
            'name', series.name,
            'capacity', series.capacity,
            'enabled', series.enabled,
            'reserved_count', public.tournament_series_reserved_count(series.id, null),
            'accepted_count', (
              select count(*)
              from public.tournament_teams as accepted_team
              where accepted_team.series_id = series.id
                and accepted_team.status = 'accepted'
            )
          )
          order by series.display_order, series.name
        ),
        '[]'::jsonb
      )
      from public.tournament_series as series
      where series.tournament_id = tournament.id and series.finals_parent_series_id is null
    ),
    'teams', (
      select coalesce(
        jsonb_agg(
          jsonb_build_object(
            'id', team.id,
            'series_id', team.series_id,
            'series_name', series.name,
            'status', team.status,
            'contact_email', team.contact_email,
            'contact_phone', team.contact_phone,
            'comments', team.comments,
            'submitted_by', team.submitted_by,
            'registered_at', team.registered_at,
            'updated_at', team.updated_at,
            'players', (
              select coalesce(
                jsonb_agg(
                  jsonb_build_object(
                    'member_id', player.member_id,
                    'nickname', player.nickname, 'first_name', player.first_name,
                    'last_name', player.last_name,
                    'email', player.email,
                    'phone', player.phone,
                    'role', player.role
                  )
                  order by player.display_order
                ),
                '[]'::jsonb
              )
              from public.tournament_team_players as player
              where player.team_id = team.id
            ),
            'availability_rules', (
              select coalesce(
                jsonb_agg(
                  jsonb_build_object(
                    'kind', rule.kind,
                    'weekday', rule.weekday,
                    'starts_at', rule.starts_at,
                    'ends_at', rule.ends_at
                  )
                  order by rule.display_order, rule.weekday, rule.starts_at
                ),
                '[]'::jsonb
              )
              from public.tournament_team_availability_rules as rule
              where rule.team_id = team.id
            )
          )
          order by series.display_order, team.registered_at, team.id
        ),
        '[]'::jsonb
      )
      from public.tournament_teams as team
      join public.tournament_series as series on series.id = team.series_id
      where team.tournament_id = tournament.id
    )
  )
  into result
  from public.tournaments as tournament
  where tournament.id = target_tournament_id
    and tournament.club_id = target_club_id;

  if result is null then
    raise exception 'Tournament not found' using errcode = 'P0002';
  end if;

  return result;
end;
$function$;


CREATE OR REPLACE FUNCTION public.admin_list_tournaments()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  target_club_id uuid := public.admin_current_club_id();
begin
  if not public.has_club_permission(target_club_id, 'tournaments.manage') then
    raise exception 'Forbidden' using errcode = '42501';
  end if;

  perform public.sync_tournament_registration_states(target_club_id);

  return (
    select coalesce(
      jsonb_agg(
        jsonb_build_object(
          'id', tournament.id,
          'name', tournament.name,
          'season_id', tournament.season_id,
          'season_name', season.name,
          'starts_on', tournament.starts_on,
          'ends_on', tournament.ends_on,
          'pool_starts_on', tournament.pool_starts_on,
          'pool_ends_on', tournament.pool_ends_on,
          'finals_starts_on', tournament.finals_starts_on,
          'finals_ends_on', tournament.finals_ends_on,
          'registration_opens_at', tournament.registration_opens_at,
          'registration_closes_at', tournament.registration_closes_at,
          'status', tournament.status,
          'series_count', (
            select count(*)
            from public.tournament_series as series
            where series.tournament_id = tournament.id and series.finals_parent_series_id is null
          ),
          'resource_count', (
            select count(*)
            from public.tournament_resources as selected
            where selected.tournament_id = tournament.id
          ),
          'updated_at', tournament.updated_at
        )
        order by tournament.starts_on desc, tournament.name
      ),
      '[]'::jsonb
    )
    from public.tournaments as tournament
    join public.club_seasons as season on season.id = tournament.season_id
    where tournament.club_id = target_club_id
  );
end;
$function$;


CREATE OR REPLACE FUNCTION public.platform_admin_list_tournaments(target_club_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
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

  return (
    select coalesce(
      jsonb_agg(
        jsonb_build_object(
          'id', tournament.id,
          'name', tournament.name,
          'season_id', tournament.season_id,
          'season_name', season.name,
          'starts_on', tournament.starts_on,
          'ends_on', tournament.ends_on,
          'pool_starts_on', tournament.pool_starts_on,
          'pool_ends_on', tournament.pool_ends_on,
          'finals_starts_on', tournament.finals_starts_on,
          'finals_ends_on', tournament.finals_ends_on,
          'registration_opens_at', tournament.registration_opens_at,
          'registration_closes_at', tournament.registration_closes_at,
          'status', tournament.status,
          'series_count', (
            select count(*)
            from public.tournament_series as series
            where series.tournament_id = tournament.id and series.finals_parent_series_id is null
          ),
          'resource_count', (
            select count(*)
            from public.tournament_resources as selected
            where selected.tournament_id = tournament.id
          ),
          'updated_at', tournament.updated_at
        )
        order by tournament.starts_on desc, tournament.name
      ),
      '[]'::jsonb
    )
    from public.tournaments as tournament
    join public.club_seasons as season on season.id = tournament.season_id
      and season.club_id = target_club_id
    where tournament.club_id = target_club_id
  );
end;
$function$;


CREATE OR REPLACE FUNCTION public.admin_update_tournament_series_pool_deadlines(target_tournament_id uuid, payload jsonb, target_club_id uuid DEFAULT NULL::uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
      where p.tournament_id=target_tournament_id and (m.series_id=target_series.id or exists(select 1 from public.tournament_series c where c.id=m.series_id and c.finals_parent_series_id=target_series.id))
        and ((m.phase='pools' and p.play_date>effective_date)
          or (m.phase='finals' and p.play_date<=effective_date))
    ) or exists (
      select 1 from public.tournament_final_planning_nodes n
      where n.tournament_id=target_tournament_id and (n.series_id=target_series.id or exists(select 1 from public.tournament_series c where c.id=n.series_id and c.finals_parent_series_id=target_series.id)) and n.play_date<=effective_date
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
$function$;


CREATE OR REPLACE FUNCTION public.get_tournament_general_rankings(target_tournament_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  target_tournament public.tournaments;
  rules public.tournament_sporting_rules;
begin
  select tournament.*
  into target_tournament
  from public.tournaments as tournament
  where tournament.id = target_tournament_id;

  if target_tournament.id is null then
    return null;
  end if;

  if target_tournament.status not in (
    'pools_validated',
    'planning_generated',
    'planning_published',
    'in_progress',
    'completed',
    'archived'
  ) then
    return null;
  end if;

  select sporting_rules.*
  into rules
  from public.tournament_sporting_rules as sporting_rules
  where sporting_rules.tournament_id = target_tournament.id;

  if rules.tournament_id is null then
    return null;
  end if;

  return jsonb_build_object(
    'tournament_id', target_tournament.id,
    'tournament_name', target_tournament.name,
    'status', target_tournament.status,
    'ranking_mode', rules.ranking_mode,
    'goal_average_mode', rules.goal_average_mode,
    'series', coalesce((
      select jsonb_agg(series_payload order by display_order, series_name)
      from (
        select
          series.display_order,
          series.name as series_name,
          jsonb_build_object(
            'id', series.id,
            'name', series.name,
            'qualifier_count', (series.finals_qualifier_count+coalesce(child.finals_qualifier_count,0)),
            'principal_qualifier_count',series.finals_qualifier_count,
            'secondary_qualifier_count',coalesce(child.finals_qualifier_count,0),
            'total_teams', (
              select count(*)::integer
              from public.tournament_general_ranking_rows(
                target_tournament.id,
                series.id
              )
            ),
            'total_matches', (
              select count(*)::integer
              from public.tournament_matches as match
              join public.tournament_pools as pool on pool.id = match.pool_id
              where pool.tournament_id = target_tournament.id
                and pool.series_id = series.id
            ),
            'validated_matches', (
              select count(*)::integer
              from public.tournament_matches as match
              join public.tournament_pools as pool on pool.id = match.pool_id
              join public.tournament_match_results as result
                on result.match_id = match.id
               and result.status = 'validated'
              where pool.tournament_id = target_tournament.id
                and pool.series_id = series.id
            ),
            'cutoff_tie', coalesce((
              select bool_or(
                (series.finals_qualifier_count+coalesce(child.finals_qualifier_count,0)) > 0
                and ranking.tie_first_position <= (series.finals_qualifier_count+coalesce(child.finals_qualifier_count,0))
                and ranking.tie_last_position > (series.finals_qualifier_count+coalesce(child.finals_qualifier_count,0))
                or (child.id is not null and ranking.tie_first_position <= series.finals_qualifier_count and ranking.tie_last_position > series.finals_qualifier_count)
              )
              from public.tournament_general_ranking_rows(
                target_tournament.id,
                series.id
              ) as ranking
            ), false),
            'teams', coalesce((
              select jsonb_agg(
                jsonb_build_object(
                  'position', ranking.position,
                  'team_id', ranking.team_id,
                  'team_label', ranking.team_label,
                  'pool_number', ranking.pool_number,
                  'matches_played', ranking.matches_played,
                  'total_matches', ranking.total_matches,
                  'wins', ranking.wins,
                  'losses', ranking.losses,
                  'ranking_points', ranking.ranking_points,
                  'ranking_value', ranking.ranking_value,
                  'points_for', ranking.points_for,
                  'points_against', ranking.points_against,
                  'point_difference', ranking.point_difference,
                  'goal_average_value', ranking.goal_average_value,
                  'points_for_per_match', ranking.points_for_per_match,
                  'win_percentage', ranking.win_percentage,
                  'is_tied', ranking.tie_count > 1,
                  'qualification_status', case
                    when (series.finals_qualifier_count+coalesce(child.finals_qualifier_count,0)) = 0 then 'not_configured'
                    when ranking.tie_first_position <= (series.finals_qualifier_count+coalesce(child.finals_qualifier_count,0))
                      and ranking.tie_last_position > (series.finals_qualifier_count+coalesce(child.finals_qualifier_count,0))
                      then 'cutoff_tie'
                    when child.id is not null and ranking.tie_first_position <= series.finals_qualifier_count and ranking.tie_last_position > series.finals_qualifier_count then 'cutoff_tie'
                    when ranking.position <= (series.finals_qualifier_count+coalesce(child.finals_qualifier_count,0))
                      then 'provisional_qualifier'
                    else 'outside'
                  end
                )
                order by ranking.position
              )
              from public.tournament_general_ranking_rows(
                target_tournament.id,
                series.id
              ) as ranking
            ), '[]'::jsonb)
          ) as series_payload
        from public.tournament_series as series
        left join public.tournament_series child on child.finals_parent_series_id=series.id
        where series.tournament_id = target_tournament.id
          and series.enabled
      ) as series_rows
    ), '[]'::jsonb)
  );
end;
$function$;


CREATE OR REPLACE FUNCTION public.tournament_team_qualification_scenario(target_tournament_id uuid, target_series_id uuid, target_team_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  series public.tournament_series;
  rules public.tournament_sporting_rules;
  ranking record;
  remaining_match public.tournament_matches;
  team_remaining integer := 0;
  unrelated_remaining integer := 0;
  series_remaining integer := 0;
  target_points integer;
  margin integer;
  simulated_seed integer;
  best_seed integer := null;
  worst_seed integer := null;
  minimum_win_margin integer := null;
  maximum_qualifying_loss_margin integer := null;
  qualifying_wins integer := 0;
  qualifying_losses integer := 0;
  total_win_scenarios integer := 0;
  total_loss_scenarios integer := 0;
  score jsonb;
  status text;
  message text;
  principal_count integer;
  secondary_count integer;
begin
  select tournament_series.*
  into series
  from public.tournament_series as tournament_series
  where tournament_series.id = target_series_id
    and tournament_series.tournament_id = target_tournament_id;

  if series.id is null then
    return null;
  end if;

  principal_count := series.finals_qualifier_count;
  select coalesce((select s.finals_qualifier_count from public.tournament_series s where s.finals_parent_series_id=series.id),0) into secondary_count;
  series.finals_qualifier_count := principal_count + secondary_count;

  select sporting_rules.*
  into rules
  from public.tournament_sporting_rules as sporting_rules
  where sporting_rules.tournament_id = target_tournament_id;

  select *
  into ranking
  from public.tournament_general_ranking_rows(
    target_tournament_id,
    target_series_id
  ) as row
  where row.team_id = target_team_id;

  if ranking.team_id is null then
    return null;
  end if;

  if series.finals_qualifier_count = 0 then
    return jsonb_build_object(
      'tournament_id', target_tournament_id,
      'series_id', target_series_id,
      'team_id', target_team_id,
      'status', 'not_configured',
      'current_position', ranking.position,
      'qualifier_count', 0,
      'remaining_matches', ranking.total_matches - ranking.matches_played,
      'best_possible_position', null,
      'worst_possible_position', null,
      'minimum_win_margin', null,
      'depends_on_others', true,
      'message', 'Le nombre de qualifiés n’est pas encore configuré pour cette série.'
    );
  end if;

  select count(*)::integer
  into series_remaining
  from public.tournament_matches as match
  join public.tournament_pools as pool on pool.id = match.pool_id
  left join public.tournament_match_results as result
    on result.match_id = match.id
   and result.status = 'validated'
  where pool.tournament_id = target_tournament_id
    and pool.series_id = target_series_id
    and result.id is null;

  team_remaining := greatest(ranking.total_matches - ranking.matches_played, 0);

  if series_remaining = 0 then
    if ranking.position <= series.finals_qualifier_count then
      status := 'qualified';
      message := format(
        'Qualification acquise : votre équipe termine %se sur %s qualifiés.',
        ranking.position,
        series.finals_qualifier_count
      );
    else
      status := 'eliminated';
      message := format(
        'Phase de poules terminée : votre équipe termine %se, hors des %s places qualificatives.',
        ranking.position,
        series.finals_qualifier_count
      );
    end if;

    if secondary_count > 0 then
      if (ranking.tie_first_position <= principal_count and ranking.tie_last_position > principal_count)
        or (ranking.tie_first_position <= series.finals_qualifier_count and ranking.tie_last_position > series.finals_qualifier_count) then
        status := 'possible';
        message := 'Égalité à départager avant de confirmer votre tableau de phase finale.';
      elsif ranking.position <= principal_count then
        message := 'Qualification acquise pour le tableau principal.';
      elsif ranking.position <= series.finals_qualifier_count then
        message := 'Qualification acquise pour le tableau secondaire.';
      end if;
    end if;
    return jsonb_build_object(
      'tournament_id', target_tournament_id,
      'series_id', target_series_id,
      'team_id', target_team_id,
      'status', status,
      'current_position', ranking.position,
      'qualifier_count', series.finals_qualifier_count,
      'remaining_matches', 0,
      'best_possible_position', ranking.position,
      'worst_possible_position', ranking.position,
      'minimum_win_margin', null,
      'depends_on_others', false,
      'message', message
    );
  end if;

  if team_remaining = 1 then
    select match.*
    into remaining_match
    from public.tournament_matches as match
    join public.tournament_pools as pool on pool.id = match.pool_id
    left join public.tournament_match_results as result
      on result.match_id = match.id
     and result.status = 'validated'
    where pool.tournament_id = target_tournament_id
      and pool.series_id = target_series_id
      and target_team_id in (match.team_a_id, match.team_b_id)
      and result.id is null
    order by match.display_order, match.id
    limit 1;

    select count(*)::integer
    into unrelated_remaining
    from public.tournament_matches as match
    join public.tournament_pools as pool on pool.id = match.pool_id
    left join public.tournament_match_results as result
      on result.match_id = match.id
     and result.status = 'validated'
    where pool.tournament_id = target_tournament_id
      and pool.series_id = target_series_id
      and target_team_id not in (match.team_a_id, match.team_b_id)
      and result.id is null;
  end if;

  -- Cas précis actuellement utilisé au tournoi PCL : dernière partie en jeu
  -- simple et tous les autres matchs de la série déjà figés. On simule chaque
  -- score légal afin de ne jamais annoncer un écart approximatif.
  if team_remaining = 1
    and unrelated_remaining = 0
    and remaining_match.id is not null
    and rules.match_format = 'single_game'
  then
    target_points := rules.single_game_points;

    for margin in 1..target_points
    loop
      total_win_scenarios := total_win_scenarios + 1;
      if remaining_match.team_a_id = target_team_id then
        score := jsonb_build_object(
          'sets', jsonb_build_array(jsonb_build_object(
            'team_a', target_points,
            'team_b', target_points - margin
          ))
        );
      else
        score := jsonb_build_object(
          'sets', jsonb_build_array(jsonb_build_object(
            'team_a', target_points - margin,
            'team_b', target_points
          ))
        );
      end if;

      simulated_seed := public.tournament_simulated_general_seed(
        target_tournament_id,
        target_series_id,
        remaining_match.id,
        score,
        target_team_id
      );

      best_seed := least(coalesce(best_seed, simulated_seed), simulated_seed);
      worst_seed := greatest(coalesce(worst_seed, simulated_seed), simulated_seed);

      if simulated_seed <= series.finals_qualifier_count then
        qualifying_wins := qualifying_wins + 1;
        minimum_win_margin := least(coalesce(minimum_win_margin, margin), margin);
      end if;
    end loop;

    for margin in 1..target_points
    loop
      total_loss_scenarios := total_loss_scenarios + 1;
      if remaining_match.team_a_id = target_team_id then
        score := jsonb_build_object(
          'sets', jsonb_build_array(jsonb_build_object(
            'team_a', target_points - margin,
            'team_b', target_points
          ))
        );
      else
        score := jsonb_build_object(
          'sets', jsonb_build_array(jsonb_build_object(
            'team_a', target_points,
            'team_b', target_points - margin
          ))
        );
      end if;

      simulated_seed := public.tournament_simulated_general_seed(
        target_tournament_id,
        target_series_id,
        remaining_match.id,
        score,
        target_team_id
      );

      best_seed := least(coalesce(best_seed, simulated_seed), simulated_seed);
      worst_seed := greatest(coalesce(worst_seed, simulated_seed), simulated_seed);

      if simulated_seed <= series.finals_qualifier_count then
        qualifying_losses := qualifying_losses + 1;
        maximum_qualifying_loss_margin := greatest(
          coalesce(maximum_qualifying_loss_margin, margin),
          margin
        );
      end if;
    end loop;

    if qualifying_wins = total_win_scenarios
      and qualifying_losses = total_loss_scenarios
    then
      status := 'qualified';
      message := 'Qualification acquise : aucun résultat de votre dernière partie ne peut vous sortir des places qualificatives.';
    elsif qualifying_wins = 0 and qualifying_losses = 0 then
      status := 'eliminated';
      message := 'Élimination certaine : même le meilleur résultat possible lors de votre dernière partie ne permet plus d’atteindre les places qualificatives.';
    elsif qualifying_losses > 0 then
      status := 'possible';
      message := format(
        'Votre qualification est entre vos mains : une victoire vous qualifie. Une défaite de %s point(s) d’écart au maximum peut encore suffire.',
        maximum_qualifying_loss_margin
      );
    elsif minimum_win_margin is not null and minimum_win_margin > 1 then
      status := 'must_win';
      message := format(
        'Victoire obligatoire aujourd’hui avec au moins %s points d’écart pour entrer dans les %s premiers.',
        minimum_win_margin,
        series.finals_qualifier_count
      );
    else
      status := 'must_win';
      message := format(
        'Victoire obligatoire aujourd’hui pour entrer dans les %s premiers.',
        series.finals_qualifier_count
      );
    end if;

    return jsonb_build_object(
      'tournament_id', target_tournament_id,
      'series_id', target_series_id,
      'team_id', target_team_id,
      'status', status,
      'current_position', ranking.position,
      'qualifier_count', series.finals_qualifier_count,
      'remaining_matches', team_remaining,
      'best_possible_position', best_seed,
      'worst_possible_position', worst_seed,
      'minimum_win_margin', minimum_win_margin,
      'depends_on_others', false,
      'message', message
    );
  end if;

  if ranking.position <= series.finals_qualifier_count then
    status := 'provisional';
    message := format(
      'Vous êtes provisoirement %se et dans les %s places qualificatives. La situation sera recalculée après chaque résultat.',
      ranking.position,
      series.finals_qualifier_count
    );
  else
    status := 'possible';
    message := format(
      'Vous êtes actuellement %se pour %s places qualificatives. La qualification reste ouverte et dépend encore de plusieurs résultats.',
      ranking.position,
      series.finals_qualifier_count
    );
  end if;

  return jsonb_build_object(
    'tournament_id', target_tournament_id,
    'series_id', target_series_id,
    'team_id', target_team_id,
    'status', status,
    'current_position', ranking.position,
    'qualifier_count', series.finals_qualifier_count,
    'remaining_matches', team_remaining,
    'best_possible_position', null,
    'worst_possible_position', null,
    'minimum_win_margin', null,
    'depends_on_others', true,
    'message', message
  );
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
     and series.finals_parent_series_id is null
    where series.id is null
  ) then
    raise exception 'Tournament series are invalid' using errcode = '22023';
  end if;

  for existing_series in
    select series.id
    from public.tournament_series as series
    where series.tournament_id = target_id
      and series.finals_parent_series_id is null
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
    and series.finals_parent_series_id is null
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
     and series.finals_parent_series_id is null
    where series.id is null
  ) then
    raise exception 'Tournament series are invalid' using errcode = '22023';
  end if;

  for existing_series in
    select series.id
    from public.tournament_series as series
    where series.tournament_id = target_id
      and series.finals_parent_series_id is null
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
    and series.finals_parent_series_id is null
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

commit;
