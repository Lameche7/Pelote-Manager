-- Preserve existing permissions and exclusion constraint; skip occupied dates, not the whole series.
CREATE OR REPLACE FUNCTION public.admin_create_permanent_slot(target_resource_id uuid, target_label text, target_weekday smallint, target_starts_at time without time zone, target_ends_at time without time zone, target_valid_from date, target_valid_until date, target_management_window_hours integer, target_primary_profile_id uuid, target_manager_profile_ids uuid[] DEFAULT '{}'::uuid[])
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  target_club_id uuid := public.admin_current_club_id();
  resource_timezone text;
  default_duration integer;
  requested_duration integer;
  materialization_from date;
  first_date date;
  v_occurrence_date date;
  occurrence_starts_at timestamptz;
  occurrence_ends_at timestamptz;
  created_slot_id uuid;
  created_occupation_id uuid;
  manager_profile_id uuid;
begin
  if not public.has_club_permission(target_club_id, 'reservations.manage') then
    raise exception 'Accès refusé' using errcode = '42501';
  end if;

  if btrim(coalesce(target_label, '')) = '' then
    raise exception 'Libellé du créneau permanent obligatoire' using errcode = '22023';
  end if;

  if target_weekday is null or target_weekday not between 1 and 7 then
    raise exception 'Jour du créneau permanent invalide' using errcode = '22023';
  end if;

  if target_starts_at is null then
    raise exception 'Heure de début du créneau permanent obligatoire' using errcode = '22023';
  end if;

  if target_ends_at is null then
    raise exception 'Heure de fin du créneau permanent obligatoire' using errcode = '22023';
  end if;

  if target_ends_at <= target_starts_at then
    raise exception 'Heure de fin du créneau permanent doit être après l heure de début' using errcode = '22023';
  end if;

  if target_valid_from is null then
    raise exception 'Date de début du créneau permanent obligatoire' using errcode = '22023';
  end if;

  if target_valid_until is null then
    raise exception 'Date de fin du créneau permanent obligatoire' using errcode = '22023';
  end if;

  if target_valid_until < target_valid_from then
    raise exception 'Date de fin du créneau permanent antérieure à la date de début' using errcode = '22023';
  end if;

  if target_valid_until < current_date then
    raise exception 'Date de fin du créneau permanent déjà passée' using errcode = '22023';
  end if;

  if target_management_window_hours is null
    or target_management_window_hours not between 1 and 168 then
    raise exception 'Délai de gestion du créneau permanent invalide' using errcode = '22023';
  end if;

  select resource.timezone
  into resource_timezone
  from public.reservable_resources as resource
  where resource.id = target_resource_id
    and resource.club_id = target_club_id
    and resource.is_active;

  if resource_timezone is null then
    raise exception 'Terrain invalide' using errcode = '22023';
  end if;

  if not exists (
    select 1 from public.profiles where id = target_primary_profile_id
  ) then
    raise exception 'Le titulaire principal doit posséder un compte PILOTOKI'
      using errcode = '22023';
  end if;

  if exists (
    select 1
    from unnest(coalesce(target_manager_profile_ids, '{}'::uuid[]))
      as requested_manager(profile_id)
    left join public.profiles as profile
      on profile.id = requested_manager.profile_id
    where profile.id is null
  ) then
    raise exception 'Un gestionnaire sélectionné ne possède pas de compte PILOTOKI'
      using errcode = '22023';
  end if;

  select settings.default_duration_minutes
  into default_duration
  from public.club_reservation_settings as settings
  where settings.club_id = target_club_id;

  requested_duration := extract(epoch from (target_ends_at - target_starts_at))::integer / 60;

  if requested_duration <> default_duration then
    raise exception 'Le créneau permanent doit avoir la durée de réservation configurée (% min)',
      default_duration using errcode = '22023';
  end if;

  materialization_from := greatest(target_valid_from, (now() at time zone resource_timezone)::date);
  first_date := materialization_from + (
    (target_weekday::integer - extract(isodow from materialization_from)::integer + 7) % 7
  );
  if (first_date + target_starts_at) at time zone resource_timezone <= now() then
    first_date := first_date + 7;
  end if;
  if first_date > target_valid_until then
    raise exception 'Aucune occurrence future possible pour ce jour et cette période' using errcode = '22023';
  end if;

  insert into public.permanent_slots (
    club_id,
    resource_id,
    label,
    weekday,
    starts_at,
    ends_at,
    valid_from,
    valid_until,
    management_window_hours,
    created_by,
    updated_by
  ) values (
    target_club_id,
    target_resource_id,
    btrim(target_label),
    target_weekday,
    target_starts_at,
    target_ends_at,
    target_valid_from,
    target_valid_until,
    target_management_window_hours,
    auth.uid(),
    auth.uid()
  ) returning id into created_slot_id;

  insert into public.permanent_slot_managers (
    permanent_slot_id,
    profile_id,
    is_primary
  ) values (
    created_slot_id,
    target_primary_profile_id,
    true
  );

  for manager_profile_id in
    select distinct requested_manager.profile_id
    from unnest(coalesce(target_manager_profile_ids, '{}'::uuid[]))
      as requested_manager(profile_id)
    where requested_manager.profile_id <> target_primary_profile_id
  loop
    insert into public.permanent_slot_managers (
      permanent_slot_id,
      profile_id,
      is_primary
    ) values (
      created_slot_id,
      manager_profile_id,
      false
    );
  end loop;

  v_occurrence_date := first_date;

  while v_occurrence_date <= target_valid_until loop
    occurrence_starts_at := (v_occurrence_date + target_starts_at) at time zone resource_timezone;
    occurrence_ends_at := (v_occurrence_date + target_ends_at) at time zone resource_timezone;

    if occurrence_starts_at > now() then
      begin
        insert into public.calendar_occupations (
          resource_id,
          occupation_type,
          title,
          starts_at,
          ends_at,
          created_by,
          updated_by
        ) values (
          target_resource_id,
          'private_use'::public.occupation_type,
          'Créneau permanent · ' || btrim(target_label),
          occurrence_starts_at,
          occurrence_ends_at,
          auth.uid(),
          auth.uid()
        ) returning id into created_occupation_id;
      exception
        when exclusion_violation then
          -- A reservation or other occupation already owns this date.
          v_occurrence_date := v_occurrence_date + 7;
          continue;
      end;

      insert into public.permanent_slot_occurrences (
        permanent_slot_id,
        occurrence_date,
        occupation_id
      ) values (
        created_slot_id,
        v_occurrence_date,
        created_occupation_id
      );
    end if;

    v_occurrence_date := v_occurrence_date + 7;
  end loop;

  insert into public.permanent_slot_audit_log (
    permanent_slot_id,
    action,
    actor_id
  ) values (
    created_slot_id,
    'slot_created',
    auth.uid()
  );

  return created_slot_id;
end;
$function$;

CREATE OR REPLACE FUNCTION public.admin_update_permanent_slot(target_permanent_slot_id uuid, target_resource_id uuid, target_label text, target_weekday smallint, target_starts_at time without time zone, target_ends_at time without time zone, target_valid_from date, target_valid_until date, target_management_window_hours integer, target_primary_profile_id uuid, target_manager_profile_ids uuid[] DEFAULT '{}'::uuid[])
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  target_club_id uuid := public.admin_current_club_id();
  current_slot public.permanent_slots%rowtype;
  resource_timezone text;
  default_duration integer;
  requested_duration integer;
  shape_changed boolean;
  materialization_from date;
  first_date date;
  v_occurrence_date date;
  occurrence_starts_at timestamptz;
  occurrence_ends_at timestamptz;
  existing_occurrence_id uuid;
  existing_occupation_id uuid;
  existing_status public.permanent_slot_occurrence_status;
  existing_occupation_ends_at timestamptz;
  created_occupation_id uuid;
  manager_profile_id uuid;
begin
  if not public.has_club_permission(target_club_id, 'reservations.manage') then
    raise exception 'Accès refusé' using errcode = '42501';
  end if;

  select slot.*
  into current_slot
  from public.permanent_slots as slot
  where slot.id = target_permanent_slot_id
    and slot.club_id = target_club_id
  for update;

  if current_slot.id is null then
    raise exception 'Créneau permanent introuvable' using errcode = 'P0002';
  end if;

  if btrim(coalesce(target_label, '')) = '' then
    raise exception 'Libellé du créneau permanent obligatoire' using errcode = '22023';
  end if;

  if target_weekday is null or target_weekday not between 1 and 7 then
    raise exception 'Jour du créneau permanent invalide' using errcode = '22023';
  end if;

  if target_starts_at is null then
    raise exception 'Heure de début du créneau permanent obligatoire' using errcode = '22023';
  end if;

  if target_ends_at is null then
    raise exception 'Heure de fin du créneau permanent obligatoire' using errcode = '22023';
  end if;

  if target_ends_at <= target_starts_at then
    raise exception 'Heure de fin du créneau permanent doit être après l heure de début' using errcode = '22023';
  end if;

  if target_valid_from is null then
    raise exception 'Date de début du créneau permanent obligatoire' using errcode = '22023';
  end if;

  if target_valid_until is null then
    raise exception 'Date de fin du créneau permanent obligatoire' using errcode = '22023';
  end if;

  if target_valid_until < target_valid_from then
    raise exception 'Date de fin du créneau permanent antérieure à la date de début' using errcode = '22023';
  end if;

  if target_valid_until < current_date then
    raise exception 'Date de fin du créneau permanent déjà passée' using errcode = '22023';
  end if;

  if target_management_window_hours is null
    or target_management_window_hours not between 1 and 168 then
    raise exception 'Délai de gestion du créneau permanent invalide' using errcode = '22023';
  end if;

  select resource.timezone
  into resource_timezone
  from public.reservable_resources as resource
  where resource.id = target_resource_id
    and resource.club_id = target_club_id
    and resource.is_active;

  if resource_timezone is null then
    raise exception 'Terrain invalide' using errcode = '22023';
  end if;

  if not exists (
    select 1 from public.profiles where id = target_primary_profile_id
  ) then
    raise exception 'Le titulaire principal doit posséder un compte PILOTOKI'
      using errcode = '22023';
  end if;

  if exists (
    select 1
    from unnest(coalesce(target_manager_profile_ids, '{}'::uuid[]))
      as requested_manager(profile_id)
    left join public.profiles as profile
      on profile.id = requested_manager.profile_id
    where profile.id is null
  ) then
    raise exception 'Un gestionnaire sélectionné ne possède pas de compte PILOTOKI'
      using errcode = '22023';
  end if;

  select settings.default_duration_minutes
  into default_duration
  from public.club_reservation_settings as settings
  where settings.club_id = target_club_id;

  requested_duration := extract(epoch from (target_ends_at - target_starts_at))::integer / 60;

  if requested_duration <> default_duration then
    raise exception 'Le créneau permanent doit avoir la durée de réservation configurée (% min)',
      default_duration using errcode = '22023';
  end if;

  shape_changed := current_slot.resource_id <> target_resource_id
    or current_slot.weekday <> target_weekday
    or current_slot.starts_at <> target_starts_at
    or current_slot.ends_at <> target_ends_at;

  if current_slot.is_active then
    materialization_from := greatest(target_valid_from, (now() at time zone resource_timezone)::date);
    first_date := materialization_from + (
      (target_weekday::integer - extract(isodow from materialization_from)::integer + 7) % 7
    );
    if (first_date + target_starts_at) at time zone resource_timezone <= now() then
      first_date := first_date + 7;
    end if;
    if first_date > target_valid_until then
      raise exception 'Aucune occurrence future possible pour ce jour et cette période' using errcode = '22023';
    end if;
  end if;

  update public.permanent_slots
  set resource_id = target_resource_id,
      label = btrim(target_label),
      weekday = target_weekday,
      starts_at = target_starts_at,
      ends_at = target_ends_at,
      valid_from = target_valid_from,
      valid_until = target_valid_until,
      management_window_hours = target_management_window_hours,
      updated_at = now(),
      updated_by = auth.uid()
  where id = target_permanent_slot_id;

  delete from public.permanent_slot_managers
  where permanent_slot_id = target_permanent_slot_id;

  insert into public.permanent_slot_managers (
    permanent_slot_id,
    profile_id,
    is_primary
  ) values (
    target_permanent_slot_id,
    target_primary_profile_id,
    true
  );

  for manager_profile_id in
    select distinct requested_manager.profile_id
    from unnest(coalesce(target_manager_profile_ids, '{}'::uuid[]))
      as requested_manager(profile_id)
    where requested_manager.profile_id <> target_primary_profile_id
  loop
    insert into public.permanent_slot_managers (
      permanent_slot_id,
      profile_id,
      is_primary
    ) values (
      target_permanent_slot_id,
      manager_profile_id,
      false
    );
  end loop;

  if current_slot.is_active then
    if shape_changed then
      update public.calendar_occupations as occupation
      set cancelled_at = coalesce(occupation.cancelled_at, now()),
          updated_at = now(),
          updated_by = auth.uid()
      from public.permanent_slot_occurrences as occurrence
      where occurrence.permanent_slot_id = target_permanent_slot_id
        and occurrence.occupation_id = occupation.id
        and occupation.starts_at > now();
    end if;

    v_occurrence_date := first_date;

    while v_occurrence_date <= target_valid_until loop
      occurrence_starts_at := (v_occurrence_date + target_starts_at) at time zone resource_timezone;
      occurrence_ends_at := (v_occurrence_date + target_ends_at) at time zone resource_timezone;

      if occurrence_starts_at > now() then
        existing_occurrence_id := null;
        existing_occupation_id := null;
        existing_status := null;
        existing_occupation_ends_at := null;

        select
          occurrence.id,
          occurrence.occupation_id,
          occurrence.status,
          occupation.ends_at
        into
          existing_occurrence_id,
          existing_occupation_id,
          existing_status,
          existing_occupation_ends_at
        from public.permanent_slot_occurrences as occurrence
        join public.calendar_occupations as occupation
          on occupation.id = occurrence.occupation_id
        where occurrence.permanent_slot_id = target_permanent_slot_id
          and occurrence.occurrence_date = v_occurrence_date;

        if existing_occurrence_id is not null then
          if shape_changed and existing_occupation_ends_at <= now() then
            raise exception 'Impossible de modifier le créneau permanent : occurrence du jour déjà commencée'
              using errcode = 'P0001';
          end if;

          if existing_status = 'released'::public.permanent_slot_occurrence_status then
            -- Preserve the release even if the weekly template changes.
            update public.calendar_occupations
            set resource_id = target_resource_id,
                title = 'Créneau permanent · ' || btrim(target_label),
                starts_at = occurrence_starts_at,
                ends_at = occurrence_ends_at,
                cancelled_at = coalesce(cancelled_at, now()),
                updated_at = now(),
                updated_by = auth.uid()
            where id = existing_occupation_id;
            v_occurrence_date := v_occurrence_date + 7;
            continue;
          end if;

          if shape_changed then
            begin
              update public.calendar_occupations
              set resource_id = target_resource_id,
                  title = 'Créneau permanent · ' || btrim(target_label),
                  starts_at = occurrence_starts_at,
                  ends_at = occurrence_ends_at,
                  cancelled_at = null,
                  updated_at = now(),
                  updated_by = auth.uid()
              where id = existing_occupation_id;
            exception
              when exclusion_violation then
                -- Keep the requested schedule on the cancelled occupation.
                -- A later save must retry this schedule, not the old one.
                update public.calendar_occupations
                set resource_id = target_resource_id,
                    title = 'Créneau permanent · ' || btrim(target_label),
                    starts_at = occurrence_starts_at,
                    ends_at = occurrence_ends_at,
                    cancelled_at = coalesce(cancelled_at, now()),
                    updated_at = now(),
                    updated_by = auth.uid()
                where id = existing_occupation_id;

                update public.permanent_slot_occurrences
                set status = 'cancelled', confirmed_at = null, confirmed_by = null,
                    released_at = null, released_by = null, updated_at = now()
                where id = existing_occurrence_id;
                v_occurrence_date := v_occurrence_date + 7;
                continue;
            end;

            update public.permanent_slot_occurrences
            set status = 'scheduled',
                confirmed_at = null,
                confirmed_by = null,
                released_at = null,
                released_by = null,
                updated_at = now()
            where id = existing_occurrence_id;
          else
            update public.calendar_occupations
            set title = 'Créneau permanent · ' || btrim(target_label),
                updated_at = now(),
                updated_by = auth.uid()
            where id = existing_occupation_id;

            if existing_status = 'cancelled'::public.permanent_slot_occurrence_status then
              begin
                update public.calendar_occupations
                set resource_id = target_resource_id,
                    starts_at = occurrence_starts_at,
                    ends_at = occurrence_ends_at,
                    cancelled_at = null,
                    updated_at = now(),
                    updated_by = auth.uid()
                where id = existing_occupation_id;
              exception
                when exclusion_violation then
                  v_occurrence_date := v_occurrence_date + 7;
                  continue;
              end;

              update public.permanent_slot_occurrences
              set status = 'scheduled',
                  confirmed_at = null,
                  confirmed_by = null,
                  released_at = null,
                  released_by = null,
                  updated_at = now()
              where id = existing_occurrence_id;
            end if;
          end if;
        else
          begin
            insert into public.calendar_occupations (
              resource_id,
              occupation_type,
              title,
              starts_at,
              ends_at,
              created_by,
              updated_by
            ) values (
              target_resource_id,
              'private_use'::public.occupation_type,
              'Créneau permanent · ' || btrim(target_label),
              occurrence_starts_at,
              occurrence_ends_at,
              auth.uid(),
              auth.uid()
            ) returning id into created_occupation_id;
          exception
            when exclusion_violation then
              v_occurrence_date := v_occurrence_date + 7;
              continue;
          end;

          insert into public.permanent_slot_occurrences (
            permanent_slot_id,
            occurrence_date,
            occupation_id
          ) values (
            target_permanent_slot_id,
            v_occurrence_date,
            created_occupation_id
          );
        end if;
      end if;

      v_occurrence_date := v_occurrence_date + 7;
    end loop;

    update public.calendar_occupations as occupation
    set cancelled_at = coalesce(occupation.cancelled_at, now()),
        updated_at = now(),
        updated_by = auth.uid()
    from public.permanent_slot_occurrences as occurrence
    where occurrence.permanent_slot_id = target_permanent_slot_id
      and occurrence.occupation_id = occupation.id
      and occupation.starts_at > now()
      and (
        occurrence.occurrence_date < target_valid_from
        or occurrence.occurrence_date > target_valid_until
        or extract(isodow from occurrence.occurrence_date)::integer <> target_weekday
      );

    update public.permanent_slot_occurrences as occurrence
    set status = 'cancelled',
        confirmed_at = null,
        confirmed_by = null,
        released_at = null,
        released_by = null,
        updated_at = now()
    from public.calendar_occupations as occupation
    where occurrence.permanent_slot_id = target_permanent_slot_id
      and occurrence.occupation_id = occupation.id
      and occupation.starts_at > now()
      and (
        occurrence.occurrence_date < target_valid_from
        or occurrence.occurrence_date > target_valid_until
        or extract(isodow from occurrence.occurrence_date)::integer <> target_weekday
      );
  end if;

  insert into public.permanent_slot_audit_log (
    permanent_slot_id,
    action,
    actor_id
  ) values (
    target_permanent_slot_id,
    'slot_updated',
    auth.uid()
  );
end;
$function$;

CREATE OR REPLACE FUNCTION public.admin_list_permanent_slots()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  target_club_id uuid := public.admin_current_club_id();
  result jsonb;
begin
  if not public.has_club_permission(target_club_id, 'reservations.manage') then
    raise exception 'Accès refusé' using errcode = '42501';
  end if;

  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'id', slot.id,
        'label', slot.label,
        'resourceId', slot.resource_id,
        'resourceName', resource.name,
        'weekday', slot.weekday,
        'startsAt', to_char(slot.starts_at, 'HH24:MI'),
        'endsAt', to_char(slot.ends_at, 'HH24:MI'),
        'validFrom', slot.valid_from,
        'validUntil', slot.valid_until,
        'managementWindowHours', slot.management_window_hours,
        'isActive', slot.is_active,
        'missingDates', case when slot.is_active then coalesce((
          select jsonb_agg(day.value::date order by day.value)
          from generate_series(
            greatest(slot.valid_from, (now() at time zone resource.timezone)::date)::timestamp,
            slot.valid_until::timestamp, interval '1 day'
          ) as day(value)
          where extract(isodow from day.value)::integer = slot.weekday
            and (day.value::date + slot.starts_at) at time zone resource.timezone > now()
            and not exists (
              select 1
              from public.permanent_slot_occurrences as occurrence
              join public.calendar_occupations as occupation on occupation.id = occurrence.occupation_id
              where occurrence.permanent_slot_id = slot.id
                and occurrence.occurrence_date = day.value::date
                and (occurrence.status = 'released' or
                     (occurrence.status in ('scheduled', 'confirmed') and occupation.cancelled_at is null))
            )
        ), '[]'::jsonb) else '[]'::jsonb end,
        'managers', coalesce((
          select jsonb_agg(
            jsonb_build_object(
              'profileId', manager.profile_id,
              'displayName', coalesce(
                nullif(btrim(profile.display_name), ''),
                nullif(btrim(concat_ws(' ', profile.first_name, profile.last_name)), ''),
                profile.email
              ),
              'isPrimary', manager.is_primary
            )
            order by manager.is_primary desc, profile.display_name, profile.email
          )
          from public.permanent_slot_managers as manager
          join public.profiles as profile on profile.id = manager.profile_id
          where manager.permanent_slot_id = slot.id
        ), '[]'::jsonb)
      )
      order by slot.is_active desc, slot.weekday, slot.starts_at, slot.label
    ),
    '[]'::jsonb
  )
  into result
  from public.permanent_slots as slot
  join public.reservable_resources as resource on resource.id = slot.resource_id
  where slot.club_id = target_club_id;

  return result;
end;
$function$
