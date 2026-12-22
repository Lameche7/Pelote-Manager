\set ON_ERROR_STOP on
-- Runs after first login in the isolated business database. Existing fixture
-- tables are extended to match relevant columns of the hosted schema.
alter table public.reservations add column guest_name text, add column guest_email text,
 add column customer_type text default 'public', add column created_at timestamptz default now(),
 add column cancelled_at timestamptz, add column cancelled_by uuid, add column cancellation_reason text,
 add column updated_at timestamptz default now(), add column updated_by uuid;
alter table public.profiles add column display_name text;
alter table public.reservable_resources add column name text default 'Synthetic court';
-- Match hosted return enum types for the real RPC definitions.
create type public.payment_status as enum ('pending','paid','failed','refunded');
create type public.reservation_customer_type as enum ('public','licensee');
alter table public.reservations alter column customer_type drop default;
alter table public.reservations alter column customer_type type public.reservation_customer_type using customer_type::public.reservation_customer_type;
alter table public.reservations alter column customer_type set default 'public';
create table public.licence_requests(id uuid primary key,club_id uuid not null references public.clubs(id));
create table public.payments(id uuid primary key,reservation_id uuid references public.reservations(id),licence_request_id uuid references public.licence_requests(id),payer_profile_id uuid,amount_cents integer default 1000,currency text default 'EUR',status public.payment_status default 'pending',provider_checkout_intent_id text,provider_order_id text,provider_payment_id text,failure_reason text,paid_at timestamptz,expires_at timestamptz,created_at timestamptz default now());
create table public.payment_events(id uuid primary key,payment_id uuid references public.payments(id));
create table public.calendar_occupations(id uuid primary key,resource_id uuid references public.reservable_resources(id),reservation_id uuid references public.reservations(id),cancelled_at timestamptz,updated_at timestamptz,updated_by uuid,starts_at timestamptz,ends_at timestamptz);
create table public.calendar_occupation_audit_log(id uuid primary key,occupation_id uuid references public.calendar_occupations(id));
create table public.reservation_audit_log(id uuid primary key default gen_random_uuid(),reservation_id uuid references public.reservations(id),action text,actor_id uuid,previous_data jsonb,new_data jsonb);
create function public.list_available_slots(uuid,date,date)
returns table(starts_at timestamptz,ends_at timestamptz,booking_opens_at timestamptz,status text)
language sql as $stub$ select null::timestamptz,null::timestamptz,null::timestamptz,'available'::text where false $stub$;
CREATE OR REPLACE FUNCTION public.admin_list_available_reservation_slots(target_resource_id uuid, target_date date, excluded_reservation_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(starts_at timestamp with time zone, ends_at timestamp with time zone, booking_opens_at timestamp with time zone)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not public.is_profile_admin() then
    raise exception 'Accès administrateur requis' using errcode = '42501';
  end if;

  return query
  select slot.starts_at, slot.ends_at, slot.booking_opens_at
  from public.list_available_slots(target_resource_id, target_date, target_date) slot
  where (
    slot.status in ('available', 'locked')
    or excluded_reservation_id is not null
  )
  and not exists (
    select 1
    from public.calendar_occupations occupation
    where occupation.resource_id = target_resource_id
      and occupation.cancelled_at is null
      and (excluded_reservation_id is null or occupation.reservation_id is distinct from excluded_reservation_id)
      and occupation.starts_at < slot.ends_at
      and occupation.ends_at > slot.starts_at
  )
  order by slot.starts_at;
end;
$function$;
CREATE OR REPLACE FUNCTION public.admin_list_payments(status_filter payment_status DEFAULT NULL::payment_status, range_start timestamp with time zone DEFAULT NULL::timestamp with time zone, range_end timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS TABLE(id uuid, reservation_id uuid, customer_name text, customer_email text, resource_name text, starts_at timestamp with time zone, amount_cents integer, currency text, status payment_status, provider_checkout_intent_id text, provider_order_id text, provider_payment_id text, failure_reason text, paid_at timestamp with time zone, expires_at timestamp with time zone, created_at timestamp with time zone)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not public.is_profile_admin() then
    raise exception 'Accès administrateur requis' using errcode = '42501';
  end if;

  return query
  select
    payment.id,
    reservation.id,
    coalesce(
      nullif(btrim(payer.display_name), ''),
      reservation.guest_name,
      'Utilisateur'
    ),
    coalesce(payer.email, reservation.guest_email, ''),
    resource.name,
    reservation.starts_at,
    payment.amount_cents,
    payment.currency,
    payment.status,
    payment.provider_checkout_intent_id,
    payment.provider_order_id,
    payment.provider_payment_id,
    payment.failure_reason,
    payment.paid_at,
    payment.expires_at,
    payment.created_at
  from public.payments as payment
  join public.reservations as reservation on reservation.id = payment.reservation_id
  join public.reservable_resources as resource on resource.id = reservation.resource_id
  left join public.profiles as payer
    on payer.id = coalesce(payment.payer_profile_id, reservation.user_id)
  where (status_filter is null or payment.status = status_filter)
    and (range_start is null or payment.created_at >= range_start)
    and (range_end is null or payment.created_at < range_end)
  order by payment.created_at desc;
end;
$function$;
CREATE OR REPLACE FUNCTION public.get_reservation_dashboard(range_start timestamp with time zone, range_end timestamp with time zone)
 RETURNS TABLE(total_reservations bigint, confirmed_reservations bigint, cancelled_reservations bigint, no_show_reservations bigint, licensee_reservations bigint, public_reservations bigint, theoretical_revenue_cents bigint)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not public.is_profile_admin() then
    raise exception 'Accès administrateur requis' using errcode = '42501';
  end if;

  return query
  select
    count(*),
    count(*) filter (where status in ('confirmed', 'completed')),
    count(*) filter (where status = 'cancelled'),
    count(*) filter (where status = 'no_show'),
    count(*) filter (where customer_type = 'licensee'),
    count(*) filter (where customer_type <> 'licensee'),
    coalesce(sum(price_cents) filter (where status not in ('cancelled', 'refused', 'expired')), 0)
  from public.reservations
  where starts_at >= range_start
    and starts_at < range_end;
end;
$function$;
CREATE OR REPLACE FUNCTION public.list_admin_reservations(search_text text DEFAULT NULL::text, status_filter reservation_status DEFAULT NULL::reservation_status, range_start timestamp with time zone DEFAULT NULL::timestamp with time zone, range_end timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS TABLE(id uuid, resource_name text, customer_name text, customer_email text, customer_type reservation_customer_type, status reservation_status, starts_at timestamp with time zone, ends_at timestamp with time zone, price_cents integer, created_at timestamp with time zone)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not public.is_profile_admin() then
    raise exception 'Accès administrateur requis' using errcode = '42501';
  end if;

  return query
  select
    reservation.id,
    resource.name,
    coalesce(profile.display_name, reservation.guest_name, 'Utilisateur'),
    coalesce(profile.email, reservation.guest_email, ''),
    reservation.customer_type,
    reservation.status,
    reservation.starts_at,
    reservation.ends_at,
    reservation.price_cents,
    reservation.created_at
  from public.reservations as reservation
  join public.reservable_resources as resource on resource.id = reservation.resource_id
  left join public.profiles as profile on profile.id = reservation.user_id
  where (status_filter is null or reservation.status = status_filter)
    and (range_start is null or reservation.starts_at >= range_start)
    and (range_end is null or reservation.starts_at < range_end)
    and (
      nullif(btrim(search_text), '') is null
      or coalesce(profile.display_name, reservation.guest_name, '') ilike '%' || btrim(search_text) || '%'
      or coalesce(profile.email, reservation.guest_email, '') ilike '%' || btrim(search_text) || '%'
      or resource.name ilike '%' || btrim(search_text) || '%'
    )
  order by reservation.starts_at desc;
end;
$function$;
CREATE OR REPLACE FUNCTION public.set_reservation_operational_status(target_reservation_id uuid, target_status reservation_status, reason text DEFAULT NULL::text)
 RETURNS reservations
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  actor_id uuid := auth.uid();
  previous_reservation public.reservations;
  updated_reservation public.reservations;
begin
  if not public.is_profile_admin() then
    raise exception 'Accès administrateur requis' using errcode = '42501';
  end if;

  if target_status not in ('confirmed', 'completed', 'cancelled', 'refused', 'expired', 'no_show') then
    raise exception 'Statut opérationnel non autorisé' using errcode = '22023';
  end if;

  select * into previous_reservation
  from public.reservations
  where id = target_reservation_id
  for update;

  if previous_reservation.id is null then
    raise exception 'Réservation introuvable' using errcode = 'P0002';
  end if;

  update public.reservations
  set status = target_status,
      cancelled_at = case when target_status = 'cancelled' then now() else cancelled_at end,
      cancelled_by = case when target_status = 'cancelled' then actor_id else cancelled_by end,
      cancellation_reason = case when target_status = 'cancelled' then nullif(btrim(reason), '') else cancellation_reason end,
      updated_at = now(),
      updated_by = actor_id
  where id = target_reservation_id
  returning * into updated_reservation;

  if target_status in ('cancelled', 'refused', 'expired') then
    update public.calendar_occupations
    set cancelled_at = coalesce(cancelled_at, now()),
        updated_at = now(),
        updated_by = actor_id
    where reservation_id = target_reservation_id;
  end if;

  insert into public.reservation_audit_log (
    reservation_id,
    action,
    actor_id,
    previous_data,
    new_data
  ) values (
    target_reservation_id,
    'status_changed:' || target_status::text,
    actor_id,
    to_jsonb(previous_reservation),
    to_jsonb(updated_reservation) || jsonb_build_object('reason', reason)
  );

  return updated_reservation;
end;
$function$;
-- Recreate the observed six broad policy predicates and owner/public reads.
alter table public.reservations enable row level security;
grant select on public.reservations to authenticated;
alter table public.payments enable row level security;
grant select on public.payments to authenticated;
alter table public.payment_events enable row level security;
grant select on public.payment_events to authenticated;
alter table public.reservation_audit_log enable row level security;
grant select on public.reservation_audit_log to authenticated;
alter table public.calendar_occupations enable row level security;
grant select on public.calendar_occupations to authenticated;
alter table public.calendar_occupation_audit_log enable row level security;
grant select on public.calendar_occupation_audit_log to authenticated;
grant insert,update,delete on public.calendar_occupations to authenticated;
create policy calendar_occupation_audit_admin_read on public.calendar_occupation_audit_log for select to authenticated using(public.is_profile_admin());
create policy calendar_occupations_admin_all on public.calendar_occupations for all to authenticated using(public.is_profile_admin()) with check(public.is_profile_admin());
create policy payment_events_admin_read on public.payment_events for select to authenticated using(public.is_profile_admin());
create policy payments_admin_read on public.payments for select to authenticated using(public.is_profile_admin());
create policy reservation_audit_admin_read on public.reservation_audit_log for select to authenticated using(public.is_profile_admin());
create policy reservations_admin_read on public.reservations for select to authenticated using(public.is_profile_admin());
create policy reservations_owner_read on public.reservations for select to authenticated using(user_id=auth.uid());
create policy payments_owner_read on public.payments for select to authenticated using(payer_profile_id=auth.uid());
create policy calendar_occupations_public_read on public.calendar_occupations for select to authenticated using(cancelled_at is null);
\ir ../../supabase/onboarding/11_business_shared_scoped_admin.draft.sql
\ir ../../supabase/onboarding/11_business_shared_scoped_admin.draft.sql
begin;
-- Two club administrators, two distinct facilities, no shared ownership.
update pilotoki_private.club_module_profiles set modules=modules||'{"reservations":true,"payments":true}' where club_id=(select id from public.clubs where slug='new-club');
insert into public.reservable_resources(id,club_id) values
 ('10000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000001'),
 ('10000000-0000-0000-0000-000000000002',(select id from public.clubs where slug='new-club'));
insert into public.reservations(id,resource_id,starts_at,ends_at,status,price_cents) values
 ('20000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001',now(),now()+interval '1 hour','confirmed',1000),
 ('20000000-0000-0000-0000-000000000002','10000000-0000-0000-0000-000000000002',now(),now()+interval '1 hour','confirmed',2000);
insert into public.payments(id,reservation_id) values
 ('30000000-0000-0000-0000-000000000001','20000000-0000-0000-0000-000000000001'),
 ('30000000-0000-0000-0000-000000000002','20000000-0000-0000-0000-000000000002');
insert into public.payment_events values
 ('40000000-0000-0000-0000-000000000001','30000000-0000-0000-0000-000000000001'),
 ('40000000-0000-0000-0000-000000000002','30000000-0000-0000-0000-000000000002');
insert into public.reservation_audit_log(reservation_id) select id from public.reservations;
insert into public.calendar_occupations(id,resource_id,cancelled_at) values
 ('50000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001',now()),
 ('50000000-0000-0000-0000-000000000002','10000000-0000-0000-0000-000000000002',now());
insert into public.calendar_occupation_audit_log values
 ('60000000-0000-0000-0000-000000000001','50000000-0000-0000-0000-000000000001'),
 ('60000000-0000-0000-0000-000000000002','50000000-0000-0000-0000-000000000002');
set constraints all immediate;
set local role authenticated;
do $test$
declare
 i integer; own_id uuid; foreign_id uuid; own_occ uuid; foreign_resource uuid; affected integer;
begin
 for i in 1..2 loop
   perform set_config('request.jwt.claim.sub',case when i=1 then '00000000-0000-0000-0000-000000000011' else '00000000-0000-0000-0000-000000000012' end,true);
   own_id:=('20000000-0000-0000-0000-00000000000'||i)::uuid;
   foreign_id:=('20000000-0000-0000-0000-00000000000'||(3-i))::uuid;
   own_occ:=('50000000-0000-0000-0000-00000000000'||i)::uuid;
   foreign_resource:=('10000000-0000-0000-0000-00000000000'||(3-i))::uuid;
   if (select count(*) from public.reservations)<>1 or not exists(select 1 from public.reservations where id=own_id)
     or (select count(*) from public.payments)<>1
     or (select count(*) from public.payment_events)<>1
     or (select count(*) from public.reservation_audit_log)<>1
     or (select count(*) from public.calendar_occupations)<>1
     or (select count(*) from public.calendar_occupation_audit_log)<>1 then
       raise exception 'Direct RLS cross-club access or lost local access: %',i;
   end if;
   if (select count(*) from public.list_admin_reservations())<>1
     or (select count(*) from public.admin_list_payments())<>1
     or (select total_reservations from public.get_reservation_dashboard(now()-interval '1 day',now()+interval '1 day'))<>1 then
       raise exception 'Global RPC cross-club access: %',i;
   end if;
   begin perform public.set_reservation_operational_status(foreign_id,'cancelled'); raise exception 'Foreign reservation modified'; exception when no_data_found then null; end;
   begin perform public.admin_list_available_reservation_slots(foreign_resource,current_date,null); raise exception 'Foreign admin slots exposed'; exception when insufficient_privilege then null; end;
   begin update public.calendar_occupations set resource_id=foreign_resource where id=own_occ; raise exception 'Cross-club calendar transfer allowed'; exception when insufficient_privilege then null; end;
   update public.calendar_occupations set cancelled_at=now() where id=own_occ;
   get diagnostics affected=row_count;
   if affected<>1 then raise exception 'Local calendar update refused'; end if;
 end loop;
end
$test$;
reset role;
rollback;
