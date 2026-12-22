-- Targeted release candidate. Do not apply before reviewing isolated tests.
-- Explicit club scope, never a session-wide impersonation or legacy fallback.
begin;
do $guard$
begin
  if not exists(select 1 from pg_proc where oid='public.admin_import_errebot_tournament(jsonb)'::regprocedure and md5(prosrc)='7bca5324bb49125feba9365d008da110') then raise exception 'Errebot source changed: admin_import_errebot_tournament'; end if;
  if not exists(select 1 from pg_proc where oid='public.admin_import_errebot_tournament_configured_core(jsonb)'::regprocedure and md5(prosrc)='ca215e336cb63bcecb8e8ccc816d0d12') then raise exception 'Errebot source changed: admin_import_errebot_tournament_configured_core'; end if;
  if not exists(select 1 from pg_proc where oid='public.admin_import_errebot_tournament_configured(jsonb)'::regprocedure and md5(prosrc)='315d017215c5834f43f7d638936fcaa2') then raise exception 'Errebot source changed: admin_import_errebot_tournament_configured'; end if;
  if not exists(select 1 from pg_proc where oid='public.admin_preview_errebot_identity_matches(jsonb)'::regprocedure and md5(prosrc)='a9829c01d458f5ff524201af4a41aa3f') then raise exception 'Errebot source changed: admin_preview_errebot_identity_matches'; end if;
  if not exists(select 1 from pg_proc where oid='public.admin_search_errebot_identity_candidates(text)'::regprocedure and md5(prosrc)='6b2f2a407a1aa3350d57d187d8bde447') then raise exception 'Errebot source changed: admin_search_errebot_identity_candidates'; end if;
  if not exists(select 1 from pg_proc where oid='public.admin_confirm_errebot_identity_match(jsonb)'::regprocedure and md5(prosrc)='4036ce7f3618873fb8403649cec97c59') then raise exception 'Errebot source changed: admin_confirm_errebot_identity_match'; end if;
  if not exists(select 1 from pg_proc where oid='public.admin_import_external_errebot(jsonb)'::regprocedure and md5(prosrc)='e00e42ac91123d23ee4dc6eae1b7d02b') then raise exception 'Errebot source changed: admin_import_external_errebot'; end if;
end;
$guard$;
create or replace function pilotoki_private.club_setup_module_enabled(target_club_id uuid, module_key text)
returns boolean language sql stable set search_path=''
as $$
  select pilotoki_private.shared_club_module_enabled(target_club_id,module_key)
    and (not exists(select 1 from pilotoki_private.club_module_profiles where club_id=target_club_id)
      or coalesce((select modules->module_key='true'::jsonb from pilotoki_private.club_module_profiles where club_id=target_club_id),false));
$$;
revoke all on function pilotoki_private.club_setup_module_enabled(uuid,text) from public,anon,authenticated;
create or replace function pilotoki_private.require_platform_errebot_club(target_club_id uuid)
returns void language plpgsql stable security definer set search_path=''
as $$
begin
  if auth.uid() is null or target_club_id is null
    or not pilotoki_private.has_active_platform_lease(auth.uid(),target_club_id)
    or not pilotoki_private.club_setup_module_enabled(target_club_id,'tournaments') then
    raise exception 'Tournament import access denied' using errcode='42501';
  end if;
end;
$$;
revoke all on function pilotoki_private.require_platform_errebot_club(uuid) from public,anon,authenticated;


CREATE OR REPLACE FUNCTION pilotoki_private.platform_admin_import_errebot_tournament(target_club_id uuid, payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  target_profile_id uuid := auth.uid();
  input_file jsonb := coalesce(payload->'file', '{}'::jsonb);
  input_tournament jsonb := coalesce(payload->'tournament', '{}'::jsonb);
  input_series jsonb := coalesce(payload->'series', '[]'::jsonb);
  input_teams jsonb := coalesce(payload->'teams', '[]'::jsonb);
  input_pools jsonb := coalesce(payload->'pools', '[]'::jsonb);
  input_fixtures jsonb := coalesce(payload->'fixtures', '[]'::jsonb);
  input_file_name text := btrim(coalesce(input_file->>'name', ''));
  input_file_hash text := lower(btrim(coalesce(input_file->>'hash', '')));
  input_file_size bigint := coalesce(nullif(input_file->>'size', '')::bigint, 0);
  input_parser_version text := btrim(coalesce(input_file->>'parserVersion', ''));
  input_name text := btrim(coalesce(input_tournament->>'name', ''));
  input_season_id uuid := nullif(input_tournament->>'seasonId', '')::uuid;
  input_resource_id uuid := nullif(input_tournament->>'resourceId', '')::uuid;
  input_slot_duration integer := coalesce(
    nullif(input_tournament->>'slotDurationMinutes', '')::integer,
    60
  );
  target_start_date date;
  target_end_date date;
  target_import_id uuid;
  target_tournament_id uuid;
  target_series_id uuid;
  target_team_id uuid;
  target_pool_id uuid;
  target_match_id uuid;
  target_external_identity public.tournament_external_player_identities;
  target_member_id uuid;
  target_player_club_name text;
  item_series jsonb;
  item_team jsonb;
  item_player jsonb;
  item_pool jsonb;
  item_team_ref jsonb;
  item_fixture jsonb;
  item_external_id text;
  item_series_name text;
  item_pool_name text;
  item_team_a_external_id text;
  item_team_b_external_id text;
  item_play_date date;
  item_start_time time;
  item_end_time time;
  item_score_a integer;
  item_score_b integer;
  item_display_order integer;
  item_player_index integer;
  item_first_name text;
  item_last_name text;
  item_phone text;
  existing_import public.tournament_imports;
  team_count integer;
  pool_count integer;
  fixture_count integer;
  expected_fixture_count integer;
  verified_player_count integer;
  external_player_count integer;
begin
  perform pilotoki_private.require_platform_errebot_club(target_club_id);

  if jsonb_typeof(input_series) <> 'array'
    or jsonb_typeof(input_teams) <> 'array'
    or jsonb_typeof(input_pools) <> 'array'
    or jsonb_typeof(input_fixtures) <> 'array' then
    raise exception 'Errebot import payload is invalid' using errcode = '22023';
  end if;

  team_count := jsonb_array_length(input_teams);
  pool_count := jsonb_array_length(input_pools);
  fixture_count := jsonb_array_length(input_fixtures);

  if input_file_name = ''
    or input_file_size <= 0
    or input_file_hash !~ '^[0-9a-f]{64}$'
    or input_parser_version <> 'errebot-pdf-v1'
    or input_name = ''
    or length(input_name) > 160
    or input_season_id is null
    or input_resource_id is null
    or input_slot_duration < 15
    or input_slot_duration > 240
    or team_count < 2
    or team_count > 500
    or pool_count < 1
    or pool_count > 200
    or fixture_count < 1
    or fixture_count > 2000
    or jsonb_array_length(input_series) < 1
    or jsonb_array_length(input_series) > 20 then
    raise exception 'Errebot import payload is invalid' using errcode = '22023';
  end if;

  select import_row.*
  into existing_import
  from public.tournament_imports as import_row
  where import_row.club_id = target_club_id
    and import_row.source = 'errebot'
    and import_row.source_file_hash = input_file_hash
  for update;

  if existing_import.id is not null then
    if existing_import.status = 'imported'
      and existing_import.tournament_id is not null then
      return jsonb_build_object(
        'importId', existing_import.id,
        'tournamentId', existing_import.tournament_id,
        'alreadyImported', true,
        'summary', existing_import.summary
      );
    end if;

    raise exception 'This Errebot file already has an unfinished import'
      using errcode = 'P0001';
  end if;

  if not exists (
    select 1
    from public.club_seasons as season
    where season.id = input_season_id
      and season.club_id = target_club_id
  ) then
    raise exception 'Errebot import season is invalid' using errcode = '22023';
  end if;

  if not exists (
    select 1
    from public.reservable_resources as resource
    where resource.id = input_resource_id
      and resource.club_id = target_club_id
      and resource.is_active
  ) then
    raise exception 'Errebot import resource is invalid' using errcode = '22023';
  end if;

  -- Séries uniques, nommées et réellement utilisées par les équipes.
  if exists (
    select 1
    from jsonb_array_elements(input_series) as series_item(value)
    where btrim(coalesce(series_item.value->>'name', '')) = ''
  ) or (
    select count(*)
    from (
      select btrim(series_item.value->>'name')
      from jsonb_array_elements(input_series) as series_item(value)
      group by btrim(series_item.value->>'name')
    ) as unique_series
  ) <> jsonb_array_length(input_series) then
    raise exception 'Errebot series are invalid' using errcode = '22023';
  end if;

  -- Équipes uniques, deux joueurs exactement et série connue.
  if exists (
    select 1
    from jsonb_array_elements(input_teams) as team_item(value)
    where btrim(coalesce(team_item.value->>'externalId', '')) = ''
      or btrim(coalesce(team_item.value->>'series', '')) = ''
      or jsonb_typeof(coalesce(team_item.value->'players', '[]'::jsonb)) <> 'array'
      or jsonb_array_length(coalesce(team_item.value->'players', '[]'::jsonb)) <> 2
      or not exists (
        select 1
        from jsonb_array_elements(input_series) as series_item(value)
        where btrim(series_item.value->>'name') = btrim(team_item.value->>'series')
      )
  ) or (
    select count(distinct btrim(team_item.value->>'externalId'))
    from jsonb_array_elements(input_teams) as team_item(value)
  ) <> team_count or exists (
    select 1
    from jsonb_array_elements(input_teams) as team_item(value)
    cross join lateral jsonb_array_elements(team_item.value->'players') as player_item(value)
    where btrim(coalesce(player_item.value->>'firstName', '')) = ''
      or btrim(coalesce(player_item.value->>'lastName', '')) = ''
      or length(btrim(coalesce(player_item.value->>'phone', ''))) < 8
  ) then
    raise exception 'Errebot teams are invalid' using errcode = '22023';
  end if;

  -- Chaque équipe doit apparaître une fois et une seule dans une poule de sa série.
  if exists (
    select 1
    from jsonb_array_elements(input_pools) as pool_item(value)
    where btrim(coalesce(pool_item.value->>'series', '')) = ''
      or btrim(coalesce(pool_item.value->>'name', '')) = ''
      or jsonb_typeof(coalesce(pool_item.value->'teamExternalIds', '[]'::jsonb)) <> 'array'
      or jsonb_array_length(coalesce(pool_item.value->'teamExternalIds', '[]'::jsonb)) not between 3 and 6
  ) or (
    select count(*)
    from jsonb_array_elements(input_pools) as pool_item(value)
    cross join lateral jsonb_array_elements_text(pool_item.value->'teamExternalIds') as team_ref(value)
  ) <> team_count or (
    select count(distinct btrim(team_ref.value))
    from jsonb_array_elements(input_pools) as pool_item(value)
    cross join lateral jsonb_array_elements_text(pool_item.value->'teamExternalIds') as team_ref(value)
  ) <> team_count or exists (
    select 1
    from jsonb_array_elements(input_pools) as pool_item(value)
    cross join lateral jsonb_array_elements_text(pool_item.value->'teamExternalIds') as team_ref(value)
    where not exists (
      select 1
      from jsonb_array_elements(input_teams) as team_item(value)
      where btrim(team_item.value->>'externalId') = btrim(team_ref.value)
        and btrim(team_item.value->>'series') = btrim(pool_item.value->>'series')
    )
  ) then
    raise exception 'Errebot pool assignments are invalid' using errcode = '22023';
  end if;

  select coalesce(sum(
    jsonb_array_length(pool_item.value->'teamExternalIds')
      * (jsonb_array_length(pool_item.value->'teamExternalIds') - 1) / 2
  ), 0)::integer
  into expected_fixture_count
  from jsonb_array_elements(input_pools) as pool_item(value);

  -- Tous les matchs doivent appartenir à la poule annoncée et chaque paire ne
  -- peut apparaître qu'une fois. Avec le nombre attendu, cela garantit le round-robin complet.
  if expected_fixture_count <> fixture_count or exists (
    select 1
    from jsonb_array_elements(input_fixtures) as fixture_item(value)
    where nullif(fixture_item.value->>'date', '')::date is null
      or nullif(fixture_item.value->>'time', '')::time is null
      or btrim(coalesce(fixture_item.value->>'team1ExternalId', '')) = ''
      or btrim(coalesce(fixture_item.value->>'team2ExternalId', '')) = ''
      or fixture_item.value->>'team1ExternalId' = fixture_item.value->>'team2ExternalId'
      or not exists (
        select 1
        from jsonb_array_elements(input_pools) as pool_item(value)
        where btrim(pool_item.value->>'series') = btrim(fixture_item.value->>'series')
          and btrim(pool_item.value->>'name') = btrim(fixture_item.value->>'pool')
          and (pool_item.value->'teamExternalIds') ? btrim(fixture_item.value->>'team1ExternalId')
          and (pool_item.value->'teamExternalIds') ? btrim(fixture_item.value->>'team2ExternalId')
      )
  ) or exists (
    select 1
    from (
      select
        btrim(fixture_item.value->>'series') as series_name,
        btrim(fixture_item.value->>'pool') as pool_name,
        least(
          btrim(fixture_item.value->>'team1ExternalId'),
          btrim(fixture_item.value->>'team2ExternalId')
        ) as left_team,
        greatest(
          btrim(fixture_item.value->>'team1ExternalId'),
          btrim(fixture_item.value->>'team2ExternalId')
        ) as right_team,
        count(*) as occurrence_count
      from jsonb_array_elements(input_fixtures) as fixture_item(value)
      group by 1, 2, 3, 4
    ) as pairings
    where pairings.occurrence_count <> 1
  ) then
    raise exception 'Errebot fixtures are invalid' using errcode = '22023';
  end if;

  select min((fixture_item.value->>'date')::date),
         max((fixture_item.value->>'date')::date)
  into target_start_date, target_end_date
  from jsonb_array_elements(input_fixtures) as fixture_item(value);

  if not exists (
    select 1
    from public.club_seasons as season
    where season.id = input_season_id
      and season.club_id = target_club_id
      and season.starts_on <= target_start_date
      and season.ends_on >= target_end_date
  ) then
    raise exception 'Errebot tournament dates do not fit inside the selected season'
      using errcode = '22023';
  end if;

  if exists (
    select 1
    from public.tournaments as tournament
    where tournament.club_id = target_club_id
      and tournament.season_id = input_season_id
      and lower(btrim(tournament.name)) = lower(input_name)
  ) then
    raise exception 'Tournament name already exists' using errcode = '23505';
  end if;

  -- Aucun horaire ne doit déborder sur le jour suivant avec le modèle natif time/time.
  if exists (
    select 1
    from jsonb_array_elements(input_fixtures) as fixture_item(value)
    where ((fixture_item.value->>'time')::time + make_interval(mins => input_slot_duration))::time
      <= (fixture_item.value->>'time')::time
  ) then
    raise exception 'Errebot fixture duration crosses midnight' using errcode = '22023';
  end if;

  insert into public.tournament_imports (
    club_id,
    source,
    source_file_name,
    source_file_size,
    source_file_hash,
    parser_version,
    status,
    summary,
    created_by,
    validated_at
  )
  values (
    target_club_id,
    'errebot',
    input_file_name,
    input_file_size,
    input_file_hash,
    input_parser_version,
    'validated',
    jsonb_build_object(
      'teamCount', team_count,
      'poolCount', pool_count,
      'matchCount', fixture_count
    ),
    target_profile_id,
    now()
  )
  returning id into target_import_id;

  insert into public.tournaments (
    club_id,
    season_id,
    name,
    description,
    rules,
    starts_on,
    ends_on,
    pool_starts_on,
    pool_ends_on,
    finals_starts_on,
    finals_ends_on,
    registration_opens_at,
    registration_closes_at,
    status,
    timezone,
    slot_duration_minutes,
    created_by,
    updated_by
  )
  values (
    target_club_id,
    input_season_id,
    input_name,
    'Tournoi importé depuis Errebot.',
    'Structure, équipes, poules et planning importés depuis Errebot. Les scores source simples sont conservés comme provenance sans conversion automatique en manches.',
    target_start_date,
    target_end_date,
    target_start_date,
    target_end_date,
    null,
    null,
    (target_start_date::timestamp - interval '2 days') at time zone 'Europe/Paris',
    (target_start_date::timestamp - interval '1 day') at time zone 'Europe/Paris',
    'preparation',
    'Europe/Paris',
    input_slot_duration,
    target_profile_id,
    target_profile_id
  )
  returning id into target_tournament_id;

  update public.tournament_imports
  set tournament_id = target_tournament_id
  where id = target_import_id;

  insert into public.tournament_resources (
    tournament_id,
    resource_id,
    display_order
  )
  values (target_tournament_id, input_resource_id, 0);

  -- Une fenêtre exacte par jour de semaine / heure source. Cela rend le tournoi
  -- cohérent avec les outils natifs sans élargir arbitrairement le planning importé.
  insert into public.tournament_play_windows (
    tournament_id,
    weekday,
    opens_at,
    closes_at,
    display_order
  )
  select
    target_tournament_id,
    source_slot.weekday,
    source_slot.starts_at,
    (source_slot.starts_at + make_interval(mins => input_slot_duration))::time,
    row_number() over (order by source_slot.weekday, source_slot.starts_at)::integer - 1
  from (
    select distinct
      extract(dow from (fixture_item.value->>'date')::date)::smallint as weekday,
      (fixture_item.value->>'time')::time as starts_at
    from jsonb_array_elements(input_fixtures) as fixture_item(value)
  ) as source_slot
  order by source_slot.weekday, source_slot.starts_at;

  item_display_order := 0;
  for item_series in
    select value from jsonb_array_elements(input_series)
  loop
    item_series_name := btrim(item_series->>'name');

    insert into public.tournament_series (
      tournament_id,
      name,
      display_order,
      capacity,
      enabled
    )
    values (
      target_tournament_id,
      item_series_name,
      item_display_order,
      (
        select count(*)::integer
        from jsonb_array_elements(input_teams) as team_item(value)
        where btrim(team_item.value->>'series') = item_series_name
      ),
      true
    );

    item_display_order := item_display_order + 1;
  end loop;

  for item_team in
    select value from jsonb_array_elements(input_teams)
  loop
    item_external_id := btrim(item_team->>'externalId');
    item_series_name := btrim(item_team->>'series');

    select series.id
    into target_series_id
    from public.tournament_series as series
    where series.tournament_id = target_tournament_id
      and series.name = item_series_name;

    insert into public.tournament_teams (
      tournament_id,
      series_id,
      status,
      contact_email,
      contact_phone,
      comments,
      submitted_by,
      created_by,
      validated_by,
      validated_at,
      updated_at
    )
    values (
      target_tournament_id,
      target_series_id,
      'accepted',
      'errebot-' || regexp_replace(lower(item_external_id), '[^a-z0-9]+', '-', 'g') || '@pelote-manager.invalid',
      '',
      'Import Errebot · équipe #' || item_external_id,
      null,
      target_profile_id,
      target_profile_id,
      now(),
      now()
    )
    returning id into target_team_id;

    insert into public.tournament_import_team_refs (
      import_id,
      team_id,
      external_team_id
    )
    values (target_import_id, target_team_id, item_external_id);

    item_player_index := 0;
    for item_player in
      select value from jsonb_array_elements(item_team->'players')
    loop
      item_player_index := item_player_index + 1;
      item_first_name := btrim(item_player->>'firstName');
      item_last_name := btrim(item_player->>'lastName');
      item_phone := btrim(item_player->>'phone');

      target_external_identity.id := null;
      select external_identity.*
      into target_external_identity
      from public.tournament_external_player_identities as external_identity
      where external_identity.source = 'errebot'
        and external_identity.first_name_normalized = public.normalize_member_identity(item_first_name)
        and external_identity.last_name_normalized = public.normalize_member_identity(item_last_name)
        and external_identity.phone_normalized = public.normalize_tournament_phone(item_phone)
      order by
        case when external_identity.status = 'verified' then 0 else 1 end,
        external_identity.updated_at desc,
        external_identity.id
      limit 1
      for update;

      if target_external_identity.id is null then
        insert into public.tournament_external_player_identities (
          source,
          first_name,
          last_name,
          phone,
          status
        )
        values (
          'errebot',
          item_first_name,
          item_last_name,
          item_phone,
          'unmatched'
        )
        returning * into target_external_identity;
      end if;

      target_member_id := null;
      target_player_club_name := 'Externe (Errebot)';

      if target_external_identity.status = 'verified'
        and target_external_identity.member_id is not null then
        select member.id, club.name
        into target_member_id, target_player_club_name
        from public.club_members as member
        join public.clubs as club on club.id = member.club_id
        where member.id = target_external_identity.member_id
          and member.is_active;
      end if;

      insert into public.tournament_team_players (
        team_id,
        tournament_id,
        member_id,
        role,
        first_name,
        last_name,
        email,
        phone,
        display_order,
        club_name,
        external_identity_id
      )
      values (
        target_team_id,
        target_tournament_id,
        target_member_id,
        case
          when item_player_index = 1 then 'front'::public.tournament_player_role
          else 'back'::public.tournament_player_role
        end,
        item_first_name,
        item_last_name,
        '',
        item_phone,
        item_player_index - 1,
        coalesce(nullif(target_player_club_name, ''), 'Externe (Errebot)'),
        target_external_identity.id
      );
    end loop;
  end loop;

  if exists (
    select 1
    from public.tournament_team_players as player
    join public.tournament_teams as team
      on team.id = player.team_id
     and team.tournament_id = player.tournament_id
    where player.tournament_id = target_tournament_id
      and player.member_id is not null
    group by player.member_id, team.series_id
    having count(distinct player.team_id) > 1
  ) then
    raise exception 'A verified member appears in more than one team in the same series'
      using errcode = '23505';
  end if;

  for item_pool in
    select value from jsonb_array_elements(input_pools)
  loop
    item_series_name := btrim(item_pool->>'series');
    item_pool_name := btrim(item_pool->>'name');

    select series.id
    into target_series_id
    from public.tournament_series as series
    where series.tournament_id = target_tournament_id
      and series.name = item_series_name;

    select count(*)::integer
    into item_display_order
    from public.tournament_pools as pool
    where pool.tournament_id = target_tournament_id
      and pool.series_id = target_series_id;

    insert into public.tournament_pools (
      tournament_id,
      series_id,
      display_order,
      target_size,
      updated_at
    )
    values (
      target_tournament_id,
      target_series_id,
      item_display_order,
      jsonb_array_length(item_pool->'teamExternalIds'),
      now()
    )
    returning id into target_pool_id;

    insert into public.tournament_import_pool_refs (
      import_id,
      pool_id,
      series_name,
      external_pool_name
    )
    values (
      target_import_id,
      target_pool_id,
      item_series_name,
      item_pool_name
    );

    item_display_order := 0;
    for item_team_ref in
      select to_jsonb(value) from jsonb_array_elements_text(item_pool->'teamExternalIds')
    loop
      item_external_id := trim(both '"' from item_team_ref::text);

      select team_ref.team_id
      into target_team_id
      from public.tournament_import_team_refs as team_ref
      where team_ref.import_id = target_import_id
        and team_ref.external_team_id = item_external_id;

      insert into public.tournament_pool_teams (
        pool_id,
        team_id,
        display_order
      )
      values (target_pool_id, target_team_id, item_display_order);

      item_display_order := item_display_order + 1;
    end loop;
  end loop;

  if not public.tournament_pools_are_complete(target_tournament_id) then
    raise exception 'Imported tournament pools are incomplete' using errcode = 'P0001';
  end if;

  for item_fixture in
    select value from jsonb_array_elements(input_fixtures)
  loop
    item_series_name := btrim(item_fixture->>'series');
    item_pool_name := btrim(item_fixture->>'pool');
    item_team_a_external_id := btrim(item_fixture->>'team1ExternalId');
    item_team_b_external_id := btrim(item_fixture->>'team2ExternalId');
    item_play_date := (item_fixture->>'date')::date;
    item_start_time := (item_fixture->>'time')::time;
    item_end_time := (item_start_time + make_interval(mins => input_slot_duration))::time;
    item_score_a := nullif(item_fixture->>'score1', '')::integer;
    item_score_b := nullif(item_fixture->>'score2', '')::integer;

    select pool_ref.pool_id, pool.series_id
    into target_pool_id, target_series_id
    from public.tournament_import_pool_refs as pool_ref
    join public.tournament_pools as pool on pool.id = pool_ref.pool_id
    where pool_ref.import_id = target_import_id
      and pool_ref.series_name = item_series_name
      and pool_ref.external_pool_name = item_pool_name;

    select team_ref.team_id
    into target_team_id
    from public.tournament_import_team_refs as team_ref
    where team_ref.import_id = target_import_id
      and team_ref.external_team_id = item_team_a_external_id;

    select count(*)::integer
    into item_display_order
    from public.tournament_matches as match
    where match.pool_id = target_pool_id;

    insert into public.tournament_matches (
      tournament_id,
      pool_id,
      series_id,
      team_a_id,
      team_b_id,
      display_order,
      status,
      updated_at
    )
    values (
      target_tournament_id,
      target_pool_id,
      target_series_id,
      target_team_id,
      (
        select team_ref.team_id
        from public.tournament_import_team_refs as team_ref
        where team_ref.import_id = target_import_id
          and team_ref.external_team_id = item_team_b_external_id
      ),
      item_display_order,
      'scheduled',
      now()
    )
    returning id into target_match_id;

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
      target_tournament_id,
      input_resource_id,
      item_play_date,
      item_start_time,
      item_end_time,
      'manual',
      now()
    );

    insert into public.tournament_import_fixture_refs (
      import_id,
      match_id,
      series_name,
      external_pool_name,
      team_a_external_id,
      team_b_external_id,
      play_date,
      starts_at,
      source_score_a,
      source_score_b
    )
    values (
      target_import_id,
      target_match_id,
      item_series_name,
      item_pool_name,
      item_team_a_external_id,
      item_team_b_external_id,
      item_play_date,
      item_start_time,
      item_score_a,
      item_score_b
    );
  end loop;

  if (
    select count(*)
    from public.tournament_matches as match
    where match.tournament_id = target_tournament_id
  ) <> fixture_count or (
    select count(*)
    from public.tournament_match_planning as planning
    where planning.tournament_id = target_tournament_id
  ) <> fixture_count then
    raise exception 'Imported tournament planning is incomplete' using errcode = 'P0001';
  end if;

  select count(*)::integer
  into verified_player_count
  from public.tournament_team_players as player
  where player.tournament_id = target_tournament_id
    and player.member_id is not null;

  select count(*)::integer
  into external_player_count
  from public.tournament_team_players as player
  where player.tournament_id = target_tournament_id
    and player.member_id is null;

  update public.tournaments
  set
    status = 'planning_generated',
    updated_by = target_profile_id,
    updated_at = now()
  where id = target_tournament_id;

  update public.tournament_imports
  set
    status = 'imported',
    imported_at = now(),
    summary = jsonb_build_object(
      'teamCount', team_count,
      'poolCount', pool_count,
      'matchCount', fixture_count,
      'verifiedPlayerCount', verified_player_count,
      'externalPlayerCount', external_player_count,
      'sourceScoreCount', (
        select count(*)
        from public.tournament_import_fixture_refs as fixture_ref
        where fixture_ref.import_id = target_import_id
          and fixture_ref.source_score_a is not null
          and fixture_ref.source_score_b is not null
      )
    )
  where id = target_import_id;

  insert into public.tournament_audit_log (
    tournament_id,
    action,
    before_status,
    after_status,
    payload,
    created_by
  )
  values (
    target_tournament_id,
    'errebot_imported',
    'preparation',
    'planning_generated',
    jsonb_build_object(
      'import_id', target_import_id,
      'source_file_hash', input_file_hash,
      'team_count', team_count,
      'pool_count', pool_count,
      'match_count', fixture_count,
      'verified_player_count', verified_player_count,
      'external_player_count', external_player_count
    ),
    target_profile_id
  );

  return jsonb_build_object(
    'importId', target_import_id,
    'tournamentId', target_tournament_id,
    'alreadyImported', false,
    'summary', (
      select import_row.summary
      from public.tournament_imports as import_row
      where import_row.id = target_import_id
    )
  );
end;
$function$;
revoke all on function pilotoki_private.platform_admin_import_errebot_tournament(uuid,jsonb) from public,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION pilotoki_private.platform_admin_import_errebot_tournament_configured_core(target_club_id uuid, payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  target_profile_id uuid := auth.uid();
  input_tournament jsonb := coalesce(payload->'tournament', '{}'::jsonb);
  input_rules jsonb := coalesce(payload->'sportingRules', '{}'::jsonb);
  input_resource_ids jsonb := coalesce(input_tournament->'resourceIds', '[]'::jsonb);
  input_primary_resource_id uuid := nullif(input_tournament->>'primaryResourceId', '')::uuid;
  input_slot_duration integer := coalesce(
    nullif(input_tournament->>'slotDurationMinutes', '')::integer,
    0
  );
  input_match_format text := btrim(coalesce(input_rules->>'matchFormat', ''));
  input_single_game_points integer := coalesce(
    nullif(input_rules->>'singleGamePoints', '')::integer,
    0
  );
  input_main_set_points integer := coalesce(
    nullif(input_rules->>'mainSetPoints', '')::integer,
    0
  );
  input_deciding_set_points integer := coalesce(
    nullif(input_rules->>'decidingSetPoints', '')::integer,
    0
  );
  input_base_win_points integer := coalesce(
    nullif(input_rules->>'baseWinPoints', '')::integer,
    -1
  );
  input_base_loss_points integer := coalesce(
    nullif(input_rules->>'baseLossPoints', '')::integer,
    -1
  );
  input_offensive_bonus_points integer := coalesce(
    nullif(input_rules->>'offensiveBonusPoints', '')::integer,
    -1
  );
  input_defensive_bonus_points integer := coalesce(
    nullif(input_rules->>'defensiveBonusPoints', '')::integer,
    -1
  );
  input_offensive_bonus_margin integer := coalesce(
    nullif(input_rules->>'offensiveBonusMargin', '')::integer,
    0
  );
  input_defensive_bonus_margin integer := coalesce(
    nullif(input_rules->>'defensiveBonusMargin', '')::integer,
    0
  );
  input_ranking_mode text := btrim(coalesce(input_rules->>'rankingMode', ''));
  input_goal_average_mode text := btrim(coalesce(input_rules->>'goalAverageMode', ''));
  resource_count integer;
  distinct_resource_count integer;
  import_result jsonb;
  legacy_payload jsonb;
  target_tournament_id uuid;
  target_import_id uuid;
  target_tournament public.tournaments;
begin
  if target_profile_id is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;

  perform pilotoki_private.require_platform_errebot_club(target_club_id);

  if jsonb_typeof(input_resource_ids) <> 'array' then
    raise exception 'Errebot tournament resources are invalid'
      using errcode = '22023';
  end if;

  resource_count := jsonb_array_length(input_resource_ids);

  if resource_count < 1
    or resource_count > 20
    or input_primary_resource_id is null
    or input_slot_duration < 15
    or input_slot_duration > 240 then
    raise exception 'Errebot tournament resources are invalid'
      using errcode = '22023';
  end if;

  select count(distinct resource_id)::integer
  into distinct_resource_count
  from (
    select value::uuid as resource_id
    from jsonb_array_elements_text(input_resource_ids) as resource_item(value)
  ) as selected_resources;

  if distinct_resource_count <> resource_count
    or not exists (
      select 1
      from jsonb_array_elements_text(input_resource_ids) as resource_item(value)
      where resource_item.value::uuid = input_primary_resource_id
    )
    or (
      select count(*)
      from public.reservable_resources as resource
      where resource.club_id = target_club_id
        and resource.is_active
        and resource.id in (
          select value::uuid
          from jsonb_array_elements_text(input_resource_ids) as resource_item(value)
        )
    ) <> resource_count then
    raise exception 'Errebot tournament resources are invalid'
      using errcode = '22023';
  end if;

  if input_match_format not in ('single_game', 'best_of_three_sets')
    or input_single_game_points < 1
    or input_main_set_points < 1
    or input_deciding_set_points < 1
    or input_base_win_points < 0
    or input_base_loss_points < 0
    or input_offensive_bonus_points < 0
    or input_defensive_bonus_points < 0
    or input_offensive_bonus_margin < 1
    or input_defensive_bonus_margin < 1
    or input_ranking_mode not in ('total_points', 'points_per_match')
    or input_goal_average_mode not in (
      'point_difference',
      'point_difference_per_match'
    ) then
    raise exception 'Errebot tournament sporting rules are invalid'
      using errcode = '22023';
  end if;

  -- Le moteur historique attend encore resourceId. Le terrain principal choisi
  -- explicitement devient donc le terrain du planning source Errebot.
  legacy_payload := jsonb_set(
    payload,
    '{tournament,resourceId}',
    to_jsonb(input_primary_resource_id::text),
    true
  );

  import_result := pilotoki_private.platform_admin_import_errebot_tournament(target_club_id,legacy_payload);
  target_tournament_id := nullif(import_result->>'tournamentId', '')::uuid;

  if target_tournament_id is null then
    raise exception 'Errebot import returned no tournament'
      using errcode = 'P0001';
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

  select import_row.id
  into target_import_id
  from public.tournament_imports as import_row
  where import_row.tournament_id = target_tournament.id
    and import_row.club_id = target_club_id
    and import_row.source = 'errebot'
    and import_row.status = 'imported'
  order by import_row.imported_at desc nulls last, import_row.created_at desc
  limit 1
  for update;

  if target_import_id is null then
    raise exception 'Tournament is not an imported Errebot tournament'
      using errcode = 'P0001';
  end if;

  -- Les options restent corrigeables tant que le planning n'a pas été publié.
  -- Les scores source Errebot ne sont pas des résultats natifs et n'empêchent pas
  -- cette correction.
  if target_tournament.status <> 'planning_generated' then
    raise exception 'Imported Errebot tournament options are locked after publication'
      using errcode = 'P0001';
  end if;

  if exists (
    select 1
    from public.tournament_match_planning as planning
    where planning.tournament_id = target_tournament.id
      and ((planning.starts_at + make_interval(mins => input_slot_duration))::time)
        <= planning.starts_at
  ) then
    raise exception 'Errebot fixture duration crosses midnight'
      using errcode = '22023';
  end if;

  update public.tournament_sporting_rules
  set
    match_format = input_match_format::public.tournament_match_format,
    single_game_points = input_single_game_points,
    main_set_points = input_main_set_points,
    deciding_set_points = input_deciding_set_points,
    base_win_points = input_base_win_points,
    base_loss_points = input_base_loss_points,
    offensive_bonus_points = input_offensive_bonus_points,
    defensive_bonus_points = input_defensive_bonus_points,
    offensive_bonus_margin = input_offensive_bonus_margin,
    defensive_bonus_margin = input_defensive_bonus_margin,
    ranking_mode = input_ranking_mode::public.tournament_ranking_mode,
    goal_average_mode = input_goal_average_mode::public.tournament_goal_average_mode,
    updated_at = now()
  where tournament_id = target_tournament.id;

  delete from public.tournament_resources
  where tournament_id = target_tournament.id;

  insert into public.tournament_resources (
    tournament_id,
    resource_id,
    display_order
  )
  select
    target_tournament.id,
    resource_item.value::uuid,
    (resource_item.ordinality - 1)::integer
  from jsonb_array_elements_text(input_resource_ids)
    with ordinality as resource_item(value, ordinality);

  -- L'export Errebot ne porte pas d'identifiant de terrain par rencontre. Tous
  -- les matchs du planning source utilisent donc le terrain principal choisi.
  update public.tournament_match_planning
  set
    resource_id = input_primary_resource_id,
    ends_at = (starts_at + make_interval(mins => input_slot_duration))::time,
    updated_at = now()
  where tournament_id = target_tournament.id;

  update public.tournaments
  set
    slot_duration_minutes = input_slot_duration,
    updated_by = target_profile_id,
    updated_at = now()
  where id = target_tournament.id;

  -- Recalcule les fenêtres natives à partir du planning réellement importé.
  delete from public.tournament_play_windows
  where tournament_id = target_tournament.id;

  insert into public.tournament_play_windows (
    tournament_id,
    weekday,
    opens_at,
    closes_at,
    display_order
  )
  select
    target_tournament.id,
    source_slot.weekday,
    source_slot.starts_at,
    source_slot.ends_at,
    row_number() over (
      order by source_slot.weekday, source_slot.starts_at, source_slot.ends_at
    )::integer - 1
  from (
    select distinct
      extract(dow from planning.play_date)::smallint as weekday,
      planning.starts_at,
      planning.ends_at
    from public.tournament_match_planning as planning
    where planning.tournament_id = target_tournament.id
  ) as source_slot
  order by source_slot.weekday, source_slot.starts_at, source_slot.ends_at;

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
    'errebot_options_configured',
    target_tournament.status,
    target_tournament.status,
    jsonb_build_object(
      'import_id', target_import_id,
      'primary_resource_id', input_primary_resource_id,
      'resource_ids', input_resource_ids,
      'slot_duration_minutes', input_slot_duration,
      'sporting_rules', input_rules
    ),
    target_profile_id
  );

  return import_result || jsonb_build_object(
    'optionsApplied', true,
    'primaryResourceId', input_primary_resource_id,
    'resourceCount', resource_count,
    'matchFormat', input_match_format,
    'slotDurationMinutes', input_slot_duration
  );
end;
$function$;
revoke all on function pilotoki_private.platform_admin_import_errebot_tournament_configured_core(uuid,jsonb) from public,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.platform_admin_import_errebot_tournament_configured(target_club_id uuid, payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  input_file_hash text := lower(btrim(coalesce(payload->'file'->>'hash', '')));
  input_series jsonb := coalesce(payload->'series', '[]'::jsonb);
  existing_tournament_id uuid;
  existing_tournament_status public.tournament_status;
  target_tournament_id uuid;
  planning_was_unpublished boolean := false;
  import_result jsonb;
  item jsonb;
  item_name text;
  item_color text;
begin
  if auth.uid() is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;

  perform pilotoki_private.require_platform_errebot_club(target_club_id);

  if jsonb_typeof(input_series) <> 'array'
    or exists (
      select 1
      from jsonb_array_elements(input_series) as series_item(value)
      where series_item.value ? 'color'
        and upper(btrim(coalesce(series_item.value->>'color', '')))
          !~ '^#[0-9A-F]{6}$'
    ) then
    raise exception 'Tournament series colors are invalid' using errcode = '22023';
  end if;

  if input_file_hash ~ '^[0-9a-f]{64}$' then
    select
      import_row.tournament_id,
      tournament.status
    into
      existing_tournament_id,
      existing_tournament_status
    from public.tournament_imports as import_row
    join public.tournaments as tournament
      on tournament.id = import_row.tournament_id
     and tournament.club_id = target_club_id
    where import_row.club_id = target_club_id
      and import_row.source = 'errebot'
      and import_row.source_file_hash = input_file_hash
      and import_row.status = 'imported'
      and import_row.tournament_id is not null
    order by import_row.imported_at desc nulls last, import_row.created_at desc
    limit 1
    for update of import_row, tournament;
  end if;

  if existing_tournament_id is not null then
    if existing_tournament_status = 'planning_published' then
      raise exception 'Published Errebot planning must be unpublished by the local administrator before reimport' using errcode='P0001';
    elsif existing_tournament_status <> 'planning_generated' then
      raise exception 'Imported Errebot tournament options are locked after publication'
        using errcode = 'P0001';
    end if;
  end if;

  import_result := pilotoki_private.platform_admin_import_errebot_tournament_configured_core(target_club_id,payload);
  target_tournament_id := nullif(import_result->>'tournamentId', '')::uuid;

  if target_tournament_id is null then
    raise exception 'Imported tournament id is missing' using errcode = 'P0001';
  end if;

  for item in
    select value from jsonb_array_elements(input_series)
  loop
    item_name := btrim(coalesce(item->>'name', ''));
    item_color := upper(btrim(coalesce(item->>'color', '')));

    if item_color <> '' then
      update public.tournament_series as series
      set color = item_color
      where series.tournament_id = target_tournament_id
        and series.name = item_name;

      if not found then
        raise exception 'Tournament series color target not found'
          using errcode = 'P0002';
      end if;
    end if;
  end loop;

  return import_result || jsonb_build_object(
    'planningWasUnpublished', planning_was_unpublished
  );
end;
$function$;
revoke all on function public.platform_admin_import_errebot_tournament_configured(uuid,jsonb) from public,anon,authenticated,service_role;
grant execute on function public.platform_admin_import_errebot_tournament_configured(uuid,jsonb) to authenticated;

CREATE OR REPLACE FUNCTION public.platform_admin_preview_errebot_identity_matches(target_club_id uuid, payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  item jsonb;
  result jsonb := '[]'::jsonb;
  external_key text;
  team_external_id text;
  player_index integer;
  first_name text;
  last_name text;
  phone text;
  input_first_name_normalized text;
  input_last_name_normalized text;
  input_phone_normalized text;
  existing_identity public.tournament_external_player_identities%rowtype;
  candidate public.club_members%rowtype;
  candidate_profile_id uuid;
  candidate_club_name text;
  exact_count integer;
  name_count integer;
  phone_conflict_count integer;
  match_status text;
  match_reason text;
  matched_member_id uuid;
  matched_profile_id uuid;
  matched_member_name text;
  matched_licence_number text;
  matched_club_id uuid;
  matched_club_name text;
  matched_linked_account boolean;
  matched_member_active boolean;
begin
  perform pilotoki_private.require_platform_errebot_club(target_club_id);

  if jsonb_typeof(coalesce(payload, 'null'::jsonb)) <> 'array'
    or jsonb_array_length(payload) > 1000 then
    raise exception 'Errebot identity matching payload is invalid'
      using errcode = '22023';
  end if;

  for item in select value from jsonb_array_elements(payload)
  loop
    external_key := btrim(coalesce(item->>'externalKey', ''));
    team_external_id := btrim(coalesce(item->>'teamExternalId', ''));
    player_index := nullif(item->>'playerIndex', '')::integer;
    first_name := btrim(coalesce(item->>'firstName', ''));
    last_name := btrim(coalesce(item->>'lastName', ''));
    phone := btrim(coalesce(item->>'phone', ''));

    if external_key = ''
      or team_external_id = ''
      or player_index is null
      or player_index not in (1, 2)
      or first_name = ''
      or last_name = '' then
      raise exception 'Errebot identity matching payload is invalid'
        using errcode = '22023';
    end if;

    input_first_name_normalized := public.normalize_member_identity(first_name);
    input_last_name_normalized := public.normalize_member_identity(last_name);
    input_phone_normalized := public.normalize_tournament_phone(phone);

    existing_identity := null;
    candidate := null;
    candidate_profile_id := null;
    candidate_club_name := null;
    exact_count := 0;
    name_count := 0;
    phone_conflict_count := 0;
    match_status := 'unmatched';
    match_reason := 'no_match';
    matched_member_id := null;
    matched_profile_id := null;
    matched_member_name := null;
    matched_licence_number := null;
    matched_club_id := null;
    matched_club_name := null;
    matched_linked_account := false;
    matched_member_active := false;

    if input_phone_normalized <> '' then
      select identity.*
      into existing_identity
      from public.tournament_external_player_identities as identity
      where identity.source = 'errebot'
        and identity.first_name_normalized = input_first_name_normalized
        and identity.last_name_normalized = input_last_name_normalized
        and identity.phone_normalized = input_phone_normalized
        and identity.status = 'verified'
        and (identity.member_id is not null or identity.profile_id is not null)
      limit 1;
    end if;

    if existing_identity.id is not null then
      match_status := 'verified';
      match_reason := 'reused_verified_identity';
      matched_member_id := existing_identity.member_id;
      matched_profile_id := existing_identity.profile_id;
      matched_linked_account := existing_identity.profile_id is not null;

      if matched_member_id is not null then
        select
          member.first_name || ' ' || member.last_name,
          member.licence_number,
          member.club_id,
          club.name,
          member.is_active
        into
          matched_member_name,
          matched_licence_number,
          matched_club_id,
          matched_club_name,
          matched_member_active
        from public.club_members as member
        join public.clubs as club on club.id = member.club_id
        where member.id = matched_member_id;
      end if;
    else
      if input_phone_normalized <> '' then
        select count(*)::integer
        into exact_count
        from public.club_members as member
        where member.first_name_normalized = input_first_name_normalized
          and member.last_name_normalized = input_last_name_normalized
          and public.normalize_tournament_phone(coalesce(member.phone, '')) = input_phone_normalized;
      end if;

      select count(*)::integer
      into name_count
      from public.club_members as member
      where member.first_name_normalized = input_first_name_normalized
        and member.last_name_normalized = input_last_name_normalized;

      if input_phone_normalized <> '' then
        select count(*)::integer
        into phone_conflict_count
        from public.club_members as member
        where public.normalize_tournament_phone(coalesce(member.phone, '')) = input_phone_normalized
          and (
            member.first_name_normalized <> input_first_name_normalized
            or member.last_name_normalized <> input_last_name_normalized
          );
      end if;

      if exact_count = 1 then
        select member.*
        into candidate
        from public.club_members as member
        where member.first_name_normalized = input_first_name_normalized
          and member.last_name_normalized = input_last_name_normalized
          and public.normalize_tournament_phone(coalesce(member.phone, '')) = input_phone_normalized
        limit 1;

        match_status := case when candidate.is_active then 'suggested' else 'conflict' end;
        match_reason := case when candidate.is_active then 'exact_name_phone' else 'inactive_member' end;
      elsif exact_count > 1 then
        match_status := 'conflict';
        match_reason := 'ambiguous_exact';
      elsif phone_conflict_count > 0 then
        match_status := 'conflict';
        match_reason := 'phone_name_conflict';
      elsif name_count = 1 then
        select member.*
        into candidate
        from public.club_members as member
        where member.first_name_normalized = input_first_name_normalized
          and member.last_name_normalized = input_last_name_normalized
        limit 1;

        if not candidate.is_active then
          match_status := 'conflict';
          match_reason := 'inactive_member';
        elsif input_phone_normalized <> ''
          and public.normalize_tournament_phone(coalesce(candidate.phone, '')) <> ''
          and public.normalize_tournament_phone(coalesce(candidate.phone, '')) <> input_phone_normalized then
          match_status := 'conflict';
          match_reason := 'name_phone_mismatch';
        else
          match_status := 'suggested';
          match_reason := 'unique_name';
        end if;
      elsif name_count > 1 then
        match_status := 'conflict';
        match_reason := 'ambiguous_name';
      end if;

      if candidate.id is not null then
        candidate_profile_id := public.club_member_profile_id(candidate.id);

        select club.name
        into candidate_club_name
        from public.clubs as club
        where club.id = candidate.club_id;

        matched_member_id := candidate.id;
        matched_profile_id := candidate_profile_id;
        matched_member_name := candidate.first_name || ' ' || candidate.last_name;
        matched_licence_number := candidate.licence_number;
        matched_club_id := candidate.club_id;
        matched_club_name := candidate_club_name;
        matched_linked_account := candidate_profile_id is not null;
        matched_member_active := candidate.is_active;
      end if;
    end if;

    result := result || jsonb_build_array(jsonb_build_object(
      'externalKey', external_key,
      'teamExternalId', team_external_id,
      'playerIndex', player_index,
      'firstName', first_name,
      'lastName', last_name,
      'status', match_status,
      'reason', match_reason,
      'externalIdentityId', existing_identity.id,
      'memberId', matched_member_id,
      'profileId', matched_profile_id,
      'memberDisplayName', matched_member_name,
      'licenceNumber', matched_licence_number,
      'clubId', matched_club_id,
      'clubName', matched_club_name,
      'linkedAccount', matched_linked_account,
      'memberActive', matched_member_active
    ));
  end loop;

  return result;
end;
$function$;
revoke all on function public.platform_admin_preview_errebot_identity_matches(uuid,jsonb) from public,anon,authenticated,service_role;
grant execute on function public.platform_admin_preview_errebot_identity_matches(uuid,jsonb) to authenticated;

CREATE OR REPLACE FUNCTION public.platform_admin_search_errebot_identity_candidates(target_club_id uuid, search_text text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  raw_search text := btrim(coalesce(search_text, ''));
  normalized_search text := public.normalize_member_identity(
    btrim(coalesce(search_text, ''))
  );
  normalized_licence text := public.normalize_member_licence(
    btrim(coalesce(search_text, ''))
  );
begin
  perform pilotoki_private.require_platform_errebot_club(target_club_id);

  if length(raw_search) < 2 then
    return '[]'::jsonb;
  end if;

  return (
    select coalesce(
      jsonb_agg(
        jsonb_build_object(
          'id', candidate.id,
          'displayName', candidate.first_name || ' ' || candidate.last_name,
          'licenceNumber', candidate.licence_number,
          'clubName', candidate.club_name,
          'linkedAccount', candidate.linked_account,
          'memberActive', candidate.is_active
        )
        order by candidate.relevance, candidate.last_name, candidate.first_name, candidate.club_name
      ),
      '[]'::jsonb
    )
    from (
      select
        member.id,
        member.first_name,
        member.last_name,
        member.licence_number,
        member.is_active,
        club.name as club_name,
        public.club_member_profile_id(member.id) is not null as linked_account,
        case
          when member.licence_number_normalized = normalized_licence then 0
          when member.first_name_normalized || member.last_name_normalized = normalized_search then 1
          when member.last_name_normalized || member.first_name_normalized = normalized_search then 1
          else 2
        end as relevance
      from public.club_members as member
      join public.clubs as club on club.id = member.club_id
      where member.is_active
        and (
          member.licence_number_normalized like '%' || normalized_licence || '%'
          or member.first_name_normalized || member.last_name_normalized
            like '%' || normalized_search || '%'
          or member.last_name_normalized || member.first_name_normalized
            like '%' || normalized_search || '%'
          or not exists (
            select 1
            from unnest(regexp_split_to_array(raw_search, '[[:space:]]+')) as part(value)
            where public.normalize_member_identity(part.value) <> ''
              and member.first_name_normalized not like
                '%' || public.normalize_member_identity(part.value) || '%'
              and member.last_name_normalized not like
                '%' || public.normalize_member_identity(part.value) || '%'
          )
        )
      order by relevance, member.last_name_normalized, member.first_name_normalized, club.name
      limit 12
    ) as candidate
  );
end;
$function$;
revoke all on function public.platform_admin_search_errebot_identity_candidates(uuid,text) from public,anon,authenticated,service_role;
grant execute on function public.platform_admin_search_errebot_identity_candidates(uuid,text) to authenticated;

CREATE OR REPLACE FUNCTION public.platform_admin_confirm_errebot_identity_match(target_club_id uuid, payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  target_member_id uuid := nullif(payload->>'memberId', '')::uuid;
  external_key text := btrim(coalesce(payload->>'externalKey', ''));
  team_external_id text := btrim(coalesce(payload->>'teamExternalId', ''));
  player_index integer := nullif(payload->>'playerIndex', '')::integer;
  input_first_name text := btrim(coalesce(payload->>'firstName', ''));
  input_last_name text := btrim(coalesce(payload->>'lastName', ''));
  input_phone text := btrim(coalesce(payload->>'phone', ''));
  input_first_name_normalized text;
  input_last_name_normalized text;
  input_phone_normalized text;
  existing_identity public.tournament_external_player_identities%rowtype;
  target_member public.club_members%rowtype;
  target_profile_id uuid;
  target_club_name text;
  identity_id uuid;
begin
  perform pilotoki_private.require_platform_errebot_club(target_club_id);

  if target_member_id is null
    or external_key = ''
    or team_external_id = ''
    or player_index is null
    or player_index not in (1, 2)
    or input_first_name = ''
    or input_last_name = '' then
    raise exception 'Errebot identity confirmation payload is invalid'
      using errcode = '22023';
  end if;

  select member.*
  into target_member
  from public.club_members as member
  where member.id = target_member_id
    and member.is_active
  for share;

  if target_member.id is null then
    raise exception 'Tournament member is invalid' using errcode = '22023';
  end if;

  target_profile_id := public.club_member_profile_id(target_member.id);

  select club.name
  into target_club_name
  from public.clubs as club
  where club.id = target_member.club_id;

  input_first_name_normalized := public.normalize_member_identity(input_first_name);
  input_last_name_normalized := public.normalize_member_identity(input_last_name);
  input_phone_normalized := public.normalize_tournament_phone(input_phone);

  select identity.*
  into existing_identity
  from public.tournament_external_player_identities as identity
  where identity.source = 'errebot'
    and identity.first_name_normalized = input_first_name_normalized
    and identity.last_name_normalized = input_last_name_normalized
    and identity.phone_normalized = input_phone_normalized
  order by (identity.status = 'verified') desc, identity.updated_at desc
  limit 1
  for update;

  if existing_identity.id is not null
    and existing_identity.status = 'verified'
    and existing_identity.member_id is not null
    and existing_identity.member_id <> target_member.id then
    raise exception 'Errebot identity is already verified to another member'
      using errcode = 'P0001';
  end if;

  -- Verified network identities may be reused, but the lease must not
  -- propagate an identity change into another organizer's existing players.
  if existing_identity.id is not null and exists(
    select 1 from public.tournament_team_players player
    join public.tournaments t on t.id=player.tournament_id
    where player.external_identity_id=existing_identity.id and t.club_id<>target_club_id
  ) then
    if existing_identity.status<>'verified'
      or existing_identity.member_id is distinct from target_member.id
      or existing_identity.profile_id is distinct from target_profile_id then
      raise exception 'External identity already used by another club; leave it unmatched or request a network review' using errcode='42501';
    end if;
    identity_id:=existing_identity.id;
  elsif existing_identity.id is null then
    insert into public.tournament_external_player_identities (
      source,
      first_name,
      last_name,
      phone,
      profile_id,
      member_id,
      status,
      verification_method,
      verified_at,
      verified_by
    )
    values (
      'errebot',
      input_first_name,
      input_last_name,
      input_phone,
      target_profile_id,
      target_member.id,
      'verified',
      'admin_confirmation',
      now(),
      auth.uid()
    )
    returning id into identity_id;
  else
    update public.tournament_external_player_identities as identity
    set
      first_name = input_first_name,
      last_name = input_last_name,
      phone = input_phone,
      profile_id = target_profile_id,
      member_id = target_member.id,
      status = 'verified',
      verification_method = 'admin_confirmation',
      verified_at = now(),
      verified_by = auth.uid(),
      updated_at = now()
    where identity.id = existing_identity.id
    returning identity.id into identity_id;
  end if;

  return jsonb_build_object(
    'externalKey', external_key,
    'teamExternalId', team_external_id,
    'playerIndex', player_index,
    'firstName', input_first_name,
    'lastName', input_last_name,
    'status', 'verified',
    'reason', 'admin_confirmed',
    'externalIdentityId', identity_id,
    'memberId', target_member.id,
    'profileId', target_profile_id,
    'memberDisplayName', target_member.first_name || ' ' || target_member.last_name,
    'licenceNumber', target_member.licence_number,
    'clubId', target_member.club_id,
    'clubName', target_club_name,
    'linkedAccount', target_profile_id is not null,
    'memberActive', target_member.is_active
  );
end;
$function$;
revoke all on function public.platform_admin_confirm_errebot_identity_match(uuid,jsonb) from public,anon,authenticated,service_role;
grant execute on function public.platform_admin_confirm_errebot_identity_match(uuid,jsonb) to authenticated;

CREATE OR REPLACE FUNCTION public.platform_admin_import_external_errebot(target_club_id uuid, payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  actor uuid := auth.uid();
  owner_club uuid;
  new_id uuid;
  fixtures jsonb := payload->'fixtures';
  teams jsonb := payload->'teams';
  import_hash text := nullif(trim(payload->'file'->>'hash'),'');
  import_title text := nullif(trim(payload->>'name'),'');
  venue text := nullif(trim(payload->>'venueName'),'');
begin
  perform pilotoki_private.require_platform_errebot_club(target_club_id);
  owner_club := target_club_id;
  if actor is null or owner_club is null then
    raise exception 'Club administrator required' using errcode='42501';
  end if;
  if import_hash is null or import_title is null or venue is null or
     jsonb_typeof(fixtures) <> 'array' or jsonb_typeof(teams) <> 'array' or
     jsonb_array_length(fixtures)=0 or jsonb_array_length(teams)=0 then
    raise exception 'Invalid external tournament payload' using errcode='22023';
  end if;
  insert into public.external_errebot_tournaments(club_id,source_hash,title,venue_name,content)
  values(owner_club,import_hash,import_title,venue,payload)
  on conflict (club_id,source_hash) do update
    set content=excluded.content,title=excluded.title,venue_name=excluded.venue_name,updated_at=now()
  returning id into new_id;

  delete from public.external_errebot_participants where tournament_id=new_id;
  insert into public.external_errebot_participants(tournament_id,profile_id,external_team_id)
  select distinct new_id, coalesce(ident.profile_id, member_profile.id), team_data.team->>'externalId'
  from jsonb_array_elements(teams) as team_data(team)
  cross join lateral jsonb_array_elements(team_data.team->'players') as player_data(player)
  join public.tournament_external_player_identities ident
    on public.normalize_member_identity(ident.first_name)=public.normalize_member_identity(player_data.player->>'firstName')
   and public.normalize_member_identity(ident.last_name)=public.normalize_member_identity(player_data.player->>'lastName')
   and regexp_replace(coalesce(ident.phone,''),'[^0-9]','','g')=regexp_replace(coalesce(player_data.player->>'phone',''),'[^0-9]','','g')
  left join lateral (
    select profile.id from public.profiles profile
    where profile.member_id=ident.member_id and ident.profile_id is null
    order by profile.id limit 1
  ) member_profile on true
  where (ident.profile_id is not null or member_profile.id is not null) and ident.status='verified'
    and length(regexp_replace(coalesce(player_data.player->>'phone',''),'[^0-9]','','g'))>=8
  on conflict do nothing;

  return jsonb_build_object('id',new_id,'imported',true,
      'matchCount',jsonb_array_length(fixtures),
      'participantCount',(select count(*) from public.external_errebot_participants where tournament_id=new_id));
end $function$;
revoke all on function public.platform_admin_import_external_errebot(uuid,jsonb) from public,anon,authenticated,service_role;
grant execute on function public.platform_admin_import_external_errebot(uuid,jsonb) to authenticated;

CREATE OR REPLACE FUNCTION public.admin_import_external_errebot(payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  actor uuid := auth.uid();
  owner_club uuid;
  new_id uuid;
  fixtures jsonb := payload->'fixtures';
  teams jsonb := payload->'teams';
  import_hash text := nullif(trim(payload->'file'->>'hash'),'');
  import_title text := nullif(trim(payload->>'name'),'');
  venue text := nullif(trim(payload->>'venueName'),'');
begin
  owner_club := public.admin_current_club_id();
  if not public.has_club_permission(owner_club,'tournaments.manage')
     or not pilotoki_private.club_setup_module_enabled(owner_club,'tournaments') then
    raise exception 'Tournament import access denied' using errcode='42501';
  end if;
  if actor is null or owner_club is null then
    raise exception 'Club administrator required' using errcode='42501';
  end if;
  if import_hash is null or import_title is null or venue is null or
     jsonb_typeof(fixtures) <> 'array' or jsonb_typeof(teams) <> 'array' or
     jsonb_array_length(fixtures)=0 or jsonb_array_length(teams)=0 then
    raise exception 'Invalid external tournament payload' using errcode='22023';
  end if;
  insert into public.external_errebot_tournaments(club_id,source_hash,title,venue_name,content)
  values(owner_club,import_hash,import_title,venue,payload)
  on conflict (club_id,source_hash) do update
    set content=excluded.content,title=excluded.title,venue_name=excluded.venue_name,updated_at=now()
  returning id into new_id;

  delete from public.external_errebot_participants where tournament_id=new_id;
  insert into public.external_errebot_participants(tournament_id,profile_id,external_team_id)
  select distinct new_id, coalesce(ident.profile_id, member_profile.id), team_data.team->>'externalId'
  from jsonb_array_elements(teams) as team_data(team)
  cross join lateral jsonb_array_elements(team_data.team->'players') as player_data(player)
  join public.tournament_external_player_identities ident
    on public.normalize_member_identity(ident.first_name)=public.normalize_member_identity(player_data.player->>'firstName')
   and public.normalize_member_identity(ident.last_name)=public.normalize_member_identity(player_data.player->>'lastName')
   and regexp_replace(coalesce(ident.phone,''),'[^0-9]','','g')=regexp_replace(coalesce(player_data.player->>'phone',''),'[^0-9]','','g')
  left join lateral (
    select profile.id from public.profiles profile
    where profile.member_id=ident.member_id and ident.profile_id is null
    order by profile.id limit 1
  ) member_profile on true
  where (ident.profile_id is not null or member_profile.id is not null) and ident.status='verified'
    and length(regexp_replace(coalesce(player_data.player->>'phone',''),'[^0-9]','','g'))>=8
  on conflict do nothing;

  return jsonb_build_object('id',new_id,'imported',true,
      'matchCount',jsonb_array_length(fixtures),
      'participantCount',(select count(*) from public.external_errebot_participants where tournament_id=new_id));
end $function$;

-- A single scoped setup API. Serialize active-season changes per club.
create or replace function public.admin_club_sport_setup(target_club_id uuid, operation text, payload jsonb, use_platform_lease boolean)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare
  allowed_seasons boolean;
  allowed_resources boolean;
  season_id uuid;
  start_date date;
  end_date date;
  new_name text;
begin
  if auth.uid() is null or target_club_id is null or use_platform_lease is null
    or not (case when use_platform_lease then pilotoki_private.has_active_platform_lease(auth.uid(),target_club_id)
      else public.has_club_permission(target_club_id,'club.manage') end) then
    raise exception 'Club setup access denied' using errcode='42501';
  end if;
  allowed_resources := pilotoki_private.club_setup_module_enabled(target_club_id,'tournaments')
    or pilotoki_private.club_setup_module_enabled(target_club_id,'reservations')
    or pilotoki_private.club_setup_module_enabled(target_club_id,'championships');
  allowed_seasons := allowed_resources or pilotoki_private.club_setup_module_enabled(target_club_id,'licences');
  if not allowed_seasons then raise exception 'Club setup disabled' using errcode='42501'; end if;
  if operation is null or operation not in ('list','create_season','activate_season','delete_season','create_resource') then
    raise exception 'Unknown club setup action' using errcode='22023';
  end if;
  if operation <> 'list' then
    perform 1 from public.clubs where id=target_club_id for update;
    if not found then raise exception 'Club not found' using errcode='P0002'; end if;
  end if;
  if operation = 'create_season' then
    new_name := btrim(coalesce(payload->>'name',''));
    start_date := (payload->>'startsOn')::date;
    end_date := (payload->>'endsOn')::date;
    if new_name='' or length(new_name)>80 or start_date is null or end_date is null or start_date>=end_date
      or jsonb_typeof(payload->'isActive') is distinct from 'boolean' then
      raise exception 'Invalid season' using errcode='22023';
    end if;
    insert into public.club_seasons(club_id,name,starts_on,ends_on,is_active)
    values(target_club_id,new_name,start_date,end_date,false) returning id into season_id;
    if (payload->>'isActive')::boolean then
      update public.club_seasons set is_active=false where club_id=target_club_id and is_active;
      update public.club_seasons set is_active=true where id=season_id and club_id=target_club_id;
    end if;
  elsif operation in ('activate_season','delete_season') then
    season_id := (payload->>'id')::uuid;
    perform 1 from public.club_seasons where id=season_id and club_id=target_club_id;
    if not found then raise exception 'Season not in selected club' using errcode='42501'; end if;
    if operation='activate_season' then
      update public.club_seasons set is_active=false where club_id=target_club_id and is_active and id<>season_id;
      update public.club_seasons set is_active=true where id=season_id and club_id=target_club_id;
    else
      delete from public.club_seasons where id=season_id and club_id=target_club_id;
    end if;
  elsif operation='create_resource' then
    if not allowed_resources then raise exception 'Resource module disabled' using errcode='42501'; end if;
    new_name := btrim(coalesce(payload->>'name',''));
    if new_name='' or length(new_name)>120 then raise exception 'Invalid resource name' using errcode='22023'; end if;
    insert into public.reservable_resources(club_id,name,is_active) values(target_club_id,new_name,true);
  end if;
  return jsonb_build_object('clubId',target_club_id,'canManageResources',allowed_resources,
    'seasons',(select coalesce(jsonb_agg(jsonb_build_object('id',s.id,'name',s.name,'startsOn',s.starts_on,'endsOn',s.ends_on,'isActive',s.is_active) order by s.starts_on desc),'[]'::jsonb) from public.club_seasons s where s.club_id=target_club_id),
    'resources',(select coalesce(jsonb_agg(jsonb_build_object('id',r.id,'name',r.name,'isActive',r.is_active) order by r.name),'[]'::jsonb) from public.reservable_resources r where r.club_id=target_club_id and allowed_resources));
end;
$$;
revoke all on function public.admin_club_sport_setup(uuid,text,jsonb,boolean) from public,anon,authenticated,service_role;
grant execute on function public.admin_club_sport_setup(uuid,text,jsonb,boolean) to authenticated;
commit;
