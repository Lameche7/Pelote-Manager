-- BUSINESS only; install after 03/10. Replace the six observed broad
-- administrator policies. Keep individual owner reads and existing public
-- calendar reads. No table data is modified by this installation.
begin;
-- Public boolean predicates are needed by RLS; they expose only the caller's
-- own scoped access and never return another club's data or credentials.
create or replace function public.admin_scoped_resource_access(target_resource_id uuid)
returns boolean language sql stable security definer set search_path=''
as $gate$
  select auth.uid() is not null and exists(
    select 1 from public.reservable_resources r where r.id=target_resource_id
      and public.has_club_permission(r.club_id,'settings.manage')
      and public.has_club_permission(r.club_id,'reservations.manage')
  );
$gate$;
create or replace function public.admin_scoped_reservation_access(target_reservation_id uuid)
returns boolean language sql stable security definer set search_path=''
as $gate$
  select auth.uid() is not null and exists(
    select 1 from public.reservations b
    join public.reservable_resources r on r.id=b.resource_id
    where b.id=target_reservation_id
      and public.admin_scoped_resource_access(r.id)
      and pilotoki_private.shared_club_module_enabled(r.club_id,
        case when b.championship_match_id is null then 'reservations' else 'championships' end)
  );
$gate$;
create or replace function public.admin_scoped_occupation_access(target_occupation_id uuid)
returns boolean language sql stable security definer set search_path=''
as $gate$
  select auth.uid() is not null and exists(
    select 1 from public.calendar_occupations c where c.id=target_occupation_id
      and public.admin_scoped_resource_access(c.resource_id)
  );
$gate$;
create or replace function public.admin_scoped_payment_access(target_payment_id uuid)
returns boolean language sql stable security definer set search_path=''
as $gate$
  select auth.uid() is not null and exists(
    select 1 from public.payments p
    left join public.reservations b on b.id=p.reservation_id
    left join public.reservable_resources r on r.id=b.resource_id
    left join public.licence_requests l on l.id=p.licence_request_id
    where p.id=target_payment_id
      and ((p.reservation_id is not null and p.licence_request_id is null and r.club_id is not null)
        or (p.licence_request_id is not null and p.reservation_id is null and l.club_id is not null))
      and public.has_club_permission(coalesce(r.club_id,l.club_id),'settings.manage')
      and public.has_club_permission(coalesce(r.club_id,l.club_id),'payments.read')
  );
$gate$;
revoke all on function public.admin_scoped_resource_access(uuid),public.admin_scoped_reservation_access(uuid),
 public.admin_scoped_occupation_access(uuid),public.admin_scoped_payment_access(uuid)
 from public,anon,authenticated;
grant execute on function public.admin_scoped_resource_access(uuid),public.admin_scoped_reservation_access(uuid),
 public.admin_scoped_occupation_access(uuid),public.admin_scoped_payment_access(uuid)
 to authenticated;

-- ALTER rather than DROP so a missing expected policy aborts the transaction.
alter policy calendar_occupation_audit_admin_read on public.calendar_occupation_audit_log
  using(public.admin_scoped_occupation_access(occupation_id));
alter policy calendar_occupations_admin_all on public.calendar_occupations
  using(public.admin_scoped_resource_access(resource_id))
  with check(public.admin_scoped_resource_access(resource_id));
alter policy payment_events_admin_read on public.payment_events
  using(public.admin_scoped_payment_access(payment_id));
alter policy payments_admin_read on public.payments
  using(public.admin_scoped_payment_access(id));
alter policy reservation_audit_admin_read on public.reservation_audit_log
  using(public.admin_scoped_reservation_access(reservation_id));
alter policy reservations_admin_read on public.reservations
  using(public.admin_scoped_reservation_access(id));

-- SECURITY DEFINER RPCs bypass RLS; scope these entry points separately.
-- Preserve their original return signatures, checks, and ACL.
do $patch$
declare
 item record; fn oid; definition text; body text; replacement_gate text;
 original_gate constant text:='if not public.is_profile_admin() then';
begin
 for item in select * from (values
   ('public.admin_list_payments(public.payment_status,timestamptz,timestamptz)','payments.read','where (status_filter is null or payment.status = status_filter)','where public.admin_scoped_payment_access(payment.id)
    and (status_filter is null or payment.status = status_filter)'),
   ('public.list_admin_reservations(text,public.reservation_status,timestamptz,timestamptz)','reservations.manage','where (status_filter is null or reservation.status = status_filter)','where public.admin_scoped_reservation_access(reservation.id)
    and (status_filter is null or reservation.status = status_filter)'),
   ('public.get_reservation_dashboard(timestamptz,timestamptz)','reservations.manage','where starts_at >= range_start','where public.admin_scoped_reservation_access(id)
    and starts_at >= range_start'),
   ('public.set_reservation_operational_status(uuid,public.reservation_status,text)','reservations.manage','where id = target_reservation_id
  for update;','where id = target_reservation_id
    and public.admin_scoped_reservation_access(id)
  for update;'),
   ('public.admin_list_available_reservation_slots(uuid,date,uuid)','reservations.manage','  return query
','  if not public.admin_scoped_resource_access(target_resource_id) then
    raise exception ''Terrain hors club'' using errcode=''42501'';
  end if;
  return query
')
 ) v(signature,permission_key,anchor,replacement) loop
   fn:=to_regprocedure(item.signature);
   if fn is null then raise exception 'Missing scoped RPC: %',item.signature; end if;
   select replace(pg_get_functiondef(p.oid),chr(13),''),replace(p.prosrc,chr(13),'')
     into definition,body from pg_proc p where p.oid=fn and p.prosecdef;
   if not found then raise exception 'Unexpected RPC security: %',item.signature; end if;
   replacement_gate:=format('if not exists(select 1 from public.get_my_club_access() a where %L=any(a.permission_keys) and %L=any(a.permission_keys)) then','settings.manage',item.permission_key);
   if position(item.replacement in body)>0 and position(replacement_gate in body)>0 then continue; end if;
   if cardinality(string_to_array(body,item.anchor))<>2 or cardinality(string_to_array(body,original_gate))<>2 then
     raise exception 'Unexpected RPC anchor: %',item.signature;
   end if;
   execute replace(replace(definition,original_gate,replacement_gate),item.anchor,item.replacement);
 end loop;
end
$patch$;
commit;
