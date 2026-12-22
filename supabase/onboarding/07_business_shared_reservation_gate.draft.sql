-- BUSINESS only; install after 03. Restrict NEW or changed bookings, not
-- cancellations, payment reconciliation, historical results or tournament
-- calendar occupations. Existing authorization/RLS remains mandatory.
begin;
create or replace function pilotoki_private.require_shared_resource_module(
  target_resource_id uuid, module_key text
) returns void language plpgsql stable set search_path=''
as $gate$
declare cid uuid;
begin
  select r.club_id into cid from public.reservable_resources r where r.id=target_resource_id;
  if not pilotoki_private.shared_club_module_enabled(cid,module_key) then
    raise exception 'Reservation module disabled or unavailable' using errcode='42501';
  end if;
end;
$gate$;
revoke all on function pilotoki_private.require_shared_resource_module(uuid,text)
  from public,anon,authenticated,service_role;

-- Early refusal at ordinary public/admin booking entrances. Do NOT guard
-- create_reservation_record or the shared slot/price predicates: championship
-- bookings call them too. Keep all existing signatures, ACLs and checks.
do $patch$
declare
  sig text;
  fn oid;
  definition text;
  source_body text;
  anchor constant text := E'\nbegin\n';
  guard constant text := '  perform pilotoki_private.require_shared_resource_module(target_resource_id,''reservations'');';
begin
  foreach sig in array array[
    'public.create_reservation(uuid,timestamptz,text,text,text)',
    'public.reserve_for_payment(uuid,timestamptz,text,text,text)',
    'public.admin_create_reservation_for_user(uuid,uuid,timestamptz)',
    'public.admin_preview_reservation(uuid,uuid,timestamptz)'
  ] loop
    fn:=to_regprocedure(sig);
    if fn is null then raise exception 'Missing booking RPC: %',sig; end if;
    select pg_get_functiondef(p.oid),replace(p.prosrc,chr(13),'')
      into definition,source_body from pg_proc p join pg_language l on l.oid=p.prolang
      where p.oid=fn and p.prosecdef and l.lanname='plpgsql'
        and 'target_resource_id'=any(p.proargnames);
    if not found then raise exception 'Unexpected booking RPC shape: %',sig; end if;
    if position(guard in source_body)>0 then continue; end if;
    if cardinality(string_to_array(source_body,anchor))<>2 then
      raise exception 'Unexpected booking RPC anchor: %',sig;
    end if;
    execute replace(replace(definition,chr(13),''),anchor,anchor||guard||E'\n');
  end loop;
end
$patch$;

-- Both standard-price championship paths initially write an ordinary row
-- and link its championship_match_id before returning. Check the FINAL row
-- in the same transaction, rather than blocking the intermediate insert.
-- Direct writes (including privileged application writers) are also checked.
create or replace function pilotoki_private.guard_shared_reservation_module()
returns trigger language plpgsql security definer set search_path=''
as $guard$
declare
  final_row public.reservations%rowtype;
  destination_club uuid;
  origin_club uuid;
  required_module text;
begin
  if tg_op='UPDATE' then
    if old.resource_id is not distinct from new.resource_id
      and old.starts_at is not distinct from new.starts_at
      and old.ends_at is not distinct from new.ends_at
      and old.championship_match_id is not distinct from new.championship_match_id
      and old.user_id is not distinct from new.user_id
      and (old.status is not distinct from new.status
        or (old.status in ('pending','confirmed') and new.status in ('pending','confirmed'))) then
      -- Existing pending payment may settle even after module deactivation.
      return null;
    end if;
  end if;
  select r.* into final_row from public.reservations r where r.id=new.id;
  if not found or final_row.status not in ('draft','pending','confirmed') then
    return null;
  end if;
  select r.club_id into destination_club from public.reservable_resources r
    where r.id=final_row.resource_id;
  if destination_club is null then
    raise exception 'Booking resource unavailable' using errcode='42501';
  end if;
  if tg_op='UPDATE' and old.resource_id is distinct from final_row.resource_id then
    select r.club_id into origin_club from public.reservable_resources r where r.id=old.resource_id;
    if origin_club is distinct from destination_club and exists(
      select 1 from pilotoki_private.shared_club_onboardings
      where club_id in (origin_club,destination_club)
    ) then
      raise exception 'Cross-club reservation transfer refused' using errcode='42501';
    end if;
  end if;
  required_module:=case when final_row.championship_match_id is null
    then 'reservations' else 'championships' end;
  if not pilotoki_private.shared_club_module_enabled(destination_club,required_module) then
    raise exception 'Reservation module disabled or unavailable' using errcode='42501';
  end if;
  return null;
end;
$guard$;
revoke all on function pilotoki_private.guard_shared_reservation_module()
  from public,anon,authenticated,service_role;
drop trigger if exists guard_shared_reservation_module on public.reservations;
create constraint trigger guard_shared_reservation_module
  after insert or update on public.reservations
  deferrable initially deferred for each row
  execute function pilotoki_private.guard_shared_reservation_module();
commit;
