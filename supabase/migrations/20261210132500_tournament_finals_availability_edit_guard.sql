begin;

-- Preserve the existing linked-team, generated-slot and conflict checks.
-- Compare distinct typed date/time tuples, not textual spellings of a slot.
CREATE OR REPLACE FUNCTION public.update_my_tournament_team_finals_availability(target_tournament_id uuid, target_team_id uuid, selected_slots jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  linked_team_id uuid;
  finals_start date;
  finals_end date;
  minimum_finals integer;
  item jsonb;
  count_selected integer := 0;
begin
  if auth.uid() is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;

  select team.id into linked_team_id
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
      and t.status in ('registrations_closed','pools_generated','pools_validated','planning_generated','planning_published','in_progress')
    for update;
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
  if count_selected < coalesce(minimum_finals, 0) then
    raise exception 'Tournament finals availability minimum not reached' using errcode = '22023';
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
    );

  insert into public.tournament_team_availability_slots
    (team_id, tournament_id, play_date, starts_at, ends_at)
  select linked_team_id, target_tournament_id,
         (value->>'date')::date, (value->>'starts_at')::time, (value->>'ends_at')::time
  from jsonb_array_elements(selected_slots)
  on conflict (team_id, play_date, starts_at, ends_at) do nothing;

  perform public.assert_tournament_team_finals_availability(linked_team_id);

  insert into public.tournament_audit_log
    (tournament_id, action, payload, created_by)
  values (target_tournament_id, 'finals_availability_updated_by_player',
          jsonb_build_object('team_id', linked_team_id, 'slot_count', count_selected),
          auth.uid());
end;
$function$;

revoke all on function public.update_my_tournament_team_finals_availability(uuid,uuid,jsonb) from public, anon, authenticated;
grant execute on function public.update_my_tournament_team_finals_availability(uuid,uuid,jsonb) to authenticated;

commit;
