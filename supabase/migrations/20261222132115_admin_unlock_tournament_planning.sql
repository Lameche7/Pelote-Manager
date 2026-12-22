-- Reopen team editing without reopening/recomposing validated pools.
-- This operation only discards an unpublished placement; keep the exact
-- previous placement in the audit log and leave all match and pool IDs intact.
create or replace function public.admin_unlock_tournament_planning(
  target_tournament_id uuid,
  expected_planning jsonb,
  target_club_id uuid default null
)
returns integer
language plpgsql
security definer
set search_path = ''
as $function$
declare
  resolved_club_id uuid;
  target_tournament public.tournaments;
  current_planning jsonb;
  archived_planning jsonb;
  removed_count integer;
begin
  if auth.uid() is null then
    raise exception 'Forbidden' using errcode = '42501';
  end if;
  if target_club_id is null then
    resolved_club_id := public.admin_current_club_id();
    if resolved_club_id is null or not coalesce(public.has_club_permission(resolved_club_id, 'tournaments.manage'), false) then
      raise exception 'Forbidden' using errcode = '42501';
    end if;
  else
    resolved_club_id := target_club_id;
    if not coalesce(public.can_administer_club(resolved_club_id, 'tournaments.manage')
      or pilotoki_private.has_active_platform_lease(auth.uid(), resolved_club_id), false) then
      raise exception 'Forbidden' using errcode = '42501';
    end if;
  end if;

  select tournament.* into target_tournament
  from public.tournaments tournament
  where tournament.id = target_tournament_id and tournament.club_id = resolved_club_id
  for update;
  if target_tournament.id is null then
    raise exception 'Tournament not found' using errcode = 'P0002';
  end if;
  perform pilotoki_private.require_shared_tournament_module(target_tournament_id, 'tournamentPlanning');
  if target_tournament.status <> 'planning_generated' then
    raise exception 'Tournament planning cannot be unlocked at this stage' using errcode = 'P0001';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('pilotoki:club-planning:' || resolved_club_id::text, 0)
  );
  if not public.tournament_pools_are_complete(target_tournament_id) then
    raise exception 'Tournament pools are incomplete' using errcode = 'P0001';
  end if;

  -- Never touch a played match, phase finale, linked calendar event,
  -- recorded result or previously sent reminder.
  if exists (
    select 1 from public.tournament_matches m
    where m.tournament_id = target_tournament_id
      and (m.phase <> 'pools' or m.status not in ('scheduled', 'to_schedule')
        or exists (select 1 from public.tournament_match_events e where e.match_id = m.id)
        or exists (select 1 from public.tournament_match_results r where r.match_id = m.id)
        or exists (select 1 from public.tournament_match_reminder_events r where r.match_id = m.id)
        or exists (select 1 from public.tournament_match_reminder_history r where r.match_id = m.id))
  ) then
    raise exception 'Tournament planning has published or played matches' using errcode = 'P0001';
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
      'match_id', p.match_id,
      'slot_id', concat(p.resource_id, '|', p.play_date, '|', p.starts_at, '|', p.ends_at)
    ) order by p.match_id), '[]'::jsonb),
    coalesce(jsonb_agg(to_jsonb(p) order by p.match_id), '[]'::jsonb)
  into current_planning, archived_planning
  from public.tournament_match_planning p
  where p.tournament_id = target_tournament_id;

  -- The confirmation must refer to the exact official planning displayed.
  if expected_planning is null or jsonb_typeof(expected_planning) <> 'array' then
    raise exception 'Tournament planning changed before unlock' using errcode = 'P0001';
  end if;
  if jsonb_array_length(expected_planning) <> jsonb_array_length(current_planning)
    or not (expected_planning @> current_planning and current_planning @> expected_planning) then
    raise exception 'Tournament planning changed before unlock' using errcode = 'P0001';
  end if;

  delete from public.tournament_match_planning
  where tournament_id = target_tournament_id;
  get diagnostics removed_count = row_count;

  update public.tournament_matches
  set status = 'to_schedule', updated_at = now()
  where tournament_id = target_tournament_id and status = 'scheduled';

  update public.tournaments
  set status = 'pools_validated', updated_by = auth.uid(), updated_at = now()
  where id = target_tournament_id;

  insert into public.tournament_audit_log (
    tournament_id, action, before_status, after_status, payload, created_by
  ) values (
    target_tournament_id, 'planning_unlocked', target_tournament.status, 'pools_validated',
    jsonb_build_object('removed_count', removed_count, 'previous_planning', archived_planning),
    auth.uid()
  );
  return removed_count;
end;
$function$;

revoke all on function public.admin_unlock_tournament_planning(uuid,jsonb,uuid) from public, anon, authenticated;
grant execute on function public.admin_unlock_tournament_planning(uuid,jsonb,uuid) to authenticated;
