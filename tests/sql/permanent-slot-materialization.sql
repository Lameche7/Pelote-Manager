\set ON_ERROR_STOP on
-- Isolated PostgreSQL fixture; no real user, club or reservation data.
create extension btree_gist;
create role anon;
create role authenticated;
create schema auth;
create function auth.uid() returns uuid language sql stable as $$
  select nullif(current_setting('test.user_id', true), '')::uuid
$$;
create table public.clubs (id uuid primary key);
create table public.profiles (
  id uuid primary key,
  display_name text, first_name text, last_name text, email text
);
create table public.reservable_resources (
  id uuid primary key, club_id uuid not null references public.clubs(id),
  name text not null, timezone text not null, is_active boolean not null default true
);
create table public.club_reservation_settings (
  club_id uuid primary key references public.clubs(id), default_duration_minutes integer not null
);
create type public.occupation_type as enum ('reservation', 'private_use');
create table public.calendar_occupations (
  id uuid primary key default gen_random_uuid(),
  resource_id uuid not null references public.reservable_resources(id),
  occupation_type public.occupation_type not null,
  title text not null, starts_at timestamptz not null, ends_at timestamptz not null,
  cancelled_at timestamptz, created_by uuid references public.profiles(id),
  updated_by uuid references public.profiles(id), updated_at timestamptz default now(),
  exclude using gist (resource_id with =, tstzrange(starts_at, ends_at, '[)') with &&)
    where (cancelled_at is null)
);
create function public.admin_current_club_id() returns uuid language sql stable as $$
  select nullif(current_setting('test.club_id', true), '')::uuid
$$;
create function public.has_club_permission(target uuid, permission text) returns boolean language sql stable as $$
  select target = '00000000-0000-0000-0000-000000000001'::uuid
    and auth.uid() = '00000000-0000-0000-0000-000000000011'::uuid
    and permission = 'reservations.manage'
$$;
\ir ../../supabase/migrations/20260912200600_add_permanent_slot_model.sql
alter table public.permanent_slots drop constraint permanent_slots_period_limited;
\ir ../../supabase/migrations/20261213083000_fix_permanent_slot_materialization.sql
insert into public.clubs values ('00000000-0000-0000-0000-000000000001'), ('00000000-0000-0000-0000-000000000002');
insert into public.profiles(id, display_name) values ('00000000-0000-0000-0000-000000000011', 'Admin');
insert into public.reservable_resources(id,club_id,name,timezone) values
 ('00000000-0000-0000-0000-000000000021','00000000-0000-0000-0000-000000000001','Terrain A','Europe/Paris'),
 ('00000000-0000-0000-0000-000000000022','00000000-0000-0000-0000-000000000002','Terrain B','Europe/Paris');
insert into public.club_reservation_settings values ('00000000-0000-0000-0000-000000000001',60);
select set_config('test.user_id','00000000-0000-0000-0000-000000000011',false);
select set_config('test.club_id','00000000-0000-0000-0000-000000000001',false);

do $test$
declare
  monday date := current_date + (8 - extract(isodow from current_date)::integer);
  terrain uuid := '00000000-0000-0000-0000-000000000021';
  actor uuid := auth.uid();
  slot_id uuid;
  booked_id uuid;
  released_id uuid;
  foreign_slot uuid;
  listed jsonb;
begin
  insert into public.calendar_occupations(resource_id,occupation_type,title,starts_at,ends_at)
  values(terrain,'reservation','Existing booking',(monday+time '18:30') at time zone 'Europe/Paris',(monday+time '19:30') at time zone 'Europe/Paris')
  returning id into booked_id;

  -- A Sunday-only period for a Monday slot must not create an empty template.
  begin
    perform public.admin_create_permanent_slot(terrain,'Invalid',1::smallint,time '18:30',time '19:30',monday-1,monday-1,48,actor);
    raise exception 'expected invalid period rejection';
  exception when invalid_parameter_value then null;
  end;

  slot_id := public.admin_create_permanent_slot(terrain,'Test',1::smallint,time '18:30',time '19:30',monday,monday+14,48,actor);
  if (select count(*) from public.permanent_slot_occurrences where permanent_slot_id=slot_id) <> 2 then
    raise exception 'create should skip exactly one occupied date';
  end if;

  select item into listed from jsonb_array_elements(public.admin_list_permanent_slots()) item where item->>'id'=slot_id::text;
  if listed->'missingDates' <> jsonb_build_array(monday) then
    raise exception 'missing date not shown: %', listed;
  end if;

  -- Release one existing occurrence; updating a period must never reopen it.
  update public.permanent_slot_occurrences set status='released',released_at=now()
    where permanent_slot_id=slot_id and occurrence_date=monday+7 returning occupation_id into released_id;
  update public.calendar_occupations set cancelled_at=now() where id=released_id;

  perform public.admin_update_permanent_slot(slot_id,terrain,'Updated',1::smallint,time '18:30',time '19:30',monday,monday+21,48,actor);
  if (select count(*) from public.permanent_slot_occurrences where permanent_slot_id=slot_id) <> 3 then
    raise exception 'extension should create exactly one new occurrence';
  end if;
  if not exists(select 1 from public.permanent_slot_occurrences o join public.calendar_occupations c on c.id=o.occupation_id where o.occupation_id=released_id and o.status='released' and c.cancelled_at is not null) then
    raise exception 'released date was reactivated';
  end if;
  if not exists(select 1 from public.calendar_occupations where id=booked_id and cancelled_at is null and title='Existing booking') then
    raise exception 'existing booking was changed';
  end if;

  -- A changed time with a conflict must retry the new time, never the old one.
  insert into public.calendar_occupations(resource_id,occupation_type,title,starts_at,ends_at)
  values(terrain,'reservation','New time conflict',(monday+14+time '19:30') at time zone 'Europe/Paris',(monday+14+time '20:30') at time zone 'Europe/Paris');
  perform public.admin_update_permanent_slot(slot_id,terrain,'Moved',1::smallint,time '19:30',time '20:30',monday,monday+21,48,actor);
  if not exists(
    select 1 from public.permanent_slot_occurrences o join public.calendar_occupations c on c.id=o.occupation_id
    where o.permanent_slot_id=slot_id and o.occurrence_date=monday+14 and o.status='cancelled'
      and c.cancelled_at is not null and c.starts_at=(monday+14+time '19:30') at time zone 'Europe/Paris'
  ) then raise exception 'conflicted date lost the requested schedule'; end if;
  perform public.admin_update_permanent_slot(slot_id,terrain,'Moved',1::smallint,time '19:30',time '20:30',monday,monday+21,48,actor);
  if not exists(select 1 from public.permanent_slot_occurrences o where o.permanent_slot_id=slot_id and o.occurrence_date=monday+14 and o.status='cancelled') then
    raise exception 'retry reopened a conflicting date';
  end if;
  update public.calendar_occupations set cancelled_at=now() where title='New time conflict';
  perform public.admin_update_permanent_slot(slot_id,terrain,'Moved',1::smallint,time '19:30',time '20:30',monday,monday+21,48,actor);
  if not exists(
    select 1 from public.permanent_slot_occurrences o join public.calendar_occupations c on c.id=o.occupation_id
    where o.permanent_slot_id=slot_id and o.occurrence_date=monday+14 and o.status='scheduled'
      and c.cancelled_at is null and c.starts_at=(monday+14+time '19:30') at time zone 'Europe/Paris'
  ) then raise exception 'retry did not restore requested schedule'; end if;

  -- A slot in another club cannot be edited or listed.
  insert into public.permanent_slots(club_id,resource_id,label,weekday,starts_at,ends_at,valid_from,valid_until)
  values('00000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000022','Other club',1,time '18:30',time '19:30',monday,monday+14)
  returning id into foreign_slot;
  begin
    perform public.admin_update_permanent_slot(foreign_slot,terrain,'Forbidden',1::smallint,time '18:30',time '19:30',monday,monday+14,48,actor);
    raise exception 'cross-club modification succeeded';
  exception when no_data_found then null;
  end;
  if exists(select 1 from jsonb_array_elements(public.admin_list_permanent_slots()) item where item->>'id'=foreign_slot::text) then
    raise exception 'cross-club slot leaked';
  end if;

  perform set_config('test.user_id','00000000-0000-0000-0000-000000000012',true);
  begin
    perform public.admin_update_permanent_slot(slot_id,terrain,'Forbidden',1::smallint,time '18:30',time '19:30',monday,monday+14,48,actor);
    raise exception 'unauthorized modification succeeded';
  exception when insufficient_privilege then null;
  end;
  raise notice 'Permanent slot regression checks passed';
end $test$;


-- Admin calendar releases use the real occurrence model, not deactivation.
\ir ../../supabase/migrations/20261229120000_admin_calendar_permanent_slot_release.sql

create table public.fixture_release_notices(occurrence_id uuid primary key);
create function public.fixture_release_notice() returns trigger language plpgsql as $$
begin
  if old.status is distinct from new.status and new.status='released' then
    insert into public.fixture_release_notices values(new.id);
  end if;
  return new;
end;
$$;
create trigger fixture_release_notice after update of status on public.permanent_slot_occurrences
for each row execute function public.fixture_release_notice();

insert into public.profiles(id,display_name) values ('00000000-0000-0000-0000-000000000012','Titulaire');
create function public.release_fixture_range(d date, start_time time) returns jsonb language sql stable as $$
  select jsonb_build_object('starts_at',(d+start_time) at time zone 'Europe/Paris',
    'ends_at',(d+start_time+interval '1 hour') at time zone 'Europe/Paris')
$$;

do $test$
declare
  day date := current_date + (8 - extract(isodow from current_date)::integer);
  terrain uuid := '00000000-0000-0000-0000-000000000021';
  terrain_b uuid := '00000000-0000-0000-0000-000000000022';
  actor uuid := '00000000-0000-0000-0000-000000000011';
  holder uuid := '00000000-0000-0000-0000-000000000012';
  first_slot uuid;
  second_slot uuid;
  third_slot uuid;
  first_occurrence uuid;
  first_range jsonb := public.release_fixture_range(day,time '13:30');
  second_range jsonb := public.release_fixture_range(day,time '14:30');
  third_range jsonb := public.release_fixture_range(day,time '15:30');
  other_range jsonb := public.release_fixture_range(day,time '16:30');
  template_before jsonb;
  booked_id uuid;
begin
  perform set_config('test.user_id',actor::text,true);
  first_slot := public.admin_create_permanent_slot(terrain,'École',1::smallint,time '13:30',time '14:30',day,day+14,1,holder);
  second_slot := public.admin_create_permanent_slot(terrain,'École',1::smallint,time '14:30',time '15:30',day,day+14,1,holder);
  third_slot := public.admin_create_permanent_slot(terrain,'École',1::smallint,time '15:30',time '16:30',day,day+14,1,holder);
  select to_jsonb(s) into template_before from public.permanent_slots s where s.id=first_slot;
  select id into first_occurrence from public.permanent_slot_occurrences where permanent_slot_id=first_slot and occurrence_date=day;
  insert into public.calendar_occupations(resource_id,occupation_type,title,starts_at,ends_at)
  values(terrain,'reservation','Ordinary booking',(day+time '16:30') at time zone 'Europe/Paris',(day+time '17:30') at time zone 'Europe/Paris')
  returning id into booked_id;

  -- Manager is not an administrator and cannot bypass the management window.
  perform set_config('test.user_id',holder::text,true);
  begin
    perform public.admin_release_calendar_permanent_slots(terrain,'École',jsonb_build_array(first_range));
    raise exception 'non-admin release succeeded';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.set_my_permanent_slot_occurrence_status(first_occurrence,'released');
    raise exception 'holder window bypassed';
  exception when sqlstate 'P0001' then
    if sqlerrm not like 'La gestion de ce créneau ouvrira%' then raise; end if;
  end;
  perform set_config('test.user_id',actor::text,true);
  begin
    perform public.admin_release_calendar_permanent_slots(terrain_b,'École',jsonb_build_array(first_range));
    raise exception 'cross-club release succeeded';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.admin_release_calendar_permanent_slots(terrain,'École',jsonb_build_array(first_range,first_range));
    raise exception 'double release accepted';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.admin_release_calendar_permanent_slots(terrain,'École',jsonb_build_array(first_range,public.release_fixture_range(day+7,time '13:30')));
    raise exception 'multi-date release accepted';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.admin_release_calendar_permanent_slots(terrain,'École',jsonb_build_array(first_range,other_range));
    raise exception 'ordinary reservation release accepted';
  exception when sqlstate 'P0001' then
    if sqlerrm not like 'Ce créneau permanent n’est plus disponible%' then raise; end if;
  end;
  if exists(select 1 from public.permanent_slot_occurrences where permanent_slot_id in (first_slot,second_slot,third_slot) and status<>'scheduled')
    or exists(select 1 from public.fixture_release_notices) then
    raise exception 'failed batch caused partial release or notification';
  end if;
  begin
    perform public.admin_release_calendar_permanent_slots(terrain,'Wrong label',jsonb_build_array(first_range));
    raise exception 'stale calendar label accepted';
  exception when sqlstate 'P0001' then
    if sqlerrm not like 'Ce créneau permanent n’est plus disponible%' then raise; end if;
  end;

  if public.admin_release_calendar_permanent_slots(terrain,'École',jsonb_build_array(first_range))<>1 then
    raise exception 'single release failed';
  end if;
  if (select to_jsonb(s) from public.permanent_slots s where s.id=first_slot) is distinct from template_before then
    raise exception 'weekly template modified';
  end if;
  if not exists(
    select 1 from public.permanent_slot_occurrences o join public.calendar_occupations c on c.id=o.occupation_id
    where o.id=first_occurrence and o.status='released' and o.released_by=actor and c.cancelled_at is not null
  ) then raise exception 'selected date not released'; end if;
  if not exists(select 1 from public.permanent_slot_occurrences where permanent_slot_id=second_slot and occurrence_date=day and status='scheduled') then
    raise exception 'adjacent reservation unexpectedly released';
  end if;
  if public.admin_release_calendar_permanent_slots(terrain,'École',jsonb_build_array(second_range,third_range))<>2 then
    raise exception 'same-day batch failed';
  end if;
  if (select count(*) from public.fixture_release_notices)<>3
    or (select count(*) from public.permanent_slot_audit_log where action='occurrence_released_by_admin' and actor_id=actor)<>3 then
    raise exception 'audit / release notifications missing or duplicated';
  end if;
  if (select count(*) from public.permanent_slot_occurrences o join public.calendar_occupations c on c.id=o.occupation_id
      where o.permanent_slot_id in (first_slot,second_slot,third_slot) and o.occurrence_date>day
        and o.status='scheduled' and c.cancelled_at is null)<>6 then
    raise exception 'future occurrences changed';
  end if;
  if not exists(select 1 from public.calendar_occupations where id=booked_id and cancelled_at is null) then
    raise exception 'ordinary reservation changed';
  end if;
  insert into public.calendar_occupations(resource_id,occupation_type,title,starts_at,ends_at)
  values(terrain,'reservation','Rebooked',(day+time '13:30') at time zone 'Europe/Paris',(day+time '14:30') at time zone 'Europe/Paris');
  begin
    perform public.admin_release_calendar_permanent_slots(terrain,'École',jsonb_build_array(first_range));
    raise exception 'duplicate stale release accepted';
  exception when sqlstate 'P0001' then
    if sqlerrm not like 'Ce créneau permanent n’est plus disponible%' then raise; end if;
  end;
  if not exists(select 1 from public.calendar_occupations where title='Rebooked' and cancelled_at is null)
    or (select count(*) from public.fixture_release_notices)<>3 then
    raise exception 'rebooked slot or notices altered';
  end if;
  perform public.admin_update_permanent_slot(first_slot,terrain,'École',1::smallint,time '13:30',time '14:30',day,day+21,1,holder);
  if not exists(select 1 from public.permanent_slot_occurrences where id=first_occurrence and status='released') then
    raise exception 'saving weekly template reactivated liberated date';
  end if;
  raise notice 'Calendar permanent occurrence release checks passed';
end $test$;
