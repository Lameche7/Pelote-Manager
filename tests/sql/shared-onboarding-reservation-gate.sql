\set ON_ERROR_STOP on
-- Run only in the disposable onboarding CI database. This uses the real
-- constraint trigger with a reduced reservation table and contract doubles
-- for the four entrance RPCs; it is not the full payments/calendar engine.
create table public.reservable_resources(id uuid primary key, club_id uuid not null references public.clubs(id));
create type public.reservation_status as enum ('draft','pending','confirmed','completed','cancelled','refused','expired','no_show');
create table public.reservations(
  id uuid primary key default gen_random_uuid(),
  resource_id uuid not null references public.reservable_resources(id),
  user_id uuid,
  starts_at timestamptz not null, ends_at timestamptz not null,
  status public.reservation_status not null,
  championship_match_id uuid,
  price_cents integer default 0
);
create function public.create_reservation(target_resource_id uuid,target_starts_at timestamptz,guest_name text,guest_email text,guest_phone text)
returns boolean language plpgsql security definer set search_path='' as $double$
begin
  return true;
end;
$double$;
revoke all on function public.create_reservation(uuid,timestamptz,text,text,text) from public,anon;
grant execute on function public.create_reservation(uuid,timestamptz,text,text,text) to authenticated;
create function public.reserve_for_payment(target_resource_id uuid,target_starts_at timestamptz,guest_name text,guest_email text,guest_phone text)
returns boolean language plpgsql security definer set search_path='' as $double$
begin
  return true;
end;
$double$;
revoke all on function public.reserve_for_payment(uuid,timestamptz,text,text,text) from public,anon;
grant execute on function public.reserve_for_payment(uuid,timestamptz,text,text,text) to authenticated;
create function public.admin_create_reservation_for_user(target_user_id uuid,target_resource_id uuid,target_starts_at timestamptz)
returns boolean language plpgsql security definer set search_path='' as $double$
begin
  return true;
end;
$double$;
revoke all on function public.admin_create_reservation_for_user(uuid,uuid,timestamptz) from public,anon;
grant execute on function public.admin_create_reservation_for_user(uuid,uuid,timestamptz) to authenticated;
create function public.admin_preview_reservation(target_user_id uuid,target_resource_id uuid,target_starts_at timestamptz)
returns boolean language plpgsql security definer set search_path='' as $double$
begin
  return true;
end;
$double$;
revoke all on function public.admin_preview_reservation(uuid,uuid,timestamptz) from public,anon;
grant execute on function public.admin_preview_reservation(uuid,uuid,timestamptz) to authenticated;
\ir ../../supabase/onboarding/07_business_shared_reservation_gate.draft.sql
\ir ../../supabase/onboarding/07_business_shared_reservation_gate.draft.sql
begin;
do $test$
declare
  cid uuid:=(select id from public.clubs where slug='new-club');
  legacy constant uuid:='00000000-0000-0000-0000-000000000001';
  other uuid:=(select id from public.clubs where slug='pending-club');
  r uuid:=gen_random_uuid(); r2 uuid:=gen_random_uuid();
  old_r uuid:=gen_random_uuid(); match uuid:=gen_random_uuid();
  booked uuid; ordinary uuid; settled uuid;
  original jsonb:=(select modules from pilotoki_private.club_module_profiles where club_id=cid);
begin
  insert into public.reservable_resources values(r,cid),(r2,other),(old_r,legacy);
  update pilotoki_private.club_module_profiles set modules=original||'{"reservations":false,"championships":true}' where club_id=cid;
  if has_function_privilege('authenticated','pilotoki_private.guard_shared_reservation_module()','execute') then
    raise exception 'Trigger helper exposed'; end if;
  begin perform public.create_reservation(r,now(),null,null,null); raise exception 'Disabled public booking accepted'; exception when insufficient_privilege then null; end;
  begin perform public.reserve_for_payment(r,now(),null,null,null); raise exception 'Disabled payment booking accepted'; exception when insufficient_privilege then null; end;
  begin perform public.admin_create_reservation_for_user(null,r,now()); raise exception 'Disabled admin booking accepted'; exception when insufficient_privilege then null; end;
  begin perform public.admin_preview_reservation(null,r,now()); raise exception 'Disabled admin preview accepted'; exception when insufficient_privilege then null; end;
  if not public.create_reservation(old_r,now(),null,null,null) then raise exception 'Legacy entry broken'; end if;
  -- Deferred check rejects direct SQL inserts, not just public RPCs.
  begin
    insert into public.reservations(resource_id,starts_at,ends_at,status) values(r,now(),now()+interval '1 hour','confirmed');
    set constraints public.guard_shared_reservation_module immediate;
    raise exception 'Direct ordinary booking allowed';
  exception when insufficient_privilege then null; end;
  set constraints public.guard_shared_reservation_module deferred;
  -- Standard-price championship creation: temporary ordinary row, then
  -- attach match before transaction finishes.
  insert into public.reservations(resource_id,starts_at,ends_at,status)
    values(r,now(),now()+interval '1 hour','pending') returning id into booked;
  update public.reservations set championship_match_id=match where id=booked;
  set constraints public.guard_shared_reservation_module immediate;
  set constraints public.guard_shared_reservation_module deferred;
  update pilotoki_private.club_module_profiles set modules=original||'{"reservations":true,"championships":false}' where club_id=cid;
  begin
    insert into public.reservations(resource_id,starts_at,ends_at,status,championship_match_id)
      values(r,now(),now()+interval '1 hour','confirmed',match);
    set constraints public.guard_shared_reservation_module immediate;
    raise exception 'Disabled championship booking allowed';
  exception when insufficient_privilege then null; end;
  set constraints public.guard_shared_reservation_module deferred;
  insert into public.reservations(resource_id,starts_at,ends_at,status)
    values(r,now(),now()+interval '1 hour','confirmed') returning id into ordinary;
  insert into public.reservations(resource_id,starts_at,ends_at,status)
    values(r,now()+interval '2 hours',now()+interval '3 hours','pending') returning id into settled;
  set constraints public.guard_shared_reservation_module immediate;
  set constraints public.guard_shared_reservation_module deferred;
  if not public.create_reservation(r,now(),null,null,null) then raise exception 'Enabled booking refused'; end if;
  -- Disable both: allow outstanding payment settlement and cancellation,
  -- but refuse moving an old booking or converting it into a new match.
  update pilotoki_private.club_module_profiles set modules=original||'{"reservations":false,"championships":false}' where club_id=cid;
  update public.reservations set status='confirmed' where id=settled;
  update public.reservations set status='cancelled' where id=booked;
  set constraints public.guard_shared_reservation_module immediate;
  set constraints public.guard_shared_reservation_module deferred;
  begin
    update public.reservations set starts_at=starts_at+interval '1 hour',ends_at=ends_at+interval '1 hour' where id=ordinary;
    set constraints public.guard_shared_reservation_module immediate;
    raise exception 'Disabled reschedule allowed';
  exception when insufficient_privilege then null; end;
  set constraints public.guard_shared_reservation_module deferred;
  begin
    update public.reservations set championship_match_id=match where id=ordinary;
    set constraints public.guard_shared_reservation_module immediate;
    raise exception 'Disabled conversion allowed';
  exception when insufficient_privilege then null; end;
  set constraints public.guard_shared_reservation_module deferred;
  begin
    update public.reservations set resource_id=old_r where id=ordinary;
    set constraints public.guard_shared_reservation_module immediate;
    raise exception 'Shared to legacy transfer allowed';
  exception when insufficient_privilege then null; end;
  set constraints public.guard_shared_reservation_module deferred;
  insert into public.reservations(resource_id,starts_at,ends_at,status) values(old_r,now(),now()+interval '1 hour','confirmed');
  set constraints public.guard_shared_reservation_module immediate;
  if (select count(*) from public.reservations where resource_id=r)<>3
    or (select status from public.reservations where id=booked)<>'cancelled'
    or (select status from public.reservations where id=settled)<>'confirmed' then
    raise exception 'Historical reservations altered'; end if;
end
$test$;
rollback;
