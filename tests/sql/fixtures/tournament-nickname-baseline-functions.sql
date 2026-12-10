-- Test-only snapshot of the 18 existing RPC definitions targeted by
-- 20261210132000_tournament_nickname_display_and_finals.sql, as deployed before
-- this change (2026-12-10). No production rows or credentials are included.
-- The isolated fixture deliberately omits unrelated application tables.
-- The migration's exact anchors and DDL are exercised against these definitions;
-- the test separately executes save_tournament_team_children with real rows.
set check_function_bodies = off;

CREATE OR REPLACE FUNCTION public.save_tournament_team_children(target_team_id uuid, target_tournament_id uuid, target_club_id uuid, players jsonb, availability_rules jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  item jsonb;
  item_index integer := 0;
  item_member_id uuid;
  item_role text;
  item_first_name text;
  item_last_name text;
  item_kind text;
  item_weekday integer;
  item_starts_at time;
  item_ends_at time;
begin
  if jsonb_typeof(coalesce(players, '[]'::jsonb)) <> 'array'
    or jsonb_array_length(coalesce(players, '[]'::jsonb)) <> 2 then
    raise exception 'A tournament team must contain exactly two players'
      using errcode = '22023';
  end if;

  if jsonb_typeof(coalesce(availability_rules, '[]'::jsonb)) <> 'array' then
    raise exception 'Tournament availability rules are invalid'
      using errcode = '22023';
  end if;

  -- Valider tous les joueurs avant de remplacer les lignes existantes.
  item_index := 0;
  for item in select value from jsonb_array_elements(players)
  loop
    item_role := coalesce(item->>'role', '');
    item_first_name := btrim(coalesce(item->>'first_name', ''));
    item_last_name := btrim(coalesce(item->>'last_name', ''));
    item_member_id := nullif(item->>'member_id', '')::uuid;

    if item_role not in ('front', 'back')
      or item_first_name = ''
      or item_last_name = '' then
      raise exception 'Tournament players are invalid' using errcode = '22023';
    end if;

    if item_member_id is not null then
      if not exists (
        select 1
        from public.club_members as member
        where member.id = item_member_id
          and member.club_id = target_club_id
          and member.is_active
      ) then
        raise exception 'Tournament member is invalid' using errcode = '22023';
      end if;

      if exists (
        select 1
        from public.tournament_team_players as existing_player
        join public.tournament_teams as existing_team
          on existing_team.id = existing_player.team_id
        where existing_player.tournament_id = target_tournament_id
          and existing_player.member_id = item_member_id
          and existing_player.team_id <> target_team_id
          and existing_team.status in ('pending', 'accepted')
      ) then
        raise exception 'A player can only belong to one active team per tournament'
          using errcode = '23505';
      end if;
    end if;

    item_index := item_index + 1;
  end loop;

  if (
    select count(distinct value->>'role')
    from jsonb_array_elements(players)
  ) <> 2 then
    raise exception 'A team must contain one front player and one back player'
      using errcode = '22023';
  end if;

  -- Valider les disponibilités avant remplacement.
  for item in select value from jsonb_array_elements(coalesce(availability_rules, '[]'::jsonb))
  loop
    item_kind := coalesce(item->>'kind', '');
    item_weekday := nullif(item->>'weekday', '')::integer;
    item_starts_at := nullif(item->>'starts_at', '')::time;
    item_ends_at := nullif(item->>'ends_at', '')::time;

    if item_kind not in ('unavailable', 'preferred', 'possible')
      or item_weekday is null
      or item_weekday < 0
      or item_weekday > 6
      or item_starts_at is null
      or item_ends_at is null
      or item_ends_at <= item_starts_at then
      raise exception 'Tournament availability rules are invalid'
        using errcode = '22023';
    end if;
  end loop;

  delete from public.tournament_team_players
  where team_id = target_team_id;

  item_index := 0;
  for item in select value from jsonb_array_elements(players)
  loop
    insert into public.tournament_team_players (
      team_id,
      tournament_id,
      member_id,
      role,
      first_name,
      last_name,
      email,
      phone,
      display_order
    )
    values (
      target_team_id,
      target_tournament_id,
      nullif(item->>'member_id', '')::uuid,
      (item->>'role')::public.tournament_player_role,
      btrim(item->>'first_name'),
      btrim(item->>'last_name'),
      btrim(coalesce(item->>'email', '')),
      btrim(coalesce(item->>'phone', '')),
      item_index
    );
    item_index := item_index + 1;
  end loop;

  delete from public.tournament_team_availability_rules
  where team_id = target_team_id;

  item_index := 0;
  for item in select value from jsonb_array_elements(coalesce(availability_rules, '[]'::jsonb))
  loop
    insert into public.tournament_team_availability_rules (
      team_id,
      tournament_id,
      kind,
      weekday,
      starts_at,
      ends_at,
      display_order
    )
    values (
      target_team_id,
      target_tournament_id,
      (item->>'kind')::public.tournament_availability_kind,
      (item->>'weekday')::smallint,
      (item->>'starts_at')::time,
      (item->>'ends_at')::time,
      item_index
    );
    item_index := item_index + 1;
  end loop;
end;
$function$;

CREATE OR REPLACE FUNCTION public.admin_replace_tournament_player(target_team_id uuid, target_role text, replacement jsonb, replacement_reason text DEFAULT 'Blessure'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  actor_id uuid := auth.uid();
  target_team public.tournament_teams%rowtype;
  target_tournament public.tournaments%rowtype;
  old_player public.tournament_team_players%rowtype;
  old_identity public.tournament_external_player_identities%rowtype;
  replacement_identity public.tournament_external_player_identities%rowtype;
  replacement_member public.club_members%rowtype;
  replacement_profile public.profiles%rowtype;
  replacement_member_id uuid := nullif(replacement->>'member_id', '')::uuid;
  replacement_first_name text := btrim(coalesce(replacement->>'first_name', ''));
  replacement_last_name text := btrim(coalesce(replacement->>'last_name', ''));
  replacement_club_name text := btrim(coalesce(replacement->>'club_name', ''));
  replacement_email text := lower(btrim(coalesce(replacement->>'email', '')));
  replacement_phone text := btrim(coalesce(replacement->>'phone', ''));
  normalized_first_name text;
  normalized_last_name text;
  normalized_phone text;
  old_profile_id uuid;
  replacement_profile_id uuid;
  reason_text text := btrim(coalesce(replacement_reason, ''));
begin
  if actor_id is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;

  if target_role not in ('front', 'back') then
    raise exception 'Tournament player role is invalid' using errcode = '22023';
  end if;

  select team.*
  into target_team
  from public.tournament_teams as team
  where team.id = target_team_id
  for update;

  if target_team.id is null then
    raise exception 'Tournament team not found' using errcode = 'P0002';
  end if;

  select tournament.*
  into target_tournament
  from public.tournaments as tournament
  where tournament.id = target_team.tournament_id
  for update;

  if target_tournament.id is null then
    raise exception 'Tournament not found' using errcode = 'P0002';
  end if;

  if not public.has_club_permission(target_tournament.club_id, 'tournaments.manage') then
    raise exception 'Forbidden' using errcode = '42501';
  end if;

  if target_team.status not in ('pending', 'accepted') then
    raise exception 'Tournament team is not active' using errcode = 'P0001';
  end if;

  if target_tournament.status in ('completed', 'archived', 'cancelled') then
    raise exception 'Tournament player replacement is closed' using errcode = 'P0001';
  end if;

  select player.*
  into old_player
  from public.tournament_team_players as player
  where player.team_id = target_team.id
    and player.role::text = target_role
  for update;

  if old_player.id is null then
    raise exception 'Tournament player not found' using errcode = 'P0002';
  end if;

  if reason_text = '' then reason_text := 'Remplacement'; end if;

  if replacement_member_id is not null then
    select member.*
    into replacement_member
    from public.club_members as member
    where member.id = replacement_member_id
      and member.is_active;

    if replacement_member.id is null then
      raise exception 'Tournament member is invalid' using errcode = '22023';
    end if;

    replacement_first_name := btrim(replacement_member.first_name);
    replacement_last_name := btrim(replacement_member.last_name);

    select club.name
    into replacement_club_name
    from public.clubs as club
    where club.id = replacement_member.club_id;

    replacement_email := lower(
      btrim(coalesce(nullif(replacement_member.email, ''), replacement_email))
    );
    replacement_phone := btrim(
      coalesce(nullif(replacement_member.phone, ''), replacement_phone)
    );
  end if;

  if replacement_first_name = ''
    or replacement_last_name = ''
    or replacement_email = ''
    or replacement_phone = '' then
    raise exception 'Tournament replacement player fields are incomplete'
      using errcode = '22023';
  end if;

  normalized_first_name := public.normalize_member_identity(replacement_first_name);
  normalized_last_name := public.normalize_member_identity(replacement_last_name);
  normalized_phone := public.normalize_tournament_phone(replacement_phone);

  if normalized_first_name = '' or normalized_last_name = '' then
    raise exception 'Tournament replacement player fields are incomplete'
      using errcode = '22023';
  end if;

  if public.normalize_member_identity(old_player.first_name) = normalized_first_name
    and public.normalize_member_identity(old_player.last_name) = normalized_last_name
    and lower(btrim(coalesce(old_player.email, ''))) = replacement_email
    and public.normalize_tournament_phone(coalesce(old_player.phone, '')) = normalized_phone then
    raise exception 'Replacement player is unchanged' using errcode = 'P0001';
  end if;

  if replacement_member_id is not null and exists (
    select 1
    from public.tournament_team_players as other_player
    join public.tournament_teams as other_team
      on other_team.id = other_player.team_id
     and other_team.tournament_id = other_player.tournament_id
    where other_player.tournament_id = target_team.tournament_id
      and other_player.id <> old_player.id
      and other_team.series_id = target_team.series_id
      and other_team.status in ('pending', 'accepted')
      and other_player.member_id = replacement_member_id
  ) then
    raise exception 'A player can only belong to one active team per tournament series'
      using errcode = '23505';
  end if;

  if replacement_member_id is not null then
    select profile.*
    into replacement_profile
    from public.profiles as profile
    where profile.id = public.club_member_profile_id(replacement_member_id)
    order by profile.created_at
    limit 1;
  end if;

  if replacement_profile.id is null then
    select profile.*
    into replacement_profile
    from public.profiles as profile
    join auth.users as auth_user on auth_user.id = profile.id
    where lower(btrim(coalesce(profile.email, ''))) = replacement_email
      and auth_user.email_confirmed_at is not null
      and public.normalize_member_identity(coalesce(profile.first_name, '')) = normalized_first_name
      and public.normalize_member_identity(coalesce(profile.last_name, '')) = normalized_last_name
    order by profile.created_at
    limit 1;
  end if;

  replacement_profile_id := replacement_profile.id;

  if replacement_profile_id is not null
    and replacement_member_id is not null
    and public.profile_club_member_id(replacement_profile_id, target_tournament.club_id) is not null
    and public.profile_club_member_id(replacement_profile_id, target_tournament.club_id) <> replacement_member_id then
    raise exception 'Replacement account/member link is inconsistent'
      using errcode = '23505';
  end if;

  if replacement_profile_id is not null and exists (
    select 1
    from public.tournament_team_players as other_player
    join public.tournament_teams as other_team
      on other_team.id = other_player.team_id
     and other_team.tournament_id = other_player.tournament_id
    join public.tournament_external_player_identities as other_identity
      on other_identity.id = other_player.external_identity_id
    where other_player.tournament_id = target_team.tournament_id
      and other_player.id <> old_player.id
      and other_team.series_id = target_team.series_id
      and other_team.status in ('pending', 'accepted')
      and other_identity.status = 'verified'
      and other_identity.profile_id = replacement_profile_id
  ) then
    raise exception 'Account already represents another player in this tournament series'
      using errcode = '23505';
  end if;

  select identity.*
  into replacement_identity
  from public.tournament_external_player_identities as identity
  where identity.source = 'admin_replacement'
    and identity.first_name_normalized = normalized_first_name
    and identity.last_name_normalized = normalized_last_name
    and identity.phone_normalized = normalized_phone
    and (
      replacement_profile_id is null
      or identity.profile_id is null
      or identity.profile_id = replacement_profile_id
    )
  order by identity.updated_at desc, identity.created_at desc
  limit 1;

  if replacement_identity.id is not null and exists (
    select 1
    from public.tournament_team_players as other_player
    join public.tournament_teams as other_team
      on other_team.id = other_player.team_id
     and other_team.tournament_id = other_player.tournament_id
    where other_player.external_identity_id = replacement_identity.id
      and other_player.id <> old_player.id
      and other_player.tournament_id = target_team.tournament_id
      and other_team.series_id = target_team.series_id
      and other_team.status in ('pending', 'accepted')
  ) then
    raise exception 'Replacement player already participates in this tournament series'
      using errcode = '23505';
  end if;

  if replacement_identity.id is null then
    insert into public.tournament_external_player_identities (
      source,
      first_name,
      last_name,
      phone,
      first_name_normalized,
      last_name_normalized,
      phone_normalized,
      profile_id,
      member_id,
      status,
      verification_method,
      verified_at,
      verified_by
    )
    values (
      'admin_replacement',
      replacement_first_name,
      replacement_last_name,
      replacement_phone,
      normalized_first_name,
      normalized_last_name,
      normalized_phone,
      replacement_profile_id,
      coalesce(replacement_member_id, public.profile_club_member_id(replacement_profile_id, target_tournament.club_id)),
      case
        when replacement_profile_id is not null or replacement_member_id is not null
          then 'verified'
        else 'unmatched'
      end,
      case
        when replacement_profile_id is not null then 'admin_replacement_account'
        when replacement_member_id is not null then 'admin_replacement_member'
        else null
      end,
      case
        when replacement_profile_id is not null or replacement_member_id is not null
          then now()
        else null
      end,
      case
        when replacement_profile_id is not null or replacement_member_id is not null
          then actor_id
        else null
      end
    )
    returning *
    into replacement_identity;
  else
    update public.tournament_external_player_identities as identity
    set
      first_name = replacement_first_name,
      last_name = replacement_last_name,
      phone = replacement_phone,
      first_name_normalized = normalized_first_name,
      last_name_normalized = normalized_last_name,
      phone_normalized = normalized_phone,
      profile_id = coalesce(replacement_profile_id, identity.profile_id),
      member_id = coalesce(replacement_member_id, public.profile_club_member_id(replacement_profile_id, target_tournament.club_id), identity.member_id),
      status = case
        when replacement_profile_id is not null
          or replacement_member_id is not null
          or identity.profile_id is not null
          or identity.member_id is not null
          then 'verified'
        else 'unmatched'
      end,
      verification_method = case
        when replacement_profile_id is not null then 'admin_replacement_account'
        when replacement_member_id is not null then 'admin_replacement_member'
        else identity.verification_method
      end,
      verified_at = case
        when replacement_profile_id is not null
          or replacement_member_id is not null
          or identity.profile_id is not null
          or identity.member_id is not null
          then coalesce(identity.verified_at, now())
        else null
      end,
      verified_by = case
        when replacement_profile_id is not null or replacement_member_id is not null
          then actor_id
        else identity.verified_by
      end,
      updated_at = now()
    where identity.id = replacement_identity.id
    returning *
    into replacement_identity;
  end if;

  if old_player.external_identity_id is not null then
    select identity.*
    into old_identity
    from public.tournament_external_player_identities as identity
    where identity.id = old_player.external_identity_id;
  end if;

  old_profile_id := old_identity.profile_id;

  if old_profile_id is null
    and old_player.member_id is not null
    and target_team.submitted_by is not null
    and exists (
      select 1
      from public.profiles as profile
      where profile.id = target_team.submitted_by
        and public.club_member_profile_id(old_player.member_id) = profile.id
    ) then
    old_profile_id := target_team.submitted_by;
  end if;

  if old_profile_id is null
    and target_team.submitted_by is not null
    and lower(btrim(coalesce(old_player.email, ''))) <> ''
    and exists (
      select 1
      from public.profiles as profile
      where profile.id = target_team.submitted_by
        and lower(btrim(coalesce(profile.email, ''))) =
            lower(btrim(coalesce(old_player.email, '')))
        and public.normalize_member_identity(coalesce(profile.first_name, '')) =
            public.normalize_member_identity(old_player.first_name)
        and public.normalize_member_identity(coalesce(profile.last_name, '')) =
            public.normalize_member_identity(old_player.last_name)
    ) then
    old_profile_id := target_team.submitted_by;
  end if;

  update public.tournament_team_players as player
  set
    member_id = replacement_member_id,
    first_name = replacement_first_name,
    last_name = replacement_last_name,
    club_name = replacement_club_name,
    email = replacement_email,
    phone = replacement_phone,
    external_identity_id = replacement_identity.id
  where player.id = old_player.id;

  update public.tournament_teams as team
  set
    submitted_by = case
      when old_profile_id is not null and team.submitted_by = old_profile_id then null
      else team.submitted_by
    end,
    contact_email = case
      when lower(btrim(coalesce(team.contact_email, ''))) =
           lower(btrim(coalesce(old_player.email, '')))
        then replacement_email
      else team.contact_email
    end,
    contact_phone = case
      when public.normalize_tournament_phone(coalesce(team.contact_phone, '')) =
           public.normalize_tournament_phone(coalesce(old_player.phone, ''))
        then replacement_phone
      else team.contact_phone
    end,
    updated_at = now()
  where team.id = target_team.id;

  perform public.sync_tournament_team_calendar_labels(target_team.id);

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
    'tournament_player_replaced',
    target_tournament.status,
    target_tournament.status,
    jsonb_build_object(
      'team_id', target_team.id,
      'series_id', target_team.series_id,
      'role', target_role,
      'reason', reason_text,
      'before', jsonb_build_object(
        'player_id', old_player.id,
        'first_name', old_player.first_name,
        'last_name', old_player.last_name,
        'club_name', old_player.club_name,
        'email', old_player.email,
        'phone', old_player.phone,
        'member_id', old_player.member_id,
        'external_identity_id', old_player.external_identity_id,
        'profile_id', old_profile_id
      ),
      'after', jsonb_build_object(
        'player_id', old_player.id,
        'first_name', replacement_first_name,
        'last_name', replacement_last_name,
        'club_name', replacement_club_name,
        'email', replacement_email,
        'phone', replacement_phone,
        'member_id', replacement_member_id,
        'external_identity_id', replacement_identity.id,
        'profile_id', replacement_profile_id
      )
    ),
    actor_id
  );

  return jsonb_build_object(
    'team_id', target_team.id,
    'player_id', old_player.id,
    'external_identity_id', replacement_identity.id,
    'profile_id', replacement_profile_id,
    'account_linked', replacement_profile_id is not null
  );
end;
$function$;

CREATE OR REPLACE FUNCTION public.get_tournament_rankings(target_tournament_id uuid)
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

  -- Les poules ne deviennent publiques qu'après leur validation.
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
    'ranking_mode', 'total_points',
    'goal_average_mode', 'point_difference',
    'series', coalesce((
      select jsonb_agg(series_payload order by series_display_order, series_name)
      from (
        select
          series.display_order as series_display_order,
          series.name as series_name,
          jsonb_build_object(
            'id', series.id,
            'name', series.name,
            'pools', coalesce((
              select jsonb_agg(pool_payload order by pool_display_order)
              from (
                select
                  pool.display_order as pool_display_order,
                  jsonb_build_object(
                    'id', pool.id,
                    'number', pool.display_order + 1,
                    'total_matches', (
                      select count(*)::integer
                      from public.tournament_matches as match
                      where match.pool_id = pool.id
                    ),
                    'validated_matches', (
                      select count(*)::integer
                      from public.tournament_matches as match
                      join public.tournament_match_results as result
                        on result.match_id = match.id
                       and result.status = 'validated'
                      where match.pool_id = pool.id
                    ),
                    'teams', (
                      with team_stats as (
                        select
                          assignment.team_id,
                          assignment.display_order,
                          coalesce((
                            select string_agg(
                              btrim(concat_ws(' ', player.first_name, player.last_name)),
                              ' / '
                              order by player.display_order
                            )
                            from public.tournament_team_players as player
                            where player.team_id = assignment.team_id
                          ), 'Équipe') as team_label,
                          count(result.id)::integer as matches_played,
                          count(result.id) filter (
                            where result.winner_team_id = assignment.team_id
                          )::integer as wins,
                          count(result.id) filter (
                            where result.winner_team_id <> assignment.team_id
                          )::integer as losses,
                          coalesce(sum(
                            case
                              when match.team_a_id = assignment.team_id
                                then result.team_a_ranking_points
                              when match.team_b_id = assignment.team_id
                                then result.team_b_ranking_points
                              else 0
                            end
                          ), 0)::integer as ranking_points,
                          coalesce(sum(
                            case
                              when match.team_a_id = assignment.team_id
                                then result.team_a_points
                              when match.team_b_id = assignment.team_id
                                then result.team_b_points
                              else 0
                            end
                          ), 0)::integer as points_for,
                          coalesce(sum(
                            case
                              when match.team_a_id = assignment.team_id
                                then result.team_b_points
                              when match.team_b_id = assignment.team_id
                                then result.team_a_points
                              else 0
                            end
                          ), 0)::integer as points_against
                        from public.tournament_pool_teams as assignment
                        left join public.tournament_matches as match
                          on match.pool_id = assignment.pool_id
                         and assignment.team_id in (match.team_a_id, match.team_b_id)
                        left join public.tournament_match_results as result
                          on result.match_id = match.id
                         and result.status = 'validated'
                        where assignment.pool_id = pool.id
                        group by assignment.team_id, assignment.display_order
                      ), calculated as (
                        select
                          team_stats.*,
                          team_stats.points_for - team_stats.points_against
                            as point_difference,
                          -- Le classement interne à une poule utilise les TOTAUX.
                          -- Les moyennes par partie restent propres au classement général.
                          team_stats.ranking_points::numeric as ranking_value,
                          (team_stats.points_for - team_stats.points_against)::numeric
                            as goal_average_value,
                          case
                            when team_stats.matches_played > 0
                              then team_stats.points_for::numeric
                                / team_stats.matches_played
                            else 0::numeric
                          end as points_for_per_match,
                          case
                            when team_stats.matches_played > 0
                              then team_stats.wins::numeric
                                / team_stats.matches_played
                            else 0::numeric
                          end as win_percentage
                        from team_stats
                      ), tie_breaks as (
                        select
                          calculated.*,
                          coalesce((
                            select count(*)::integer
                            from public.tournament_matches as direct_match
                            join public.tournament_match_results as direct_result
                              on direct_result.match_id = direct_match.id
                             and direct_result.status = 'validated'
                            join calculated as opponent
                              on opponent.team_id = case
                                when direct_match.team_a_id = calculated.team_id
                                  then direct_match.team_b_id
                                else direct_match.team_a_id
                              end
                             and opponent.ranking_value = calculated.ranking_value
                             and opponent.goal_average_value = calculated.goal_average_value
                            where direct_match.pool_id = pool.id
                              and calculated.team_id in (
                                direct_match.team_a_id,
                                direct_match.team_b_id
                              )
                              and direct_result.winner_team_id = calculated.team_id
                          ), 0) as head_to_head_wins
                        from calculated
                      ), ranked as (
                        select
                          tie_breaks.*,
                          dense_rank() over (
                            order by
                              tie_breaks.ranking_value desc,
                              tie_breaks.goal_average_value desc,
                              tie_breaks.head_to_head_wins desc,
                              tie_breaks.points_for_per_match desc,
                              tie_breaks.win_percentage desc
                          )::integer as position,
                          count(*) over (
                            partition by
                              tie_breaks.ranking_value,
                              tie_breaks.goal_average_value,
                              tie_breaks.head_to_head_wins,
                              tie_breaks.points_for_per_match,
                              tie_breaks.win_percentage
                          )::integer as tie_count
                        from tie_breaks
                      )
                      select coalesce(
                        jsonb_agg(
                          jsonb_build_object(
                            'position', ranked.position,
                            'team_id', ranked.team_id,
                            'team_label', ranked.team_label,
                            'matches_played', ranked.matches_played,
                            'wins', ranked.wins,
                            'losses', ranked.losses,
                            'ranking_points', ranked.ranking_points,
                            'ranking_value', round(ranked.ranking_value, 3),
                            'points_for', ranked.points_for,
                            'points_against', ranked.points_against,
                            'point_difference', ranked.point_difference,
                            'goal_average_value', round(ranked.goal_average_value, 3),
                            'head_to_head_wins', ranked.head_to_head_wins,
                            'points_for_per_match', round(ranked.points_for_per_match, 3),
                            'win_percentage', round(ranked.win_percentage * 100, 1),
                            'is_tied', ranked.tie_count > 1
                          )
                          order by
                            ranked.ranking_value desc,
                            ranked.goal_average_value desc,
                            ranked.head_to_head_wins desc,
                            ranked.points_for_per_match desc,
                            ranked.win_percentage desc,
                            ranked.display_order,
                            ranked.team_id
                        ),
                        '[]'::jsonb
                      )
                      from ranked
                    )
                  ) as pool_payload
                from public.tournament_pools as pool
                where pool.series_id = series.id
                  and pool.tournament_id = target_tournament.id
              ) as pool_rows
            ), '[]'::jsonb)
          ) as series_payload
        from public.tournament_series as series
        where series.tournament_id = target_tournament.id
          and series.enabled
      ) as series_rows
    ), '[]'::jsonb)
  );
end;
$function$;

CREATE OR REPLACE FUNCTION public.tournament_general_ranking_rows(target_tournament_id uuid, target_series_id uuid)
 RETURNS TABLE("position" integer, team_id uuid, team_label text, pool_number integer, matches_played integer, total_matches integer, wins integer, losses integer, ranking_points integer, ranking_value numeric, points_for integer, points_against integer, point_difference integer, goal_average_value numeric, points_for_per_match numeric, win_percentage numeric, tie_count integer, tie_first_position integer, tie_last_position integer)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with rules as (
    select sporting_rules.*
    from public.tournament_sporting_rules as sporting_rules
    where sporting_rules.tournament_id = target_tournament_id
  ), team_stats as (
    select
      assignment.team_id,
      min(pool.display_order + 1)::integer as pool_number,
      coalesce((
        select string_agg(
          btrim(concat_ws(' ', player.first_name, player.last_name)),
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
     and pool.series_id = target_series_id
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
    where (series.value->>'id')::uuid = target_series_id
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
    tie_bounds.seed,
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
    tie_bounds.tie_first_position,
    tie_bounds.tie_last_position
  from tie_bounds
  order by tie_bounds.seed;
$function$;

CREATE OR REPLACE FUNCTION public.get_my_tournament_statistics()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  current_profile_id uuid := auth.uid();
  result jsonb;
begin
  if current_profile_id is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;

  with my_teams as (
    select distinct
      team.id,
      team.tournament_id,
      team.series_id
    from public.tournament_teams as team
    where team.status in ('pending', 'accepted')
      and public.tournament_profile_is_linked_to_team(
        team.id,
        current_profile_id
      )
  ),
  statistic_rows as (
    select
      tournament_match.id as match_id,
      tournament.id as tournament_id,
      tournament.name as tournament_name,
      coalesce(nullif(btrim(sporting_rules.specialty), ''), 'Discipline non renseignée') as specialty,
      season.name as season_label,
      series.id as series_id,
      series.name as series_name,
      case
        when tournament_match.phase = 'pools' then 'Poules'
        else coalesce(nullif(tournament_match.final_round, ''), 'Phase finale')
      end as phase_label,
      case when tournament_match.team_a_id = my_team.id then 'a' else 'b' end as team_side,
      coalesce(nullif(opponent_names.label, ''), 'Équipe adverse') as opponent_label,
      planning.play_date,
      case
        when tournament_match.team_a_id = my_team.id then match_result.team_a_points
        else match_result.team_b_points
      end as score_mine,
      case
        when tournament_match.team_a_id = my_team.id then match_result.team_b_points
        else match_result.team_a_points
      end as score_opponent,
      match_result.winner_team_id = my_team.id as won,
      sporting_rules.match_format::text as match_format,
      sporting_rules.single_game_points,
      sporting_rules.main_set_points,
      sporting_rules.deciding_set_points
    from my_teams as my_team
    join public.tournaments as tournament
      on tournament.id = my_team.tournament_id
    join public.club_seasons as season
      on season.id = tournament.season_id
    join public.tournament_series as series
      on series.id = my_team.series_id
    join public.tournament_sporting_rules as sporting_rules
      on sporting_rules.tournament_id = tournament.id
    join public.tournament_matches as tournament_match
      on tournament_match.tournament_id = tournament.id
     and my_team.id in (tournament_match.team_a_id, tournament_match.team_b_id)
    join public.tournament_match_results as match_result
      on match_result.match_id = tournament_match.id
     and match_result.status = 'validated'
     and match_result.winner_team_id is not null
    left join public.tournament_match_planning as planning
      on planning.match_id = tournament_match.id
    join public.tournament_teams as opponent
      on opponent.id = case
        when tournament_match.team_a_id = my_team.id then tournament_match.team_b_id
        else tournament_match.team_a_id
      end
    left join lateral (
      select string_agg(
        btrim(concat_ws(' ', player.first_name, player.last_name)),
        ' / '
        order by player.display_order
      ) as label
      from public.tournament_team_players as player
      where player.team_id = opponent.id
    ) as opponent_names on true
  )
  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'match_id', row.match_id,
        'tournament_id', row.tournament_id,
        'tournament_name', row.tournament_name,
        'specialty', row.specialty,
        'season_label', row.season_label,
        'series_id', row.series_id,
        'series_name', row.series_name,
        'phase', row.phase_label,
        'team_side', row.team_side,
        'opponent_label', row.opponent_label,
        'play_date', row.play_date,
        'score_mine', row.score_mine,
        'score_opponent', row.score_opponent,
        'won', row.won,
        'match_format', row.match_format,
        'single_game_points', row.single_game_points,
        'main_set_points', row.main_set_points,
        'deciding_set_points', row.deciding_set_points
      )
      order by row.play_date desc nulls last, row.tournament_name, row.match_id
    ),
    '[]'::jsonb
  )
  into result
  from statistic_rows as row;

  return result;
end;
$function$;

CREATE OR REPLACE FUNCTION public.get_refereeing_workspace()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
with my_clubs as(
 select distinct cm.club_id from public.club_memberships cm where cm.profile_id=auth.uid()
 union
 select distinct m.club_id
 from public.profiles p
 join public.club_members m on p.sport_player_id is not null and m.sport_player_id=p.sport_player_id
 where p.id=auth.uid() and m.is_active
),ch as(
 select m.id match_id,mc.club_id,'championship'::text source_type,d.name competition_label,
 concat(t1.source_label,coalesce(' — '||(select string_agg(concat_ws(' ',p.first_name,p.last_name),' / ' order by p.last_name,p.first_name) from public.championship_team_players tp join public.championship_players p on p.id=tp.player_id where tp.team_id=t1.id),'')) team1_label,
 concat(t2.source_label,coalesce(' — '||(select string_agg(concat_ws(' ',p.first_name,p.last_name),' / ' order by p.last_name,p.first_name) from public.championship_team_players tp join public.championship_players p on p.id=tp.player_id where tp.team_id=t2.id),'')) team2_label,
 coalesce((r.starts_at at time zone coalesce(rr.timezone,'Europe/Paris'))::date,ms.scheduled_on,m.report_on,m.agreement_on,m.scheduled_on) play_date,
 coalesce((r.starts_at at time zone coalesce(rr.timezone,'Europe/Paris'))::time,ms.scheduled_time,m.report_time,m.agreement_time,m.scheduled_time) play_time,
 coalesce(rr.name,ms.venue,m.agreement_venue,m.venue) venue
 from public.championship_matches m
 join public.championship_teams t1 on t1.id=m.team1_id
 join public.championship_divisions d on d.id=m.division_id
 left join public.championship_teams t2 on t2.id=m.team2_id
 join public.reservations r on r.championship_match_id=m.id and r.status in ('pending','confirmed')
 join public.reservable_resources rr on rr.id=r.resource_id
 join my_clubs mc on mc.club_id=rr.club_id
 join public.championship_club_links cl on cl.championship_id=d.championship_id and cl.club_id=mc.club_id
 left join public.championship_match_manual_schedules ms on ms.match_id=m.id
 where not exists (
   select 1 from public.reservations earlier
   where earlier.championship_match_id=m.id and earlier.status in ('pending','confirmed')
   and (earlier.starts_at,earlier.id)<(r.starts_at,r.id)
 )
),tour as(
 select m.id,t.club_id,'tournament'::text,t.name,
 coalesce((select string_agg(concat_ws(' ',p.first_name,p.last_name),' / ' order by p.display_order) from public.tournament_team_players p where p.team_id=m.team_a_id),'Équipe A'),
 coalesce((select string_agg(concat_ws(' ',p.first_name,p.last_name),' / ' order by p.display_order) from public.tournament_team_players p where p.team_id=m.team_b_id),'Équipe B'),
 pl.play_date,pl.starts_at,r.name
 from public.tournament_matches m
 join public.tournaments t on t.id=m.tournament_id and t.refereeing_enabled
 join lateral (select t.club_id where t.club_id in (select club_id from my_clubs) or public.is_verified_tournament_player(auth.uid(),t.id)) mc on true
 join public.tournament_match_planning pl on pl.match_id=m.id
 left join public.reservable_resources r on r.id=pl.resource_id
),x as(select * from ch union all select * from tour)
select coalesce(jsonb_agg(jsonb_build_object(
 'match_id',x.match_id,'club_id',x.club_id,'source_type',x.source_type,'competition_label',x.competition_label,
 'team1_label',x.team1_label,'team2_label',x.team2_label,'play_date',x.play_date,'play_time',x.play_time,'venue',x.venue,
 'referee_profile_id',ra.referee_profile_id,'referee_name',coalesce(pr.display_name,concat_ws(' ',pr.first_name,pr.last_name)),
 'is_mine',ra.referee_profile_id=auth.uid(),
 'has_result',case when x.source_type='championship' then exists(select 1 from public.championship_matches cm where cm.id=x.match_id and (cm.score_raw is not null or cm.score_team1 is not null or cm.score_team2 is not null or exists(select 1 from public.championship_result_submissions cs where cs.match_id=cm.id and cs.status in ('pending','confirmed_official')))) else exists(select 1 from public.tournament_match_results tr where tr.match_id=x.match_id) end,
 'my_count',(select count(*) from public.referee_slot_assignments z where z.club_id=x.club_id and z.referee_profile_id=auth.uid())
) order by x.play_date nulls last,x.play_time nulls last),'[]'::jsonb)
from x
left join lateral public.refereeing_current_match_slot(x.source_type,x.match_id) slot on true
left join public.referee_slot_assignments ra
  on ra.club_id=slot.club_id and ra.resource_id=slot.resource_id
 and ra.starts_at=slot.starts_at and ra.ends_at=slot.ends_at
left join public.profiles pr on pr.id=ra.referee_profile_id;
$function$;

CREATE OR REPLACE FUNCTION public.list_tournament_refereeing_matches()
 RETURNS TABLE(match_id uuid, club_id uuid, source_type text, competition_label text, team1_label text, team2_label text, play_date date, play_time time without time zone, venue text, referee_profile_id uuid, referee_name text, is_mine boolean, my_count bigint)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
with club as (
 select public.admin_current_club_id() id
), counts as (
 select ra.referee_profile_id,count(*)::bigint n from public.referee_assignments ra join club c on c.id=ra.club_id group by ra.referee_profile_id
)
select m.id,t.club_id,'tournament'::text,t.name||' · '||s.name,
 coalesce((select string_agg(concat_ws(' ',p.first_name,p.last_name),' / ' order by p.display_order) from public.tournament_team_players p where p.team_id=m.team_a_id),'Équipe A'),
 coalesce((select string_agg(concat_ws(' ',p.first_name,p.last_name),' / ' order by p.display_order) from public.tournament_team_players p where p.team_id=m.team_b_id),'Équipe B'),
 mp.play_date,mp.starts_at,r.name,ra.referee_profile_id,
 nullif(trim(concat_ws(' ',pr.first_name,pr.last_name)),''),
 ra.referee_profile_id=auth.uid(),coalesce(cn.n,0)
from public.tournament_match_planning mp
join public.tournament_matches m on m.id=mp.match_id
join public.tournaments t on t.id=m.tournament_id and t.refereeing_enabled=true
join club c on c.id=t.club_id
join public.tournament_series s on s.id=m.series_id
left join public.reservable_resources r on r.id=mp.resource_id
left join public.referee_assignments ra on ra.source_type='tournament' and ra.tournament_match_id=m.id
left join public.profiles pr on pr.id=ra.referee_profile_id
left join counts cn on cn.referee_profile_id=ra.referee_profile_id
where (mp.play_date+mp.starts_at)>=timezone(coalesce(r.timezone,'Europe/Paris'),now())
order by mp.play_date,mp.starts_at;
$function$;

CREATE OR REPLACE FUNCTION public.list_available_slots_v3(target_resource_id uuid, range_start date, range_end date)
 RETURNS TABLE(resource_id uuid, starts_at timestamp with time zone, ends_at timestamp with time zone, status text, booking_opens_at timestamp with time zone, booked_by_name text, occupation_type text, display_color text, reservation_access text, result_display text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select
    slot.resource_id,
    slot.starts_at,
    slot.ends_at,
    case
      when finals.is_reserved and slot.status in ('available', 'locked') then 'locked'
      when slot.occupation_type = 'reservation'
        and slot.booking_opens_at is not null
        and now() < slot.booking_opens_at
      then 'locked'
      else slot.status
    end,
    case when finals.is_reserved then null else slot.booking_opens_at end,
    case
      when slot.occupation_type = 'reservation'
        and slot.booking_opens_at is not null
        and now() < slot.booking_opens_at
      then null
      when finals.is_reserved and slot.status in ('available', 'locked') then 'Réservé – Phases finales du tournoi'
      else coalesce(championship_slot.display_name, slot.booked_by_name)
    end,
    case
      when slot.occupation_type = 'reservation'
        and slot.booking_opens_at is not null
        and now() < slot.booking_opens_at
      then null
      when championship_slot.match_id is not null then 'championship_match'
      when finals.is_reserved and slot.status in ('available', 'locked') then 'tournament_finals_hold'
      else slot.occupation_type
    end,
    case
      when slot.occupation_type = 'reservation'
        and slot.booking_opens_at is not null
        and now() < slot.booking_opens_at
      then null
      else coalesce(championship_slot.display_color, slot.display_color)
    end,
    slot.reservation_access,
    case
      when slot.occupation_type = 'reservation'
        and slot.booking_opens_at is not null
        and now() < slot.booking_opens_at
      then null
      else coalesce(championship_slot.result_display, tournament_slot.result_display)
    end
  from public.list_available_slots_v2(target_resource_id, range_start, range_end) as slot
  cross join lateral (select public.is_tournament_finals_reserved_slot(slot.resource_id,slot.starts_at,slot.ends_at) as is_reserved) as finals
  left join lateral (
    select
      match.id as match_id,
      concat_ws(E'
',
        championship.name,
        division.name,
        coalesce(nullif((
          select string_agg(concat_ws(' ', upper(player.last_name), player.first_name), ' / ' order by player.last_name, player.first_name, player.licence_number)
          from public.championship_team_players as team_player
          join public.championship_players as player on player.id = team_player.player_id
          where team_player.team_id = team1.id
        ), ''), team1.source_label),
        concat('vs ', coalesce(nullif((
          select string_agg(concat_ws(' ', upper(player.last_name), player.first_name), ' / ' order by player.last_name, player.first_name, player.licence_number)
          from public.championship_team_players as team_player
          join public.championship_players as player on player.id = team_player.player_id
          where team_player.team_id = team2.id
        ), ''), team2.source_label))
      ) as display_name,
      coalesce(division.display_color, '#D5B04C') as display_color,
      case
        when match.status = 'played' and match.score_team1 is not null and match.score_team2 is not null then
          concat(
            coalesce(nullif((
              select string_agg(concat_ws(' ', upper(player.last_name), player.first_name), ' / ' order by player.last_name, player.first_name, player.licence_number)
              from public.championship_team_players as team_player
              join public.championship_players as player on player.id = team_player.player_id
              where team_player.team_id = team1.id
            ), ''), team1.source_label),
            '  ', match.score_team1, ' – ', match.score_team2, '  ',
            coalesce(nullif((
              select string_agg(concat_ws(' ', upper(player.last_name), player.first_name), ' / ' order by player.last_name, player.first_name, player.licence_number)
              from public.championship_team_players as team_player
              join public.championship_players as player on player.id = team_player.player_id
              where team_player.team_id = team2.id
            ), ''), team2.source_label)
          )
        else null
      end as result_display
    from public.reservations as reservation
    join public.championship_matches as match on match.id = reservation.championship_match_id
    join public.championship_divisions as division on division.id = match.division_id
    join public.championships as championship on championship.id = division.championship_id
    join public.championship_teams as team1 on team1.id = match.team1_id
    join public.championship_teams as team2 on team2.id = match.team2_id
    where reservation.resource_id = slot.resource_id
      and reservation.status in ('pending', 'confirmed')
      and reservation.starts_at < slot.ends_at and reservation.ends_at > slot.starts_at
    order by reservation.created_at desc limit 1
  ) as championship_slot on true
  left join lateral (
    select
      case when result.status = 'validated' then
        concat(
          coalesce(nullif((
            select string_agg(concat_ws(' ', upper(player.last_name), player.first_name), ' / ' order by player.display_order, player.id)
            from public.tournament_team_players as player where player.team_id = match.team_a_id
          ), ''), 'Équipe 1'),
          '  ',
          coalesce(
            case
              when result.team_a_points is not null and result.team_b_points is not null
                then concat(result.team_a_points, ' – ', result.team_b_points)
              when result.team_a_sets is not null and result.team_b_sets is not null
                then concat(result.team_a_sets, ' – ', result.team_b_sets)
            end,
            ''
          ),
          '  ',
          coalesce(nullif((
            select string_agg(concat_ws(' ', upper(player.last_name), player.first_name), ' / ' order by player.display_order, player.id)
            from public.tournament_team_players as player where player.team_id = match.team_b_id
          ), ''), 'Équipe 2')
        )
      end as result_display
    from public.calendar_occupations as occupation
    join public.event_resources as event_resource on event_resource.calendar_occupation_id = occupation.id
    join public.tournament_match_events as match_event on match_event.event_id = event_resource.event_id
    join public.tournament_matches as match on match.id = match_event.match_id
    left join public.tournament_match_results as result on result.match_id = match.id
    where occupation.resource_id = slot.resource_id
      and occupation.cancelled_at is null
      and occupation.starts_at = slot.starts_at
      and occupation.ends_at = slot.ends_at
    limit 1
  ) as tournament_slot on true
  order by slot.starts_at;
$function$;

CREATE OR REPLACE FUNCTION public.get_my_tournaments()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  current_profile_id uuid := auth.uid();
  result jsonb;
begin
  if current_profile_id is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;

  if not exists (
    select 1
    from public.profiles as profile
    where profile.id = current_profile_id
  ) then
    raise exception 'Profile required' using errcode = '42501';
  end if;

  with my_teams as (
    select
      team.id,
      team.tournament_id,
      team.series_id,
      team.status,
      team.submitted_by,
      team.registered_at
    from public.tournament_teams as team
    where team.status in ('pending', 'accepted')
      and public.tournament_profile_is_linked_to_team(
        team.id,
        current_profile_id
      )
    order by
      team.tournament_id,
      case when team.status = 'accepted' then 0 else 1 end,
      team.registered_at desc
  )
  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'id', tournament.id,
        'name', tournament.name,
        'status', tournament.status,
        'starts_on', tournament.starts_on,
        'ends_on', tournament.ends_on,
        'registration_closes_at', tournament.registration_closes_at,
        'sporting_rules', jsonb_build_object(
          'match_format', sporting_rules.match_format,
          'single_game_points', sporting_rules.single_game_points,
          'main_set_points', sporting_rules.main_set_points,
          'deciding_set_points', sporting_rules.deciding_set_points
        ),
        'team', jsonb_build_object(
          'id', team.id,
          'status', team.status,
          'series_id', series.id,
          'series_name', series.name,
          'series_color', series.color,
          'pool_number', pool_assignment.pool_number,
          'can_manage_registration',
            team.submitted_by = current_profile_id
            and tournament.status = 'registrations_open'
            and tournament.registration_closes_at > now(),
          'players', (
            select coalesce(
              jsonb_agg(
                jsonb_build_object(
                  'first_name', player.first_name,
                  'last_name', player.last_name,
                  'club_name', player.club_name,
                  'role', player.role
                )
                order by player.display_order
              ),
              '[]'::jsonb
            )
            from public.tournament_team_players as player
            where player.team_id = team.id
          )
        ),
        'planning_published', tournament.status in (
          'planning_published',
          'in_progress',
          'completed',
          'archived'
        ),
        'matches', case
          when tournament.status in (
            'planning_published',
            'in_progress',
            'completed',
            'archived'
          ) then (
            select coalesce(
              jsonb_agg(
                jsonb_build_object(
                  'id', tournament_match.id,
                  'phase', tournament_match.phase,
                  'final_round', tournament_match.final_round,
                  'play_date', planning.play_date,
                  'starts_at', planning.starts_at,
                  'ends_at', planning.ends_at,
                  'resource_name', resource.name,
                  'pool_number', case
                    when tournament_match.phase = 'pools'
                      then match_pool.display_order + 1
                    else null
                  end,
                  'team_side', case
                    when tournament_match.team_a_id = team.id then 'a'
                    else 'b'
                  end,
                  'can_submit_result',
                    tournament.status in ('planning_published', 'in_progress')
                    and match_result.id is null
                    and public.tournament_planning_starts_at(
                      planning.play_date,
                      planning.ends_at,
                      resource.timezone
                    ) <= now(),
                  'result', case when match_result.id is null then null else jsonb_build_object(
                    'id', match_result.id,
                    'status', match_result.status,
                    'score', match_result.score,
                    'team_a_sets', match_result.team_a_sets,
                    'team_b_sets', match_result.team_b_sets,
                    'team_a_points', match_result.team_a_points,
                    'team_b_points', match_result.team_b_points,
                    'team_a_ranking_points', match_result.team_a_ranking_points,
                    'team_b_ranking_points', match_result.team_b_ranking_points,
                    'winner_team_id', match_result.winner_team_id
                  ) end,
                  'opponent_team_id', opponent.id,
                  'opponent_players', (
                    select coalesce(
                      jsonb_agg(
                        jsonb_build_object(
                          'first_name', opponent_player.first_name,
                          'last_name', opponent_player.last_name,
                          'club_name', opponent_player.club_name,
                          'role', opponent_player.role
                        )
                        order by opponent_player.display_order
                      ),
                      '[]'::jsonb
                    )
                    from public.tournament_team_players as opponent_player
                    where opponent_player.team_id = opponent.id
                  )
                )
                order by planning.play_date, planning.starts_at, resource.name
              ),
              '[]'::jsonb
            )
            from public.tournament_matches as tournament_match
            join public.tournament_match_planning as planning
              on planning.match_id = tournament_match.id
            join public.reservable_resources as resource
              on resource.id = planning.resource_id
            left join public.tournament_pools as match_pool
              on match_pool.id = tournament_match.pool_id
            join public.tournament_teams as opponent
              on opponent.id = case
                when tournament_match.team_a_id = team.id
                  then tournament_match.team_b_id
                else tournament_match.team_a_id
              end
            left join public.tournament_match_results as match_result
              on match_result.match_id = tournament_match.id
            where tournament_match.tournament_id = tournament.id
              and team.id in (
                tournament_match.team_a_id,
                tournament_match.team_b_id
              )
              and exists (
                select 1
                from public.tournament_match_events as event_link
                join public.events as event on event.id = event_link.event_id
                where event_link.match_id = tournament_match.id
                  and event.publication_status = 'published'
              )
          )
          else '[]'::jsonb
        end
      )
      order by
        case
          when tournament.status in ('completed', 'archived', 'cancelled') then 1
          else 0
        end,
        tournament.starts_on,
        tournament.name
    ),
    '[]'::jsonb
  )
  into result
  from my_teams as team
  join public.tournaments as tournament on tournament.id = team.tournament_id
  join public.tournament_series as series on series.id = team.series_id
  join public.tournament_sporting_rules as sporting_rules
    on sporting_rules.tournament_id = tournament.id
  left join lateral (
    select pool.display_order + 1 as pool_number
    from public.tournament_pool_teams as assignment
    join public.tournament_pools as pool on pool.id = assignment.pool_id
    where assignment.team_id = team.id
    limit 1
  ) as pool_assignment on true;

  return result;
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
      where series.tournament_id = tournament.id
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
                    'first_name', player.first_name,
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
      where series.tournament_id = tournament.id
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
                    'first_name', player.first_name,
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
    ), '[]'::jsonb),
    'teams', coalesce((
      select jsonb_agg(
        jsonb_build_object(
          'id', team.id,
          'players', (
            select coalesce(jsonb_agg(
              jsonb_build_object('first_name', player.first_name, 'last_name', player.last_name, 'role', player.role)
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
      from public.tournament_generated_slots(target_tournament.id) as generated
      cross join public.tournament_resources as selected
      join public.reservable_resources as resource
        on resource.id = selected.resource_id
      where selected.tournament_id = target_tournament.id
        and generated.phase = 'pools'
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
                    'first_name', player.first_name,
                    'last_name', player.last_name,
                    'role', player.role
                  )
                  order by player.display_order
                ),
                '[]'::jsonb
              )
              from public.tournament_team_players as player
              where player.team_id = team.id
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
              join public.tournament_generated_slots(target_tournament.id) as generated
                on generated.play_date = availability.play_date
               and generated.starts_at = availability.starts_at
               and generated.ends_at = availability.ends_at
               and generated.phase = 'pools'
              where availability.tournament_id = target_tournament.id
                and availability.team_id = team.id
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
      where planning.tournament_id = target_tournament.id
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
      from public.tournament_generated_slots(target_tournament.id) as generated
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
                    'first_name', player.first_name,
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
              join public.tournament_generated_slots(target_tournament.id) as generated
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
    )
  );
end;
$function$;

CREATE OR REPLACE FUNCTION public.admin_get_tournament_pool_workspace(target_tournament_id uuid)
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
    'tournament', jsonb_build_object(
      'id', target_tournament.id,
      'name', target_tournament.name,
      'status', target_tournament.status,
      'pending_count', (
        select count(*)
        from public.tournament_teams as team
        where team.tournament_id = target_tournament.id
          and team.status = 'pending'
      )
    ),
    'series', (
      select coalesce(
        jsonb_agg(
          jsonb_build_object(
            'id', series.id,
            'name', series.name,
            'display_order', series.display_order,
            'accepted_count', (
              select count(*)
              from public.tournament_teams as team
              where team.series_id = series.id
                and team.status = 'accepted'
            )
          )
          order by series.display_order, series.name
        ),
        '[]'::jsonb
      )
      from public.tournament_series as series
      where series.tournament_id = target_tournament.id
        and series.enabled
    ),
    'teams', (
      select coalesce(
        jsonb_agg(
          jsonb_build_object(
            'id', team.id,
            'series_id', team.series_id,
            'players', (
              select coalesce(
                jsonb_agg(
                  jsonb_build_object(
                    'first_name', player.first_name,
                    'last_name', player.last_name,
                    'role', player.role
                  )
                  order by player.display_order
                ),
                '[]'::jsonb
              )
              from public.tournament_team_players as player
              where player.team_id = team.id
            ),
            'pool_availability_count', (
              select count(*)
              from public.tournament_team_availability_slots as availability
              join public.tournament_generated_slots(target_tournament.id) as generated
                on generated.play_date = availability.play_date
               and generated.starts_at = availability.starts_at
               and generated.ends_at = availability.ends_at
               and generated.phase = 'pools'
              where availability.team_id = team.id
                and availability.tournament_id = target_tournament.id
            )
          )
          order by team.series_id, team.registered_at, team.id
        ),
        '[]'::jsonb
      )
      from public.tournament_teams as team
      where team.tournament_id = target_tournament.id
        and team.status = 'accepted'
    ),
    'pairings', (
      select coalesce(
        jsonb_agg(
          jsonb_build_object(
            'series_id', team_a.series_id,
            'team_a_id', team_a.id,
            'team_b_id', team_b.id,
            'common_slot_count', coalesce(compatibility.common_slot_count, 0)
          )
          order by team_a.series_id, team_a.id, team_b.id
        ),
        '[]'::jsonb
      )
      from public.tournament_teams as team_a
      join public.tournament_teams as team_b
        on team_b.tournament_id = team_a.tournament_id
       and team_b.series_id = team_a.series_id
       and team_b.status = 'accepted'
       and team_b.id > team_a.id
      left join lateral (
        select count(*)::integer as common_slot_count
        from public.tournament_team_availability_slots as availability_a
        join public.tournament_team_availability_slots as availability_b
          on availability_b.tournament_id = availability_a.tournament_id
         and availability_b.play_date = availability_a.play_date
         and availability_b.starts_at = availability_a.starts_at
         and availability_b.ends_at = availability_a.ends_at
        join public.tournament_generated_slots(target_tournament.id) as generated
          on generated.play_date = availability_a.play_date
         and generated.starts_at = availability_a.starts_at
         and generated.ends_at = availability_a.ends_at
         and generated.phase = 'pools'
        where availability_a.tournament_id = target_tournament.id
          and availability_a.team_id = team_a.id
          and availability_b.team_id = team_b.id
      ) as compatibility on true
      where team_a.tournament_id = target_tournament.id
        and team_a.status = 'accepted'
    ),
    'pools', (
      select coalesce(
        jsonb_agg(
          jsonb_build_object(
            'id', pool.id,
            'series_id', pool.series_id,
            'display_order', pool.display_order,
            'target_size', pool.target_size,
            'is_locked', pool.is_locked,
            'teams', (
              select coalesce(
                jsonb_agg(
                  jsonb_build_object(
                    'team_id', assignment.team_id,
                    'display_order', assignment.display_order,
                    'is_locked', assignment.is_locked
                  )
                  order by assignment.display_order
                ),
                '[]'::jsonb
              )
              from public.tournament_pool_teams as assignment
              where assignment.pool_id = pool.id
            )
          )
          order by pool.series_id, pool.display_order
        ),
        '[]'::jsonb
      )
      from public.tournament_pools as pool
      where pool.tournament_id = target_tournament.id
    )
  );
end;
$function$;

CREATE OR REPLACE FUNCTION public.admin_get_tournament_pool_workspace_v2_for_club(target_club_id uuid, target_tournament_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  target_tournament public.tournaments;
begin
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

  return jsonb_build_object(
    'tournament', jsonb_build_object(
      'id', target_tournament.id,
      'name', target_tournament.name,
      'status', target_tournament.status,
      'pending_count', (
        select count(*)
        from public.tournament_teams as team
        where team.tournament_id = target_tournament.id
          and team.status = 'pending'
      )
    ),
    'series', (
      select coalesce(
        jsonb_agg(
          jsonb_build_object(
            'id', series.id,
            'name', series.name,
            'display_order', series.display_order,
            'accepted_count', (
              select count(*)
              from public.tournament_teams as team
              where team.series_id = series.id
                and team.tournament_id = target_tournament.id
                and team.status = 'accepted'
            )
          )
          order by series.display_order, series.name
        ),
        '[]'::jsonb
      )
      from public.tournament_series as series
      where series.tournament_id = target_tournament.id
        and series.enabled
    ),
    'teams', (
      select coalesce(
        jsonb_agg(
          jsonb_build_object(
            'id', team.id,
            'series_id', team.series_id,
            'players', (
              select coalesce(
                jsonb_agg(
                  jsonb_build_object(
                    'first_name', player.first_name,
                    'last_name', player.last_name,
                    'club_name', player.club_name,
                    'role', player.role
                  )
                  order by player.display_order
                ),
                '[]'::jsonb
              )
              from public.tournament_team_players as player
              where player.team_id = team.id
                and player.tournament_id = target_tournament.id
            ),
            'pool_availability_count', (
              select count(*)
              from public.tournament_team_availability_slots as availability
              join public.tournament_generated_slots(target_tournament.id) as generated
                on generated.play_date = availability.play_date
               and generated.starts_at = availability.starts_at
               and generated.ends_at = availability.ends_at
               and generated.phase = 'pools'
              where availability.team_id = team.id
                and availability.tournament_id = target_tournament.id
            )
          )
          order by team.series_id, team.registered_at, team.id
        ),
        '[]'::jsonb
      )
      from public.tournament_teams as team
      where team.tournament_id = target_tournament.id
        and team.status = 'accepted'
    ),
    'pairings', (
      select coalesce(
        jsonb_agg(
          jsonb_build_object(
            'series_id', team_a.series_id,
            'team_a_id', team_a.id,
            'team_b_id', team_b.id,
            'common_slot_count', coalesce(compatibility.common_slot_count, 0)
          )
          order by team_a.series_id, team_a.id, team_b.id
        ),
        '[]'::jsonb
      )
      from public.tournament_teams as team_a
      join public.tournament_teams as team_b
        on team_b.tournament_id = team_a.tournament_id
       and team_b.series_id = team_a.series_id
       and team_b.status = 'accepted'
       and team_b.id > team_a.id
      left join lateral (
        select count(*)::integer as common_slot_count
        from public.tournament_team_availability_slots as availability_a
        join public.tournament_team_availability_slots as availability_b
          on availability_b.tournament_id = availability_a.tournament_id
         and availability_b.play_date = availability_a.play_date
         and availability_b.starts_at = availability_a.starts_at
         and availability_b.ends_at = availability_a.ends_at
        join public.tournament_generated_slots(target_tournament.id) as generated
          on generated.play_date = availability_a.play_date
         and generated.starts_at = availability_a.starts_at
         and generated.ends_at = availability_a.ends_at
         and generated.phase = 'pools'
        where availability_a.tournament_id = target_tournament.id
          and availability_a.team_id = team_a.id
          and availability_b.team_id = team_b.id
      ) as compatibility on true
      where team_a.tournament_id = target_tournament.id
        and team_a.status = 'accepted'
    ),
    'pools', (
      select coalesce(
        jsonb_agg(
          jsonb_build_object(
            'id', pool.id,
            'series_id', pool.series_id,
            'display_order', pool.display_order,
            'target_size', pool.target_size,
            'teams', (
              select coalesce(
                jsonb_agg(
                  jsonb_build_object(
                    'team_id', assignment.team_id,
                    'display_order', assignment.display_order
                  )
                  order by assignment.display_order
                ),
                '[]'::jsonb
              )
              from public.tournament_pool_teams as assignment
              join public.tournament_teams as assigned_team on assigned_team.id = assignment.team_id
                and assigned_team.tournament_id = target_tournament.id
              where assignment.pool_id = pool.id
            )
          )
          order by pool.series_id, pool.display_order
        ),
        '[]'::jsonb
      )
      from public.tournament_pools as pool
      where pool.tournament_id = target_tournament.id
    )
  );
end;
$function$;

CREATE OR REPLACE FUNCTION public.super_admin_get_planning_lab_workspace(target_club_id uuid, target_tournament_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  target_tournament public.tournaments;
begin
  if auth.uid() is null or target_club_id is null or not coalesce(pilotoki_private.has_active_platform_lease(auth.uid(), target_club_id), false) then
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

  if target_tournament.status not in ('registrations_open', 'registrations_closed', 'pools_generated', 'pools_validated', 'planning_generated') then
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
      from public.tournament_generated_slots(target_tournament.id) as generated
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
                    'first_name', player.first_name,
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
              join public.tournament_generated_slots(target_tournament.id) as generated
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
                      or pilotoki_private.planning_registration_player_key(target_club_id,current_player.first_name,current_player.last_name,current_player.phone)
                        = pilotoki_private.planning_registration_player_key(target_club_id,other_player.first_name,other_player.last_name,other_player.phone)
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
    'matches', '[]'::jsonb,
    'planning', '[]'::jsonb,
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
    ),
    'pool_workspace', public.admin_get_tournament_pool_workspace_v2_for_club(target_club_id, target_tournament_id)
  );
end;
$function$;

CREATE OR REPLACE FUNCTION public.tournament_team_busy_dates_for_team(target_tournament_id uuid, target_team_id uuid)
 RETURNS TABLE(play_date date, source_title text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with linked_team as (
    select t.id, t.tournament_id, tour.starts_on, tour.ends_on
    from public.tournament_teams t
    join public.tournaments tour on tour.id=t.tournament_id
    where t.id=target_team_id and t.tournament_id=target_tournament_id
      and t.status in ('pending','accepted')
      and auth.uid() is not null
      and public.tournament_profile_is_linked_to_team(t.id,auth.uid())
    order by case when t.status='accepted' then 0 else 1 end,
      t.registered_at desc
    limit 1
  ),
  linked_players as (
    select p.member_id,p.external_identity_id
    from public.tournament_team_players p
    join linked_team t on t.id=p.team_id
  ),
  sport_ids as (
    select cm.sport_player_id as id
    from linked_players lp join public.club_members cm on cm.id=lp.member_id
    where cm.sport_player_id is not null
    union
    select prof.sport_player_id
    from linked_players lp
    join public.tournament_external_player_identities ext
      on ext.id=lp.external_identity_id and ext.status='verified'
    join public.profiles prof on prof.id=ext.profile_id
    where prof.sport_player_id is not null
  ),
  eligible_profiles as (
    select prof.id
    from public.profiles prof
    where exists (
      select 1 from linked_players lp where lp.member_id=prof.member_id
      and lp.member_id is not null
    )
    or prof.sport_player_id in (select id from sport_ids)
    or exists (
      select 1 from linked_players lp
      join public.tournament_external_player_identities ext
        on ext.id=lp.external_identity_id and ext.status='verified'
      where ext.profile_id=prof.id
    )
  ),
  native as (
    select n.play_date, 'Autre tournoi Pilotoki'::text as source_title
    from public.tournament_registration_busy_dates(target_tournament_id,null) n
    where exists(select 1 from linked_team)
    union
    select n.play_date, 'Autre tournoi Pilotoki'::text
    from linked_players lp
    join lateral public.tournament_registration_busy_dates(target_tournament_id,lp.member_id) n
      on lp.member_id is not null
  ),
  imported as (
    select distinct
      (f.value->>'date')::date as play_date,
      ext.title as source_title
    from public.external_errebot_tournaments ext
    join public.external_errebot_participants part on part.tournament_id=ext.id
    join eligible_profiles ep on ep.id=part.profile_id
    cross join lateral jsonb_array_elements(ext.content->'fixtures') f(value)
    join linked_team linked on ext.club_id=(
      select tour.club_id from public.tournaments tour where tour.id=linked.tournament_id
    )
    where part.external_team_id in (
      f.value->>'team1ExternalId', f.value->>'team2ExternalId'
    )
      and coalesce(f.value->>'date','') ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
      and (f.value->>'date')::date between linked.starts_on and linked.ends_on
      and f.value->>'score1' is null
      and f.value->>'score2' is null
  )
  select distinct conflicts.play_date,conflicts.source_title
  from (select * from native union all select * from imported) conflicts
  order by play_date,source_title;
$function$;
