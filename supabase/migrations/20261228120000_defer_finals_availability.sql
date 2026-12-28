-- Collect finals availability after registration; no existing availability or fixture is rewritten.
drop trigger tournament_team_availability_finals_minimum_guard on public.tournament_team_availability_slots;
drop trigger tournament_team_status_finals_minimum_guard on public.tournament_teams;
drop trigger tournament_finals_minimum_guard on public.tournaments;
drop trigger tournament_play_windows_finals_minimum_guard on public.tournament_play_windows;

create or replace function pilotoki_private.tournament_finals_availability_locked(
  target_tournament_id uuid, target_series_id uuid
) returns boolean language sql stable set search_path = '' as $$
  select exists (
    select 1 from public.tournaments t
    where t.id=target_tournament_id
      and t.status in ('completed','archived','cancelled')
  ) or exists (
    select 1 from public.tournament_matches m
    where m.tournament_id=target_tournament_id and m.series_id=target_series_id
      and m.phase='finals'
      and (exists (
        select 1 from public.tournament_match_events l
        join public.events e on e.id=l.event_id
        where l.match_id=m.id and e.publication_status='published'
      ) or exists (
        select 1 from public.tournament_match_results r
        where r.match_id=m.id and r.status='validated'
      ))
  );
$$;
revoke all on function pilotoki_private.tournament_finals_availability_locked(uuid,uuid) from public, anon, authenticated;

CREATE OR REPLACE FUNCTION public.save_my_tournament_registration_v2(target_tournament_id uuid, payload jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  target_user_id uuid := auth.uid();
  target_tournament public.tournaments;
  availability_payload jsonb := coalesce(payload->'availability_slots', '[]'::jsonb);
  availability_item jsonb;
  availability_date date;
  availability_starts_at time;
  availability_ends_at time;
  availability_phase text;
  slot_key text;
  seen_keys text[] := '{}'::text[];
  pool_selected_count integer := 0;
  pool_weekend_count integer := 0;
  finals_selected_count integer := 0;
  target_team_id uuid;
begin
  perform pilotoki_private.require_shared_tournament_module(target_tournament_id, 'registrations');
  if target_user_id is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;

  select tournament.*
  into target_tournament
  from public.tournaments as tournament
  where tournament.id = target_tournament_id;

  if target_tournament.id is null then
    raise exception 'Tournament not found' using errcode = 'P0002';
  end if;

  if jsonb_typeof(availability_payload) <> 'array' then
    raise exception 'Tournament availability slots are invalid'
      using errcode = '22023';
  end if;

  for availability_item in
    select value from jsonb_array_elements(availability_payload)
  loop
    if coalesce(availability_item->>'date', '') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
      or coalesce(availability_item->>'starts_at', '') !~ '^[0-9]{2}:[0-9]{2}(:[0-9]{2})?$'
      or coalesce(availability_item->>'ends_at', '') !~ '^[0-9]{2}:[0-9]{2}(:[0-9]{2})?$' then
      raise exception 'Tournament availability slots are invalid'
        using errcode = '22023';
    end if;

    availability_date := (availability_item->>'date')::date;
    availability_starts_at := (availability_item->>'starts_at')::time;
    availability_ends_at := (availability_item->>'ends_at')::time;
    slot_key := concat(
      availability_date,
      '|',
      availability_starts_at,
      '|',
      availability_ends_at
    );

    if slot_key = any(seen_keys) then
      raise exception 'Tournament availability slots are invalid'
        using errcode = '22023';
    end if;
    seen_keys := array_append(seen_keys, slot_key);

    select generated.phase
    into availability_phase
    from public.tournament_generated_slots(target_tournament_id) as generated
    where generated.play_date = availability_date
      and generated.starts_at = availability_starts_at
      and generated.ends_at = availability_ends_at
    order by (generated.phase = 'pools') desc
    limit 1;

    if availability_phase is null then
      raise exception 'Tournament availability slots are invalid'
        using errcode = '22023';
    end if;

    if availability_phase = 'pools' then
      pool_selected_count := pool_selected_count + 1;
      if extract(dow from availability_date)::integer in (0, 6) then
        pool_weekend_count := pool_weekend_count + 1;
      end if;
    end if;
  end loop;

  if pool_selected_count < target_tournament.minimum_availability_slots then
    raise exception 'Tournament availability minimum not reached'
      using errcode = '22023';
  end if;

  if pool_weekend_count < target_tournament.minimum_weekend_availability_slots then
    raise exception 'Tournament weekend availability minimum not reached'
      using errcode = '22023';
  end if;

  target_team_id := public.save_my_tournament_registration(
    target_tournament_id,
    payload || jsonb_build_object('availability_rules', '[]'::jsonb)
  );

  -- Only replace pool slots; preserve finals and historical shared tuples.
  delete from public.tournament_team_availability_slots a
  where a.team_id = target_team_id
    and exists (
    select 1 from public.tournament_generated_slots(target_tournament_id) g
    where g.phase='pools' and g.play_date=a.play_date
      and g.starts_at=a.starts_at and g.ends_at=a.ends_at
  )
    and not exists (
    select 1 from public.tournament_generated_slots(target_tournament_id) g
    where g.phase='finals' and g.play_date=a.play_date
      and g.starts_at=a.starts_at and g.ends_at=a.ends_at
  );

  insert into public.tournament_team_availability_slots (
    team_id,
    tournament_id,
    play_date,
    starts_at,
    ends_at
  )
  select
    target_team_id,
    target_tournament_id,
    (item.value->>'date')::date,
    (item.value->>'starts_at')::time,
    (item.value->>'ends_at')::time
  from jsonb_array_elements(availability_payload) as item(value)
  where exists (
    select 1 from public.tournament_generated_slots(target_tournament_id) g
    where g.phase='pools' and g.play_date=(item.value->>'date')::date
      and g.starts_at=(item.value->>'starts_at')::time and g.ends_at=(item.value->>'ends_at')::time
  )
  on conflict (team_id, play_date, starts_at, ends_at) do nothing;

  select count(*) into finals_selected_count
  from public.tournament_team_availability_slots a
  where a.team_id=target_team_id and exists (
    select 1 from public.tournament_generated_slots(target_tournament_id) g
    where g.phase='finals' and g.play_date=a.play_date
      and g.starts_at=a.starts_at and g.ends_at=a.ends_at
  );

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
    'team_availability_slots_saved',
    target_tournament.status,
    target_tournament.status,
    jsonb_build_object(
      'team_id', target_team_id,
      'pool_slot_count', pool_selected_count,
      'pool_weekend_slot_count', pool_weekend_count,
      'finals_slot_count', finals_selected_count
    ),
    target_user_id
  );

  return target_team_id;
end;
$function$;

CREATE OR REPLACE FUNCTION public.save_my_tournament_registration_v4(target_tournament_id uuid, payload jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  selected_slot jsonb;
  partner_id uuid := nullif(payload->>'partner_member_id','')::uuid;
  saved_team_id uuid;
begin
  perform pilotoki_private.require_shared_tournament_module(target_tournament_id, 'registrations');
  -- Reject selected dates that conflict with either identified player before saving.
  if exists (
    select 1
    from jsonb_array_elements(coalesce(payload->'availability_slots','[]'::jsonb)) slot
    join public.tournament_registration_busy_dates(target_tournament_id,partner_id) busy
      on busy.play_date = (slot->>'date')::date
      where exists (
    select 1 from public.tournament_generated_slots(target_tournament_id) g
    where g.phase='pools' and g.play_date=(slot->>'date')::date
      and g.starts_at=(slot->>'starts_at')::time and g.ends_at=(slot->>'ends_at')::time
  )
  ) then
    raise exception 'Tournament cross-event busy date' using errcode = '22023';
  end if;
  saved_team_id := public.save_my_tournament_registration_v3(target_tournament_id,payload);
  -- The registration write shares this transaction; an error rolls it back.
  if exists (
    select 1
    from public.tournament_team_availability_slots slots
    join public.tournament_registration_busy_dates(target_tournament_id,partner_id) busy
      on busy.play_date=slots.play_date
    where slots.team_id=saved_team_id
      and exists (
    select 1 from public.tournament_generated_slots(target_tournament_id) g
    where g.phase='pools' and g.play_date=slots.play_date
      and g.starts_at=slots.starts_at and g.ends_at=slots.ends_at
  )
  ) then
    raise exception 'Tournament cross-event busy date' using errcode = '22023';
  end if;
  return saved_team_id;
end;
$function$;

CREATE OR REPLACE FUNCTION public.save_my_tournament_registration_v5(target_tournament_id uuid, payload jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  saved_team_id uuid;
  selected_profile_id uuid := nullif(payload->>'partner_profile_id', '')::uuid;
  partner_identity jsonb;
  external_id uuid;
  submitter_nickname text := btrim(coalesce(payload->>'submitter_nickname', ''));
  partner_nickname text := btrim(coalesce(payload->>'partner_nickname', ''));
  submitter_role text := payload->>'submitter_role';
begin
  perform pilotoki_private.require_shared_tournament_module(target_tournament_id, 'registrations');
  if auth.uid() is null then raise exception 'Authentication required' using errcode = '42501'; end if;
  if jsonb_typeof(payload) is distinct from 'object'
    or char_length(submitter_nickname) > 40 or char_length(partner_nickname) > 40
    or submitter_nickname ~ '[[:cntrl:]]' or partner_nickname ~ '[[:cntrl:]]'
  then raise exception 'Tournament nickname is invalid' using errcode = '22023'; end if;
  if selected_profile_id is not null then
    if not exists (
      select 1 from public.tournament_teams t
      where t.tournament_id = target_tournament_id and t.submitted_by = auth.uid()
        and t.status <> 'withdrawn'
    ) then
      perform pilotoki_private.require_tournament_registration_access(target_tournament_id);
    end if;
    if nullif(payload->>'partner_member_id','') is not null then
      raise exception 'Tournament partner is invalid' using errcode = '22023';
    end if;
    partner_identity := pilotoki_private.tournament_network_partner(
      target_tournament_id, selected_profile_id, payload->>'partner_email'
    );
    if partner_identity is null then
      raise exception 'Tournament partner account could not be confirmed' using errcode = '22023';
    end if;
    -- Serialize account links so two parallel registrations cannot represent
    -- the same account twice in the same series.
    perform pg_advisory_xact_lock(hashtextextended('tournament-registration-account:' || selected_profile_id::text, 0));
    if exists (
      select 1 from public.tournament_teams t
      where t.tournament_id = target_tournament_id
        and t.series_id = nullif(payload->>'series_id','')::uuid
        and t.status in ('pending','accepted')
        and t.submitted_by is distinct from auth.uid()
        and public.tournament_profile_is_linked_to_team(t.id, selected_profile_id)
    ) then
      raise exception 'A player can only belong to one active team per tournament' using errcode = '23505';
    end if;
    payload := payload || jsonb_build_object(
      'partner_first_name', partner_identity->>'first_name',
      'partner_last_name', partner_identity->>'last_name',
      'partner_club_name', coalesce(nullif(partner_identity->>'club_name',''), payload->>'partner_club_name')
    );
    if exists (
      select 1 from jsonb_array_elements(coalesce(payload->'availability_slots','[]'::jsonb)) slot
      join pilotoki_private.tournament_network_partner_busy_dates(target_tournament_id, selected_profile_id) busy
        on busy.play_date = (slot->>'date')::date
      where exists (
    select 1 from public.tournament_generated_slots(target_tournament_id) g
    where g.phase='pools' and g.play_date=(slot->>'date')::date
      and g.starts_at=(slot->>'starts_at')::time and g.ends_at=(slot->>'ends_at')::time
  )
    ) then raise exception 'Tournament cross-event busy date' using errcode = '22023'; end if;
  end if;

  saved_team_id := public.save_my_tournament_registration_v4(target_tournament_id, payload);

  if selected_profile_id is not null then
    -- The existing account association model is reused. Do not copy any
    -- cross-club member_id or contact data from another club's licence.
    select i.id into external_id
    from public.tournament_external_player_identities i
    where i.source = 'pilotoki_registration' and i.profile_id = selected_profile_id
      and i.status = 'verified'
      and i.first_name_normalized = public.normalize_member_identity(partner_identity->>'first_name')
      and i.last_name_normalized = public.normalize_member_identity(partner_identity->>'last_name')
    order by i.created_at, i.id limit 1;
    if external_id is null then
      insert into public.tournament_external_player_identities (
        source, first_name, last_name, first_name_normalized, last_name_normalized,
        profile_id, status, verification_method, verified_at
      ) values (
        'pilotoki_registration', partner_identity->>'first_name', partner_identity->>'last_name',
        public.normalize_member_identity(partner_identity->>'first_name'),
        public.normalize_member_identity(partner_identity->>'last_name'),
        selected_profile_id, 'verified', 'registration_email_match', now()
      ) returning id into external_id;
    end if;
    update public.tournament_team_players player
    set external_identity_id = external_id
    where player.team_id = saved_team_id and player.role::text <> submitter_role
      and player.member_id is null;
    if not found then raise exception 'Tournament partner is invalid' using errcode = '22023'; end if;
    -- Repeat the conflict check after writing, in the same transaction.
    if exists (
      select 1 from public.tournament_team_availability_slots a
      join pilotoki_private.tournament_network_partner_busy_dates(target_tournament_id, selected_profile_id) busy
        on busy.play_date = a.play_date
      where a.team_id = saved_team_id
      and exists (
    select 1 from public.tournament_generated_slots(target_tournament_id) g
    where g.phase='pools' and g.play_date=a.play_date
      and g.starts_at=a.starts_at and g.ends_at=a.ends_at
  )
    ) then raise exception 'Tournament cross-event busy date' using errcode = '22023'; end if;
  end if;

  update public.tournament_team_players player
  set nickname = case when player.role::text = submitter_role
    then submitter_nickname else partner_nickname end
  where player.team_id = saved_team_id;
  return saved_team_id;
end;
$function$;

CREATE OR REPLACE FUNCTION public.admin_update_tournament_with_finals_minimum(target_id uuid, payload jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  target_minimum integer := coalesce(
    nullif(payload->>'minimum_finals_availability_slots', '')::integer,
    35
  );
  target_fee_cents integer := coalesce(
    nullif(payload->>'registration_fee_cents', '')::integer,
    0
  );
  previous_minimum integer;
  previous_fee_cents integer;
  previous_status public.tournament_status;
begin
  if target_minimum < 0 then
    raise exception 'Tournament availability settings are invalid'
      using errcode = '22023';
  end if;

  if target_fee_cents < 0 then
    raise exception 'Tournament registration fee is invalid'
      using errcode = '22023';
  end if;

  select
    tournament.minimum_finals_availability_slots,
    tournament.registration_fee_cents,
    tournament.status
  into previous_minimum, previous_fee_cents, previous_status
  from public.tournaments as tournament
  where tournament.id = target_id;

  if previous_fee_cents is distinct from target_fee_cents
    and previous_status not in ('preparation', 'configuration') then
    raise exception 'Tournament registration fee is locked after registrations open'
      using errcode = 'P0001';
  end if;

  perform public.admin_update_tournament(target_id, payload);

  update public.tournaments
  set
    minimum_finals_availability_slots = target_minimum,
    registration_fee_cents = target_fee_cents,
    updated_by = auth.uid(),
    updated_at = now()
  where id = target_id;

  if previous_minimum is distinct from target_minimum then
    insert into public.tournament_audit_log (
      tournament_id,
      action,
      payload,
      created_by
    )
    values (
      target_id,
      'finals_availability_minimum_updated',
      jsonb_build_object(
        'before', previous_minimum,
        'after', target_minimum
      ),
      auth.uid()
    );
  end if;

  if previous_fee_cents is distinct from target_fee_cents then
    insert into public.tournament_audit_log (
      tournament_id,
      action,
      payload,
      created_by
    )
    values (
      target_id,
      'registration_fee_updated',
      jsonb_build_object(
        'before_cents', previous_fee_cents,
        'after_cents', target_fee_cents
      ),
      auth.uid()
    );
  end if;
end;
$function$;

CREATE OR REPLACE FUNCTION public.platform_admin_update_tournament(target_club_id uuid, target_id uuid, payload jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  target_minimum integer := coalesce(
    nullif(payload->>'minimum_finals_availability_slots', '')::integer,
    35
  );
  target_fee_cents integer := coalesce(
    nullif(payload->>'registration_fee_cents', '')::integer,
    0
  );
  previous_minimum integer;
  previous_fee_cents integer;
  previous_status public.tournament_status;
begin
  if auth.uid() is null or target_club_id is null
    or not coalesce(pilotoki_private.has_active_platform_lease(auth.uid(), target_club_id), false) then
    raise exception 'Forbidden' using errcode = '42501';
  end if;
  if not coalesce((select (modules->>'tournaments')::boolean
    from pilotoki_private.club_module_profiles where club_id = target_club_id), true) then
    raise exception 'Tournament module disabled' using errcode = '42501';
  end if;
  if target_minimum < 0 then
    raise exception 'Tournament availability settings are invalid'
      using errcode = '22023';
  end if;

  if target_fee_cents < 0 then
    raise exception 'Tournament registration fee is invalid'
      using errcode = '22023';
  end if;

  select
    tournament.minimum_finals_availability_slots,
    tournament.registration_fee_cents,
    tournament.status
  into previous_minimum, previous_fee_cents, previous_status
  from public.tournaments as tournament
  where tournament.id = target_id and tournament.club_id = target_club_id
  for update;

  if not found then
    raise exception 'Tournament not found' using errcode = 'P0002';
  end if;

  if previous_fee_cents is distinct from target_fee_cents
    and previous_status not in ('preparation', 'configuration') then
    raise exception 'Tournament registration fee is locked after registrations open'
      using errcode = 'P0001';
  end if;

  perform pilotoki_private.platform_admin_update_tournament_core(target_club_id, target_id, payload);

  update public.tournaments
  set
    minimum_finals_availability_slots = target_minimum,
    registration_fee_cents = target_fee_cents,
    updated_by = auth.uid(),
    updated_at = now()
  where id = target_id and club_id = target_club_id;

  if previous_minimum is distinct from target_minimum then
    insert into public.tournament_audit_log (
      tournament_id,
      action,
      payload,
      created_by
    )
    values (
      target_id,
      'finals_availability_minimum_updated',
      jsonb_build_object(
        'before', previous_minimum,
        'after', target_minimum
      ),
      auth.uid()
    );
  end if;

  if previous_fee_cents is distinct from target_fee_cents then
    insert into public.tournament_audit_log (
      tournament_id,
      action,
      payload,
      created_by
    )
    values (
      target_id,
      'registration_fee_updated',
      jsonb_build_object(
        'before_cents', previous_fee_cents,
        'after_cents', target_fee_cents
      ),
      auth.uid()
    );
  end if;
end;
$function$;

CREATE OR REPLACE FUNCTION public.update_my_tournament_team_finals_availability(target_tournament_id uuid, target_team_id uuid, selected_slots jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  linked_team_id uuid;
  linked_series_id uuid;
  finals_start date;
  finals_end date;
  minimum_finals integer;
  item jsonb;
  count_selected integer := 0;
begin
  if auth.uid() is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;

  perform pilotoki_private.require_shared_tournament_module(target_tournament_id,'tournamentPlanning');
  select team.id, team.series_id into linked_team_id, linked_series_id
  from public.tournament_teams team
  where team.id = target_team_id
    and team.tournament_id = target_tournament_id
    and team.status in ('pending', 'accepted')
    and public.tournament_profile_is_linked_to_team(team.id, auth.uid())
  order by case when team.status = 'accepted' then 0 else 1 end,
           team.registered_at desc
  limit 1;

  if linked_team_id is null then
    raise exception 'No linked active tournament team' using errcode = '42501';
  end if;

  select t.finals_starts_on, t.finals_ends_on, t.minimum_finals_availability_slots
    into finals_start, finals_end, minimum_finals
    from public.tournaments t where t.id = target_tournament_id
      and t.status in ('registrations_open','registrations_closed','pools_generated','pools_validated','planning_generated','planning_published','in_progress')
    for update;
  if pilotoki_private.tournament_finals_availability_locked(target_tournament_id, linked_series_id) then
    raise exception 'Tournament finals availability is locked' using errcode = 'P0001';
  end if;
  if finals_start is null or finals_end is null then
    raise exception 'Tournament finals are not configured' using errcode = '22023';
  end if;
  if jsonb_typeof(selected_slots) is distinct from 'array' then
    raise exception 'Tournament availability slots are invalid' using errcode = '22023';
  end if;

  for item in select value from jsonb_array_elements(selected_slots)
  loop
    if coalesce(item->>'date', '') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
      or coalesce(item->>'starts_at', '') !~ '^[0-9]{2}:[0-9]{2}(:[0-9]{2})?$'
      or coalesce(item->>'ends_at', '') !~ '^[0-9]{2}:[0-9]{2}(:[0-9]{2})?$'
      or (item->>'date')::date not between finals_start and finals_end
      or not exists (
        select 1
        from public.tournament_generated_slots(target_tournament_id) slot
        where slot.phase = 'finals'
          and slot.play_date = (item->>'date')::date
          and slot.starts_at = (item->>'starts_at')::time
          and slot.ends_at = (item->>'ends_at')::time
      ) then
      raise exception 'Tournament availability slots are invalid' using errcode = '22023';
    end if;
    count_selected := count_selected + 1;
  end loop;
  if count_selected <> (
    select count(distinct row((value->>'date')::date, (value->>'starts_at')::time, (value->>'ends_at')::time))
    from jsonb_array_elements(selected_slots)
  ) then
    raise exception 'Duplicate tournament availability slots' using errcode = '22023';
  end if;

  -- Do not retain or add availability on any day with a fixture in another
  -- native or imported tournament. A teammate's conflict blocks the full date.
  if exists (
    select 1 from jsonb_array_elements(selected_slots) candidate
    join public.tournament_team_busy_dates_for_team(target_tournament_id, linked_team_id) busy
      on busy.play_date = (candidate->>'date')::date
  ) then
    raise exception 'Tournament cross-event busy date' using errcode = '22023';
  end if;

  -- Never alter pool availability, or out-of-window selections kept when dates changed.
  delete from public.tournament_team_availability_slots a
  where a.team_id = linked_team_id
    and a.tournament_id = target_tournament_id
    and a.play_date between finals_start and finals_end
    and exists (
      select 1 from public.tournament_generated_slots(target_tournament_id) generated
      where generated.phase = 'finals'
        and generated.play_date = a.play_date
        and generated.starts_at = a.starts_at
        and generated.ends_at = a.ends_at
    )
    and not exists (
    select 1 from public.tournament_generated_slots(target_tournament_id) g
    where g.phase='pools' and g.play_date=a.play_date
      and g.starts_at=a.starts_at and g.ends_at=a.ends_at
  );

  insert into public.tournament_team_availability_slots
    (team_id, tournament_id, play_date, starts_at, ends_at)
  select linked_team_id, target_tournament_id,
         (value->>'date')::date, (value->>'starts_at')::time, (value->>'ends_at')::time
  from jsonb_array_elements(selected_slots)
  on conflict (team_id, play_date, starts_at, ends_at) do nothing;

  insert into public.tournament_audit_log
    (tournament_id, action, payload, created_by)
  values (target_tournament_id, 'finals_availability_updated_by_player',
          jsonb_build_object('team_id', linked_team_id, 'slot_count', count_selected,
            'minimum', minimum_finals,
            'minimum_reached', public.tournament_team_finals_availability_is_valid(linked_team_id)),
          auth.uid());
end;
$function$;

CREATE OR REPLACE FUNCTION public.update_my_tournament_finals_availability(target_tournament_id uuid, selected_slots jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  linked_team_id uuid;
begin
  if auth.uid() is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;

  perform pilotoki_private.require_shared_tournament_module(target_tournament_id,'tournamentPlanning');
  select team.id into linked_team_id
  from public.tournament_teams team
  where team.tournament_id = target_tournament_id
    and team.status in ('pending', 'accepted')
    and public.tournament_profile_is_linked_to_team(team.id, auth.uid())
  order by case when team.status = 'accepted' then 0 else 1 end,
           team.registered_at desc
  limit 1;

  if linked_team_id is null then
    raise exception 'No linked active tournament team' using errcode = '42501';
  end if;

  perform public.update_my_tournament_team_finals_availability(target_tournament_id, linked_team_id, selected_slots);
end;
$function$;

CREATE OR REPLACE FUNCTION public.get_my_tournament_finals_availabilities(target_tournament_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce(jsonb_agg(
    jsonb_build_object(
      'team_id', team.id,
      'series_id', team.series_id,
      'locked', pilotoki_private.tournament_finals_availability_locked(target_tournament_id, team.series_id),
      'minimum_reached', public.tournament_team_finals_availability_is_valid(team.id),
      'series_name', series.name,
      'team_label', public.tournament_team_public_label(team.id),
      'availability_slots', (
        select coalesce(jsonb_agg(
          jsonb_build_object('play_date', slot.play_date, 'starts_at', slot.starts_at, 'ends_at', slot.ends_at)
          order by slot.play_date, slot.starts_at, slot.ends_at
        ), '[]'::jsonb)
        from public.tournament_team_availability_slots slot
        where slot.team_id = team.id and slot.tournament_id = target_tournament_id
      ),
      'player_member_ids', (
        select coalesce(jsonb_agg(distinct player.member_id)
          filter (where player.member_id is not null), '[]'::jsonb)
        from public.tournament_team_players player
        where player.team_id = team.id
      )
    ) order by series.display_order, team.registered_at desc
  ), '[]'::jsonb)
  from public.tournament_teams team
  join public.tournament_series series on series.id = team.series_id
  where team.tournament_id = target_tournament_id
    and team.status in ('pending', 'accepted')
    and auth.uid() is not null
    and public.tournament_profile_is_linked_to_team(team.id, auth.uid());
$function$;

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

    if not (public.tournament_team_finals_availability_is_valid(entry.team_a_id)
        and public.tournament_team_finals_availability_is_valid(entry.team_b_id)) then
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
      and (public.tournament_final_plan_is_confirmed_manual(m.id)
        or (public.tournament_team_finals_availability_is_valid(m.team_a_id)
        and public.tournament_team_finals_availability_is_valid(m.team_b_id)))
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

CREATE OR REPLACE FUNCTION public.admin_list_blocked_tournament_finals()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare target_club uuid;
begin
  target_club:=public.admin_current_club_id();
  if (select auth.uid()) is null or target_club is null
    or not public.has_club_permission(target_club,'tournaments.manage') then
    raise exception 'Forbidden' using errcode='42501';
  end if;

  return coalesce((
    select jsonb_agg(item order by item->>'sort_key', item->>'series_name')
    from (
      select jsonb_build_object(
        'kind','unpublished',
        'tournament_id',m.tournament_id,
        'tournament_name',t.name,
        'series_name',s.name,
        'match_id',m.id,
        'round',m.final_round,
        'display_order',m.display_order,
        'team_a',public.tournament_team_public_label(m.team_a_id),
        'team_b',public.tournament_team_public_label(m.team_b_id),
        'play_date',p.play_date,
        'starts_at',p.starts_at,
        'reason',case
          when not (public.tournament_team_finals_availability_is_valid(m.team_a_id)
        and public.tournament_team_finals_availability_is_valid(m.team_b_id))
            then 'finals_availability_incomplete'
          when p.match_id is null then 'no_slot'
          when public.tournament_planning_starts_at(p.play_date,p.starts_at,r.timezone)<=now()
            then 'past_slot'
          when not exists (
            select 1 from public.tournament_team_availability_slots a
            where a.tournament_id=m.tournament_id and a.team_id=m.team_a_id
              and a.play_date=p.play_date and a.starts_at=p.starts_at
              and a.ends_at=p.ends_at
          ) or not exists (
            select 1 from public.tournament_team_availability_slots b
            where b.tournament_id=m.tournament_id and b.team_id=m.team_b_id
              and b.play_date=p.play_date and b.starts_at=p.starts_at
              and b.ends_at=p.ends_at
          ) then 'incompatible_availability'
          when exists (
            select 1 from public.calendar_occupations o
            where o.resource_id=p.resource_id and o.cancelled_at is null
              and o.starts_at<public.tournament_planning_starts_at(p.play_date,p.ends_at,r.timezone)
              and o.ends_at>public.tournament_planning_starts_at(p.play_date,p.starts_at,r.timezone)
          ) then 'occupied'
          when exists (
            select 1 from public.tournament_final_planning_nodes other
            where other.resource_id=p.resource_id and other.play_date=p.play_date
              and other.starts_at<p.ends_at and other.ends_at>p.starts_at
              and not (other.tournament_id=m.tournament_id and
                other.series_id=m.series_id and
                other.round_number=m.final_round_number and
                other.display_order=m.display_order)
          ) then 'occupied'
          else 'publication_pending'
        end,
        'sort_key',coalesce(to_char(p.play_date,'YYYY-MM-DD'),'0000-00-00')
      ) as item
      from public.tournament_matches m
      join public.tournaments t on t.id=m.tournament_id
        and t.club_id=target_club
        and t.status not in ('completed','archived','cancelled')
      join public.tournament_series s on s.id=m.series_id
      left join public.tournament_match_planning p on p.match_id=m.id
      left join public.reservable_resources r on r.id=p.resource_id
      left join public.tournament_match_results result on result.match_id=m.id
      where m.phase='finals'
        and m.team_a_id is not null and m.team_b_id is not null
        and (result.id is null or result.status<>'validated')
        and not exists (
          select 1 from public.tournament_match_events me
          where me.match_id=m.id
        )

      union all

      select jsonb_build_object(
        'kind','engine_error',
        'tournament_id',t.id,
        'tournament_name',t.name,
        'series_name',s.name,
        'match_id',e.match_id,
        'round',null,
        'display_order',null,
        'team_a',null,
        'team_b',null,
        'play_date',null,
        'starts_at',null,
        'reason','engine_error',
        'sort_key','0000-00-00'
      ) as item
      from public.tournament_final_auto_progress_errors e
      join public.tournaments t on t.id=e.tournament_id
        and t.club_id=target_club and t.status not in ('completed','archived','cancelled')
      join public.tournament_series s on s.id=e.series_id
      where not exists(
        select 1 from public.tournament_match_events link
        where link.match_id=e.match_id
      )
    ) issue
  ),'[]'::jsonb);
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
          'minimum_reached', public.tournament_team_finals_availability_is_valid(team.id),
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

CREATE OR REPLACE FUNCTION public.admin_save_tournament_final_full_planning(target_tournament_id uuid, payload jsonb)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  target_club_id uuid := public.admin_current_club_id();
  target_tournament public.tournaments;
  planning_values jsonb := coalesce(payload->'nodes', '[]'::jsonb);
  planning_item jsonb;
  target_node public.tournament_final_planning_nodes;
  target_match public.tournament_matches;
  target_series_id uuid;
  target_round_number integer;
  target_display_order integer;
  target_resource_id uuid;
  target_play_date date;
  target_starts_at time;
  target_ends_at time;
  target_source text;
  node_key text;
  seen_node_keys text[] := '{}'::text[];
  planned_count integer := 0;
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

  if jsonb_typeof(planning_values) <> 'array' then
    raise exception 'Tournament finals full planning payload is invalid'
      using errcode = '22023';
  end if;

  -- Première passe : verrouillage logique et libération des nœuds modifiés.
  for planning_item in
    select value from jsonb_array_elements(planning_values)
  loop
    target_series_id := nullif(planning_item->>'series_id', '')::uuid;
    target_round_number := nullif(planning_item->>'round_number', '')::integer;
    target_display_order := nullif(planning_item->>'display_order', '')::integer;
    node_key := concat(
      target_series_id,
      '|', target_round_number,
      '|', target_display_order
    );

    if target_series_id is null
      or target_round_number is null
      or target_display_order is null
      or node_key = any(seen_node_keys) then
      raise exception 'Tournament finals full planning payload is invalid'
        using errcode = '22023';
    end if;

    select node.*
    into target_node
    from public.tournament_final_planning_nodes as node
    where node.tournament_id = target_tournament.id
      and node.series_id = target_series_id
      and node.round_number = target_round_number
      and node.display_order = target_display_order
    for update;

    if target_node.tournament_id is null then
      raise exception 'Tournament finals planning node is invalid'
        using errcode = '22023';
    end if;

    select match.*
    into target_match
    from public.tournament_matches as match
    where match.tournament_id = target_tournament.id
      and match.series_id = target_series_id
      and match.phase = 'finals'
      and match.final_round_number = target_round_number
      and match.display_order = target_display_order;

    if target_match.id is not null and (
      exists (
        select 1
        from public.tournament_match_events as event_link
        where event_link.match_id = target_match.id
      )
      or exists (
        select 1
        from public.tournament_match_results as result
        where result.match_id = target_match.id
          and result.status = 'validated'
      )
    ) then
      raise exception 'Published or completed tournament finals node is locked'
        using errcode = 'P0001';
    end if;

    update public.tournament_final_planning_nodes as node
    set
      resource_id = null,
      play_date = null,
      starts_at = null,
      ends_at = null,
      source = null,
      updated_at = now()
    where node.tournament_id = target_tournament.id
      and node.series_id = target_series_id
      and node.round_number = target_round_number
      and node.display_order = target_display_order;

    if target_match.id is not null then
      delete from public.tournament_match_planning as planning
      where planning.match_id = target_match.id;

      update public.tournament_matches
      set status = 'to_schedule', updated_at = now()
      where id = target_match.id;
    end if;

    seen_node_keys := array_append(seen_node_keys, node_key);
  end loop;

  -- Deuxième passe : nouvelle affectation. Un nœud sans resource_id reste
  -- volontairement « À programmer ».
  for planning_item in
    select value from jsonb_array_elements(planning_values)
  loop
    target_series_id := nullif(planning_item->>'series_id', '')::uuid;
    target_round_number := nullif(planning_item->>'round_number', '')::integer;
    target_display_order := nullif(planning_item->>'display_order', '')::integer;
    target_resource_id := nullif(planning_item->>'resource_id', '')::uuid;
    target_play_date := nullif(planning_item->>'play_date', '')::date;
    target_starts_at := nullif(planning_item->>'starts_at', '')::time;
    target_ends_at := nullif(planning_item->>'ends_at', '')::time;
    target_source := nullif(planning_item->>'source', '');

    if target_resource_id is null then
      if target_play_date is not null
        or target_starts_at is not null
        or target_ends_at is not null
        or target_source is not null then
        raise exception 'Tournament finals full planning payload is invalid'
          using errcode = '22023';
      end if;
      continue;
    end if;

    if target_play_date is null
      or target_starts_at is null
      or target_ends_at is null
      or target_ends_at <= target_starts_at
      or target_source not in ('generated', 'manual') then
      raise exception 'Tournament finals full planning payload is invalid'
        using errcode = '22023';
    end if;

    if not exists (
      select 1
      from public.tournament_resources as selected
      where selected.tournament_id = target_tournament.id
        and selected.resource_id = target_resource_id
    ) then
      raise exception 'Tournament finals planning resource is invalid'
        using errcode = '22023';
    end if;

    if not exists (
      select 1
      from public.tournament_generated_slots(target_tournament.id) as generated
      where generated.phase = 'finals'
        and generated.play_date = target_play_date
        and generated.starts_at = target_starts_at
        and generated.ends_at = target_ends_at
    ) then
      raise exception 'Tournament finals planning slot is invalid'
        using errcode = '22023';
    end if;

    select match.*
    into target_match
    from public.tournament_matches as match
    where match.tournament_id = target_tournament.id
      and match.series_id = target_series_id
      and match.phase = 'finals'
      and match.final_round_number = target_round_number
      and match.display_order = target_display_order;

    -- L'automatique reste fidèle aux disponibilités. En manuel l'admin peut
    -- forcer n'importe quel créneau Finals ; les conflits sportifs restent
    -- contrôlés séparément.
    if target_source = 'generated' and target_match.id is not null then
      if not (public.tournament_team_finals_availability_is_valid(target_match.team_a_id)
        and public.tournament_team_finals_availability_is_valid(target_match.team_b_id)) then
        raise exception 'Tournament finals availability incomplete' using errcode = '22023';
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
        raise exception 'Tournament finals generated planning violates team availability'
          using errcode = 'P0001';
      end if;
    end if;

    update public.tournament_final_planning_nodes as node
    set
      resource_id = target_resource_id,
      play_date = target_play_date,
      starts_at = target_starts_at,
      ends_at = target_ends_at,
      source = target_source,
      updated_at = now()
    where node.tournament_id = target_tournament.id
      and node.series_id = target_series_id
      and node.round_number = target_round_number
      and node.display_order = target_display_order;

    planned_count := planned_count + 1;
  end loop;

  -- Only actual bracket ancestry is chronological: independent matches
  -- from different branches may overlap or happen out of round order.
  if exists (
    select 1
    from public.tournament_final_planning_nodes as later_node
    join public.tournament_final_planning_nodes as earlier_node
      on earlier_node.tournament_id=later_node.tournament_id
     and earlier_node.series_id=later_node.series_id
     and earlier_node.round_number<later_node.round_number
    where later_node.tournament_id=target_tournament.id
      and later_node.resource_id is not null
      and earlier_node.resource_id is not null
      and public.tournament_final_node_depends_on(
        later_node.series_id,
        later_node.round_number,
        later_node.display_order,
        earlier_node.round_number,
        earlier_node.display_order
      )
      and (later_node.play_date+later_node.starts_at)
          < (earlier_node.play_date+earlier_node.ends_at)
  ) then
    raise exception 'Tournament finals planning violates dependent match order'
      using errcode='P0001';
  end if;

  -- Synchronise immédiatement les matchs sportifs déjà connus. Les futurs matchs
  -- hériteront du créneau via le trigger lors de leur création.
  for target_match in
    select match.*
    from public.tournament_matches as match
    where match.tournament_id = target_tournament.id
      and match.phase = 'finals'
      and exists (
        select 1
        from jsonb_array_elements(planning_values) as item
        where nullif(item->>'series_id', '')::uuid = match.series_id
          and nullif(item->>'round_number', '')::integer = match.final_round_number
          and nullif(item->>'display_order', '')::integer = match.display_order
      )
  loop
    perform public.sync_tournament_final_planning_node_to_match(target_match.id);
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
    'final_stage_full_planning_saved',
    target_tournament.status,
    target_tournament.status,
    jsonb_build_object(
      'nodes_submitted', jsonb_array_length(planning_values),
      'nodes_planned', planned_count
    ),
    auth.uid()
  );

  return planned_count;
end;
$function$;

CREATE OR REPLACE FUNCTION public.sync_tournament_final_planning_node_to_match(target_match_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  target_match public.tournament_matches;
  target_node public.tournament_final_planning_nodes;
  can_apply boolean := false;
begin
  select match.*
  into target_match
  from public.tournament_matches as match
  where match.id = target_match_id
    and match.phase = 'finals';

  if target_match.id is null then
    return;
  end if;

  if exists (
    select 1
    from public.tournament_match_events as event_link
    where event_link.match_id = target_match.id
  ) or exists (
    select 1
    from public.tournament_match_results as result
    where result.match_id = target_match.id
      and result.status = 'validated'
  ) then
    return;
  end if;

  select node.*
  into target_node
  from public.tournament_final_planning_nodes as node
  where node.tournament_id = target_match.tournament_id
    and node.series_id = target_match.series_id
    and node.round_number = target_match.final_round_number
    and node.display_order = target_match.display_order;

  if target_node.tournament_id is null or target_node.resource_id is null then
    delete from public.tournament_match_planning as planning
    where planning.match_id = target_match.id;

    update public.tournament_matches
    set status = 'to_schedule', updated_at = now()
    where id = target_match.id;
    return;
  end if;

  can_apply := target_node.source = 'manual'
    or (
      public.tournament_team_finals_availability_is_valid(target_match.team_a_id)
        and public.tournament_team_finals_availability_is_valid(target_match.team_b_id)
      and exists (
        select 1
        from public.tournament_team_availability_slots as availability
        where availability.tournament_id = target_match.tournament_id
          and availability.team_id = target_match.team_a_id
          and availability.play_date = target_node.play_date
          and availability.starts_at = target_node.starts_at
          and availability.ends_at = target_node.ends_at
      )
      and exists (
        select 1
        from public.tournament_team_availability_slots as availability
        where availability.tournament_id = target_match.tournament_id
          and availability.team_id = target_match.team_b_id
          and availability.play_date = target_node.play_date
          and availability.starts_at = target_node.starts_at
          and availability.ends_at = target_node.ends_at
      )
    );

  if not can_apply then
    delete from public.tournament_match_planning as planning
    where planning.match_id = target_match.id;

    update public.tournament_matches
    set status = 'to_schedule', updated_at = now()
    where id = target_match.id;
    return;
  end if;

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
    target_match.id,
    target_match.tournament_id,
    target_node.resource_id,
    target_node.play_date,
    target_node.starts_at,
    target_node.ends_at,
    target_node.source,
    now()
  )
  on conflict (match_id) do update
  set
    resource_id = excluded.resource_id,
    play_date = excluded.play_date,
    starts_at = excluded.starts_at,
    ends_at = excluded.ends_at,
    source = excluded.source,
    updated_at = now();

  update public.tournament_matches
  set status = 'scheduled', updated_at = now()
  where id = target_match.id;
end;
$function$;
