begin;

-- Keep existing club permission / platform lease checks, row locks, audit,
-- original registration window and all other lifecycle transitions unchanged.
-- Only allow reopening a closed tournament before pool generation.

CREATE OR REPLACE FUNCTION public.admin_transition_tournament(target_id uuid, target_status public.tournament_status)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  target_club_id uuid := public.admin_current_club_id();
  current_tournament public.tournaments;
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

  if target_status = 'configuration' then
    if current_tournament.status <> 'preparation' then
      raise exception 'Invalid tournament transition' using errcode = 'P0001';
    end if;
    if not public.tournament_configuration_is_complete(target_id) then
      raise exception 'Complete resources, series and play windows first' using errcode = 'P0001';
    end if;
  elsif target_status = 'registrations_open' then
    if current_tournament.status not in ('configuration', 'registrations_closed') then
      raise exception 'Invalid tournament transition' using errcode = 'P0001';
    end if;
    if not public.tournament_configuration_is_complete(target_id) then
      raise exception 'Tournament configuration is incomplete' using errcode = 'P0001';
    end if;
    if now() < current_tournament.registration_opens_at
      or now() >= current_tournament.registration_closes_at then
      raise exception 'Registration window is not open' using errcode = 'P0001';
    end if;
  elsif target_status = 'registrations_closed' then
    if current_tournament.status <> 'registrations_open' then
      raise exception 'Invalid tournament transition' using errcode = 'P0001';
    end if;
  elsif target_status = 'cancelled' then
    if current_tournament.status not in (
      'preparation',
      'configuration',
      'registrations_open',
      'registrations_closed'
    ) then
      raise exception 'Tournament cannot be cancelled by the core engine at this stage' using errcode = 'P0001';
    end if;
  else
    raise exception 'Transition belongs to a future tournament engine' using errcode = 'P0001';
  end if;

  update public.tournaments
  set
    status = target_status,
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
    'status_changed',
    current_tournament.status,
    target_status,
    '{}'::jsonb,
    auth.uid()
  );
end;
$function$;

CREATE OR REPLACE FUNCTION public.platform_admin_transition_tournament(target_club_id uuid, target_id uuid, target_status public.tournament_status)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  current_tournament public.tournaments;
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

  if target_status = 'configuration' then
    if current_tournament.status <> 'preparation' then
      raise exception 'Invalid tournament transition' using errcode = 'P0001';
    end if;
    if not public.tournament_configuration_is_complete(target_id) then
      raise exception 'Complete resources, series and play windows first' using errcode = 'P0001';
    end if;
  elsif target_status = 'registrations_open' then
    if current_tournament.status not in ('configuration', 'registrations_closed') then
      raise exception 'Invalid tournament transition' using errcode = 'P0001';
    end if;
    if not public.tournament_configuration_is_complete(target_id) then
      raise exception 'Tournament configuration is incomplete' using errcode = 'P0001';
    end if;
    if now() < current_tournament.registration_opens_at
      or now() >= current_tournament.registration_closes_at then
      raise exception 'Registration window is not open' using errcode = 'P0001';
    end if;
  elsif target_status = 'registrations_closed' then
    if current_tournament.status <> 'registrations_open' then
      raise exception 'Invalid tournament transition' using errcode = 'P0001';
    end if;
  elsif target_status = 'cancelled' then
    if current_tournament.status not in (
      'preparation',
      'configuration',
      'registrations_open',
      'registrations_closed'
    ) then
      raise exception 'Tournament cannot be cancelled by the core engine at this stage' using errcode = 'P0001';
    end if;
  else
    raise exception 'Transition belongs to a future tournament engine' using errcode = 'P0001';
  end if;

  update public.tournaments
  set
    status = target_status,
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
    'status_changed',
    current_tournament.status,
    target_status,
    '{}'::jsonb,
    auth.uid()
  );
end;
$function$;

commit;
