-- Release only selected occurrences from the reservation calendar.
-- The recurring template, other dates and ordinary reservations remain unchanged.
create or replace function public.admin_release_calendar_permanent_slots(
  target_resource_id uuid,
  target_label text,
  target_slots jsonb
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  target_club_id uuid;
  resource_timezone text;
  requested record;
  target_slot_id uuid;
  target_occurrence_id uuid;
  target_occupation_id uuid;
  current_status public.permanent_slot_occurrence_status;
  first_day date;
  released_count integer := 0;
begin
  select resource.club_id, resource.timezone
  into target_club_id, resource_timezone
  from public.reservable_resources resource
  where resource.id = target_resource_id and resource.is_active;

  if auth.uid() is null or target_club_id is null
    or not coalesce(public.has_club_permission(target_club_id, 'reservations.manage'), false) then
    raise exception 'Accès refusé' using errcode = '42501';
  end if;

  if jsonb_typeof(target_slots) is distinct from 'array'
    or nullif(btrim(target_label), '') is null then
    raise exception 'Sélection de créneaux invalide' using errcode = '22023';
  end if;
  if jsonb_array_length(target_slots) not between 1 and 96 then
    raise exception 'Sélection de créneaux invalide' using errcode = '22023';
  end if;

  if (
    select count(distinct row(r.starts_at, r.ends_at))
    from jsonb_to_recordset(target_slots) as r(starts_at timestamptz, ends_at timestamptz)
  ) <> jsonb_array_length(target_slots) then
    raise exception 'Sélection de créneaux en double' using errcode = '22023';
  end if;

  -- A batch is an explicit selection on one resource, one label, one local date.
  -- Any stale or invalid entry aborts the entire action, including notifications.
  for requested in
    select r.starts_at, r.ends_at
    from jsonb_to_recordset(target_slots) as r(starts_at timestamptz, ends_at timestamptz)
    order by r.starts_at, r.ends_at
  loop
    if requested.starts_at is null or requested.ends_at is null
      or requested.ends_at <= requested.starts_at then
      raise exception 'Sélection de créneaux invalide' using errcode = '22023';
    end if;
    if requested.starts_at <= clock_timestamp() then
      raise exception 'Ce créneau a déjà commencé' using errcode = 'P0001';
    end if;

    first_day := coalesce(first_day, (requested.starts_at at time zone resource_timezone)::date);
    if (requested.starts_at at time zone resource_timezone)::date <> first_day then
      raise exception 'Sélectionnez uniquement les créneaux d’une même date' using errcode = '22023';
    end if;

    -- Lock the weekly template first, as the existing update/deactivate routines do.
    select slot.id
    into target_slot_id
    from public.permanent_slots slot
    join public.permanent_slot_occurrences occurrence on occurrence.permanent_slot_id = slot.id
    join public.calendar_occupations occupation on occupation.id = occurrence.occupation_id
    where slot.club_id = target_club_id and slot.resource_id = target_resource_id
      and slot.is_active and slot.label = target_label
      and occurrence.status in ('scheduled', 'confirmed')
      and occupation.resource_id = target_resource_id and occupation.cancelled_at is null
      and occupation.starts_at = requested.starts_at and occupation.ends_at = requested.ends_at
    for update of slot;

    if target_slot_id is null then
      raise exception 'Ce créneau permanent n’est plus disponible. Actualisez le calendrier.'
        using errcode = 'P0001';
    end if;

    -- Revalidate the exact occurrence once the lock has been acquired; do not
    -- release a replacement occupation from a stale calendar.
    select occurrence.id, occupation.id, occurrence.status
    into target_occurrence_id, target_occupation_id, current_status
    from public.permanent_slots slot
    join public.permanent_slot_occurrences occurrence on occurrence.permanent_slot_id = slot.id
    join public.calendar_occupations occupation on occupation.id = occurrence.occupation_id
    where slot.id = target_slot_id and slot.club_id = target_club_id
      and slot.resource_id = target_resource_id and slot.is_active and slot.label = target_label
      and occurrence.status in ('scheduled', 'confirmed')
      and occupation.resource_id = target_resource_id and occupation.cancelled_at is null
      and occupation.starts_at = requested.starts_at and occupation.ends_at = requested.ends_at;

    if target_occurrence_id is null then
      raise exception 'Ce créneau permanent n’est plus disponible. Actualisez le calendrier.'
        using errcode = 'P0001';
    end if;
    if requested.starts_at <= clock_timestamp() then
      raise exception 'Ce créneau a déjà commencé' using errcode = 'P0001';
    end if;

    -- Same status and calendar semantics as the holder's release. Do not
    -- apply the holder's management window to an authorized administrator.
    update public.calendar_occupations
    set cancelled_at = now(), updated_at = now(), updated_by = auth.uid()
    where id = target_occupation_id;

    update public.permanent_slot_occurrences
    set status = 'released', released_at = now(), released_by = auth.uid(), updated_at = now()
    where id = target_occurrence_id;

    insert into public.permanent_slot_audit_log (
      permanent_slot_id, occurrence_id, action, actor_id, previous_status, new_status
    ) values (
      target_slot_id, target_occurrence_id, 'occurrence_released_by_admin',
      auth.uid(), current_status, 'released'
    );
    released_count := released_count + 1;
  end loop;

  return released_count;
end;
$$;
revoke all on function public.admin_release_calendar_permanent_slots(uuid,text,jsonb) from public, anon, authenticated;
grant execute on function public.admin_release_calendar_permanent_slots(uuid,text,jsonb) to authenticated;

CREATE OR REPLACE FUNCTION public.set_my_permanent_slot_occurrence_status(target_occurrence_id uuid, target_status text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  target_slot_id uuid;
  target_occupation_id uuid;
  current_status public.permanent_slot_occurrence_status;
  target_starts_at timestamptz;
  target_ends_at timestamptz;
  target_resource_id uuid;
  management_window_hours integer;
  next_status public.permanent_slot_occurrence_status;
begin
  if target_status not in ('scheduled', 'confirmed', 'released') then
    raise exception 'Action invalide' using errcode = '22023';
  end if;

  next_status := target_status::public.permanent_slot_occurrence_status;

  -- Serialize the manager with administrator release and recurrence edits.
  -- Read the actual occurrence again after acquiring the template lock.
  perform 1
  from public.permanent_slots slot
  join public.permanent_slot_occurrences occurrence
    on occurrence.permanent_slot_id = slot.id
  join public.permanent_slot_managers manager
    on manager.permanent_slot_id = slot.id and manager.profile_id = auth.uid()
  where occurrence.id = target_occurrence_id and slot.is_active
  for update of slot;
  if not found then
    raise exception 'Créneau permanent introuvable ou non autorisé'
      using errcode = '42501';
  end if;

  select
    slot.id,
    occurrence.occupation_id,
    occurrence.status,
    occupation.starts_at,
    occupation.ends_at,
    slot.resource_id,
    slot.management_window_hours
  into
    target_slot_id,
    target_occupation_id,
    current_status,
    target_starts_at,
    target_ends_at,
    target_resource_id,
    management_window_hours
  from public.permanent_slot_occurrences as occurrence
  join public.permanent_slots as slot
    on slot.id = occurrence.permanent_slot_id
   and slot.is_active
  join public.permanent_slot_managers as manager
    on manager.permanent_slot_id = slot.id
   and manager.profile_id = auth.uid()
  join public.calendar_occupations as occupation
    on occupation.id = occurrence.occupation_id
  where occurrence.id = target_occurrence_id;

  if target_slot_id is null then
    raise exception 'Créneau permanent introuvable ou non autorisé'
      using errcode = '42501';
  end if;

  if current_status = 'cancelled'::public.permanent_slot_occurrence_status then
    raise exception 'Ce créneau permanent est annulé' using errcode = 'P0001';
  end if;

  if now() < target_starts_at - make_interval(hours => management_window_hours) then
    raise exception 'La gestion de ce créneau ouvrira % h avant son début',
      management_window_hours using errcode = 'P0001';
  end if;

  if now() >= target_starts_at then
    raise exception 'Ce créneau a déjà commencé' using errcode = 'P0001';
  end if;

  if next_status = 'released'::public.permanent_slot_occurrence_status then
    update public.calendar_occupations
    set cancelled_at = coalesce(cancelled_at, now()),
        updated_at = now(),
        updated_by = auth.uid()
    where id = target_occupation_id;

    update public.permanent_slot_occurrences
    set status = 'released',
        released_at = now(),
        released_by = auth.uid(),
        updated_at = now()
    where id = target_occurrence_id;
  else
    if current_status = 'released'::public.permanent_slot_occurrence_status then
      if exists (
        select 1
        from public.calendar_occupations as other_occupation
        where other_occupation.resource_id = target_resource_id
          and other_occupation.id <> target_occupation_id
          and other_occupation.cancelled_at is null
          and tstzrange(other_occupation.starts_at, other_occupation.ends_at, '[)')
            && tstzrange(target_starts_at, target_ends_at, '[)')
      ) then
        raise exception 'Ce créneau a déjà été repris par un autre utilisateur'
          using errcode = '23P01';
      end if;

      begin
        update public.calendar_occupations
        set cancelled_at = null,
            updated_at = now(),
            updated_by = auth.uid()
        where id = target_occupation_id;
      exception
        when exclusion_violation then
          raise exception 'Ce créneau a déjà été repris par un autre utilisateur'
            using errcode = '23P01';
      end;
    end if;

    update public.permanent_slot_occurrences
    set status = next_status,
        confirmed_at = case
          when next_status = 'confirmed' then now()
          else null
        end,
        confirmed_by = case
          when next_status = 'confirmed' then auth.uid()
          else null
        end,
        released_at = null,
        released_by = null,
        updated_at = now()
    where id = target_occurrence_id;
  end if;

  insert into public.permanent_slot_audit_log (
    permanent_slot_id,
    occurrence_id,
    action,
    actor_id,
    previous_status,
    new_status
  ) values (
    target_slot_id,
    target_occurrence_id,
    'occurrence_status_changed',
    auth.uid(),
    current_status,
    next_status
  );
end;
$function$;
