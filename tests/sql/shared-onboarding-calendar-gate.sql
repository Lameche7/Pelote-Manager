\set ON_ERROR_STOP on
-- Runs after the scoped administrator fixture; reduced schema, actual
-- reservation swap and closure RPCs, contract doubles for complex paths.
alter table public.calendar_occupations add column occupation_type text default 'reservation',add column title text;
alter table public.reservable_resources add column is_active boolean not null default true;
alter table public.calendar_occupation_audit_log alter column id set default gen_random_uuid(),add column action text,add column actor_id uuid,add column previous_data jsonb,add column new_data jsonb;
create table public.admin_slot_exchange_audit(id uuid primary key default gen_random_uuid(),actor_id uuid,first_occupation_id uuid,second_occupation_id uuid,before_state jsonb,after_state jsonb);
CREATE OR REPLACE FUNCTION public.admin_delete_calendar_block(target_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare actor uuid:=auth.uid(); previous public.calendar_occupations; changed public.calendar_occupations; begin
 if not public.is_profile_admin() then raise exception 'Accès administrateur requis' using errcode='42501'; end if;
 select occupation.* into previous from public.calendar_occupations occupation
 join public.reservable_resources resource on resource.id=occupation.resource_id
 where occupation.id=target_id and occupation.occupation_type='closure' and occupation.cancelled_at is null
 and resource.club_id=public.admin_current_club_id() for update of occupation;
 if previous.id is null then raise exception 'Blocage manuel introuvable' using errcode='P0002'; end if;
 update public.calendar_occupations set cancelled_at=now(),updated_at=now(),updated_by=actor where id=target_id returning * into changed;
 insert into public.calendar_occupation_audit_log(occupation_id,action,actor_id,previous_data,new_data) values(target_id,'cancelled',actor,to_jsonb(previous),to_jsonb(changed));
end $function$;
CREATE OR REPLACE FUNCTION public.admin_exchange_reservation_slots(first_occupation_id uuid, second_occupation_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  a public.calendar_occupations%rowtype;
  b public.calendar_occupations%rowtype;
  ra public.reservations%rowtype;
  rb public.reservations%rowtype;
  previous jsonb;
  exchange_id uuid;
  current_state jsonb;
  actor uuid := auth.uid();
begin
  if actor is null or not public.is_profile_admin() then
    raise exception 'Accès administrateur requis' using errcode = '42501';
  end if;
  if first_occupation_id is null or second_occupation_id is null
    or first_occupation_id = second_occupation_id then
    raise exception 'Sélectionnez deux occupations différentes' using errcode = '22023';
  end if;

  -- Serialise all admin swaps, including concurrent swaps involving different rows.
  perform pg_advisory_xact_lock(719204, 1);
  select * into a from public.calendar_occupations
    where id = first_occupation_id for update;
  select * into b from public.calendar_occupations
    where id = second_occupation_id for update;
  if a.id is null or b.id is null
    or a.cancelled_at is not null or b.cancelled_at is not null
    or a.occupation_type <> 'reservation' or b.occupation_type <> 'reservation'
    or a.reservation_id is null or b.reservation_id is null then
    raise exception 'Seules deux réservations classiques actives sont échangeables dans cette version'
      using errcode = '22023';
  end if;
  if a.starts_at <= now() or b.starts_at <= now()
    or a.ends_at - a.starts_at <> b.ends_at - b.starts_at then
    raise exception 'Créneaux passés ou durées incompatibles' using errcode = '22023';
  end if;
  select * into ra from public.reservations where id = a.reservation_id for update;
  select * into rb from public.reservations where id = b.reservation_id for update;
  if ra.id is null or rb.id is null or ra.status <> 'confirmed' or rb.status <> 'confirmed'
    or ra.championship_match_id is not null or rb.championship_match_id is not null
    or ra.resource_id <> a.resource_id or rb.resource_id <> b.resource_id
    or ra.starts_at <> a.starts_at or rb.starts_at <> b.starts_at
    or ra.ends_at <> a.ends_at or rb.ends_at <> b.ends_at then
    raise exception 'Réservations non confirmées ou désynchronisées' using errcode = '22023';
  end if;
  if not exists (select 1 from public.reservable_resources where id = a.resource_id and is_active)
    or not exists (select 1 from public.reservable_resources where id = b.resource_id and is_active) then
    raise exception 'Terrain inactif' using errcode = '22023';
  end if;
  previous := jsonb_build_object('first', to_jsonb(a), 'second', to_jsonb(b));

  -- Remove only the two occupations from the exclusion constraint temporarily.
  -- Any failure rolls back the entire transaction.
  update public.calendar_occupations
    set cancelled_at = now(), updated_at = now(), updated_by = actor
    where id in (a.id, b.id);
  update public.reservations
    set resource_id = b.resource_id, starts_at = b.starts_at, ends_at = b.ends_at,
        updated_at = now(), updated_by = actor
    where id = ra.id;
  update public.reservations
    set resource_id = a.resource_id, starts_at = a.starts_at, ends_at = a.ends_at,
        updated_at = now(), updated_by = actor
    where id = rb.id;
  update public.calendar_occupations
    set resource_id = b.resource_id, starts_at = b.starts_at, ends_at = b.ends_at,
        cancelled_at = null, updated_at = now(), updated_by = actor
    where id = a.id;
  update public.calendar_occupations
    set resource_id = a.resource_id, starts_at = a.starts_at, ends_at = a.ends_at,
        cancelled_at = null, updated_at = now(), updated_by = actor
    where id = b.id;

  current_state := jsonb_build_object(
    'first', (select to_jsonb(c) from public.calendar_occupations c where c.id = a.id),
    'second', (select to_jsonb(c) from public.calendar_occupations c where c.id = b.id)
  );
  insert into public.admin_slot_exchange_audit
    (actor_id, first_occupation_id, second_occupation_id, before_state, after_state)
    values (actor, a.id, b.id, previous, current_state) returning id into exchange_id;
  insert into public.reservation_audit_log (reservation_id, action, actor_id, previous_data, new_data)
    values (ra.id, 'admin_slot_exchange', actor, to_jsonb(ra),
      (select to_jsonb(r) from public.reservations r where r.id = ra.id)),
           (rb.id, 'admin_slot_exchange', actor, to_jsonb(rb),
      (select to_jsonb(r) from public.reservations r where r.id = rb.id));
  return jsonb_build_object('status', 'exchanged', 'first', a.id, 'second', b.id, 'exchange_id', exchange_id);
exception
  when exclusion_violation then
    raise exception 'Conflit avec une autre occupation : échange annulé' using errcode = '23P01';
end;
$function$;
CREATE OR REPLACE FUNCTION public.admin_list_calendar_blocks()
 RETURNS TABLE(id uuid, resource_id uuid, resource_name text, title text, starts_at timestamp with time zone, ends_at timestamp with time zone)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not public.is_profile_admin() then raise exception 'Accès administrateur requis' using errcode = '42501'; end if;
  return query select occupation.id,occupation.resource_id,resource.name,occupation.title,occupation.starts_at,occupation.ends_at
  from public.calendar_occupations occupation join public.reservable_resources resource on resource.id=occupation.resource_id
  where occupation.occupation_type='closure' and occupation.cancelled_at is null and occupation.ends_at>=now()
    and resource.club_id=public.admin_current_club_id()
  order by occupation.starts_at;
end $function$;
CREATE OR REPLACE FUNCTION public.admin_update_calendar_block(target_id uuid, target_title text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare actor uuid:=auth.uid(); previous public.calendar_occupations; changed public.calendar_occupations; begin
 if not public.is_profile_admin() then raise exception 'Accès administrateur requis' using errcode='42501'; end if;
 if nullif(btrim(target_title),'') is null then raise exception 'Un motif est obligatoire' using errcode='22023'; end if;
 select occupation.* into previous from public.calendar_occupations occupation
 join public.reservable_resources resource on resource.id=occupation.resource_id
 where occupation.id=target_id and occupation.occupation_type='closure' and occupation.cancelled_at is null
 and resource.club_id=public.admin_current_club_id() for update of occupation;
 if previous.id is null then raise exception 'Blocage manuel introuvable' using errcode='P0002'; end if;
 update public.calendar_occupations set title=btrim(target_title),updated_at=now(),updated_by=actor where id=target_id returning * into changed;
 insert into public.calendar_occupation_audit_log(occupation_id,action,actor_id,previous_data,new_data) values(target_id,'updated',actor,to_jsonb(previous),to_jsonb(changed));
end $function$;
create function public.admin_slot_exchange_candidates(uuid,timestamptz,timestamptz) returns text language sql security definer as $double$
 select $anchor$not public.is_profile_admin()
  if range_end <= range_start$anchor$::text;
$double$;
create function public.admin_exchange_calendar_occupations(uuid,uuid) returns text language sql security definer as $double$
 select $anchor$not public.is_profile_admin()
 if a_kind='unsupported' or b_kind='unsupported' then$anchor$::text;
$double$;
create function public.admin_publish_slot_exchange_notifications(uuid) returns text language sql security definer as $double$
 select $anchor$not public.is_profile_admin()
if not exists (select 1 from public.admin_slot_exchange_audit a where a.id = target_exchange_id) then
  for entry in$anchor$::text;
$double$;
\ir ../../supabase/onboarding/12_business_shared_calendar_gate.draft.sql
\ir ../../supabase/onboarding/12_business_shared_calendar_gate.draft.sql
begin;
update pilotoki_private.club_module_profiles set modules=modules||'{"reservations":true}' where club_id=(select id from public.clubs where slug='new-club');
insert into public.reservable_resources(id,club_id) values
 ('11000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000001'),
 ('11000000-0000-0000-0000-000000000002',(select id from public.clubs where slug='new-club'));
insert into public.reservations(id,resource_id,starts_at,ends_at,status)
select ('21000000-0000-0000-0000-00000000000'||i)::uuid,
 ('11000000-0000-0000-0000-00000000000'||case when i<=2 then 1 else 2 end)::uuid,
 now()+i*interval '2 hours',now()+i*interval '2 hours'+interval '1 hour','confirmed'
from generate_series(1,4) i;
insert into public.calendar_occupations(id,resource_id,reservation_id,starts_at,ends_at,occupation_type)
select ('51000000-0000-0000-0000-00000000000'||i)::uuid,resource_id,id,starts_at,ends_at,'reservation'
from generate_series(1,4) i join public.reservations r on r.id=('21000000-0000-0000-0000-00000000000'||i)::uuid;
insert into public.calendar_occupations(id,resource_id,starts_at,ends_at,occupation_type,title) values
 ('52000000-0000-0000-0000-000000000001','11000000-0000-0000-0000-000000000001',now()+interval '1 day',now()+interval '25 hours','closure','Legacy closure'),
 ('52000000-0000-0000-0000-000000000002','11000000-0000-0000-0000-000000000002',now()+interval '1 day',now()+interval '25 hours','closure','New closure');
set constraints all immediate;
set local role authenticated;
do $test$
declare a uuid; b uuid; foreign_id uuid; own_closure uuid; foreign_closure uuid; t timestamptz; i integer;
begin
 for i in 1..2 loop
  perform set_config('request.jwt.claim.sub',case when i=1 then '00000000-0000-0000-0000-000000000011' else '00000000-0000-0000-0000-000000000012' end,true);
  a:=('51000000-0000-0000-0000-00000000000'||(2*i-1))::uuid;
  b:=('51000000-0000-0000-0000-00000000000'||(2*i))::uuid;
  foreign_id:=('51000000-0000-0000-0000-00000000000'||(5-2*i))::uuid;
  own_closure:=('52000000-0000-0000-0000-00000000000'||i)::uuid;
  foreign_closure:=('52000000-0000-0000-0000-00000000000'||(3-i))::uuid;
  begin perform public.admin_exchange_reservation_slots(a,foreign_id); raise exception 'Cross-club swap allowed'; exception when insufficient_privilege then null; end;
  select starts_at into t from public.calendar_occupations where id=b;
  if public.admin_exchange_reservation_slots(a,b)->>'status'<>'exchanged' then raise exception 'Local swap failed'; end if;
  if (select starts_at from public.calendar_occupations where id=a) is distinct from t then raise exception 'Local swap not applied'; end if;
  if (select count(*) from public.admin_list_calendar_blocks())<>1 then raise exception 'Foreign closure listed'; end if;
  begin perform public.admin_update_calendar_block(foreign_closure,'Forbidden'); raise exception 'Foreign closure edited'; exception when no_data_found then null; end;
  perform public.admin_update_calendar_block(own_closure,'Local change');
  if (select title from public.calendar_occupations where id=own_closure)<>'Local change' then raise exception 'Local closure edit failed'; end if;
  perform public.admin_delete_calendar_block(own_closure);
 end loop;
end
$test$;
reset role;
do $test$
begin
 if (select count(*) from public.admin_slot_exchange_audit)<>2
   or (select count(*) from public.calendar_occupations where occupation_type='closure' and cancelled_at is not null)<>2 then raise exception 'Unexpected mutations'; end if;
end
$test$;
rollback;
