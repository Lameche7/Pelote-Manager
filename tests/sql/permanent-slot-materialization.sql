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
