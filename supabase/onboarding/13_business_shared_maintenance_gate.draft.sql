-- BUSINESS only; install after 11/12.
-- The old expiry RPC is called by the admin UI, not a hosted pg_cron job
-- (catalogue checked read-only). Preserve a trusted server-only global path.
begin;
create or replace function public.expire_past_pending_reservations()
returns integer language plpgsql security definer set search_path=''
as $expiry$
declare
  affected integer;
  actor uuid:=auth.uid();
  server_call boolean:=coalesce(auth.role(),'')='service_role';
  target_club uuid;
begin
  if not server_call then
    if actor is null then raise exception 'Accès administrateur requis' using errcode='42501'; end if;
    target_club:=public.admin_current_club_id();
    if not public.has_club_permission(target_club,'settings.manage')
      or not public.has_club_permission(target_club,'reservations.manage') then
      raise exception 'Accès administrateur requis' using errcode='42501';
    end if;
  end if;
  with expired as (
    update public.reservations b
    set status='expired',updated_at=now(),updated_by=actor
    where b.status='pending' and b.starts_at<=now()
      and (server_call or (public.admin_scoped_reservation_access(b.id)
        and exists(select 1 from public.reservable_resources r
          where r.id=b.resource_id and r.club_id=target_club)))
    returning b.id
  )
  select count(*) into affected from expired;
  update public.calendar_occupations c
    set cancelled_at=coalesce(c.cancelled_at,now()),updated_at=now(),updated_by=actor
  where c.cancelled_at is null and exists(
    select 1 from public.reservations b
    where b.id=c.reservation_id and b.resource_id=c.resource_id and b.status='expired'
      and (server_call or (public.admin_scoped_reservation_access(b.id)
        and exists(select 1 from public.reservable_resources r
          where r.id=b.resource_id and r.club_id=target_club)))
  );
  return affected;
end
$expiry$;
revoke all on function public.expire_past_pending_reservations() from public,anon,authenticated;
grant execute on function public.expire_past_pending_reservations() to authenticated,service_role;

-- Scope diagnostics to the active club, using deliveries rather than the
-- global subscription table as the ownership relationship. These counts
-- intentionally describe recipients known to the club, not platform totals.
create or replace function public.admin_get_push_health()
returns table(active_subscriptions integer,profiles_with_push integer,sent_last_24h integer,failed_last_24h integer)
language plpgsql stable security definer set search_path=''
as $health$
declare target_club uuid;
begin
  if auth.uid() is null then raise exception 'Accès administrateur requis' using errcode='42501'; end if;
  target_club:=public.admin_current_club_id();
  if not public.has_club_permission(target_club,'settings.manage')
    or not public.has_club_permission(target_club,'communication.manage') then
    raise exception 'Accès administrateur requis' using errcode='42501';
  end if;
  return query
  select count(*) filter(where s.is_active)::integer,
    count(distinct s.profile_id) filter(where s.is_active)::integer,
    (select count(*)::integer from public.push_delivery_attempts p
      join public.communication_deliveries d on d.id=p.delivery_id
      where d.club_id=target_club and d.communication_id=p.communication_id
        and p.status='sent' and p.sent_at>=now()-interval '24 hours'),
    (select count(*)::integer from public.push_delivery_attempts p
      join public.communication_deliveries d on d.id=p.delivery_id
      where d.club_id=target_club and d.communication_id=p.communication_id
        and p.status in ('failed','invalid') and p.last_attempt_at>=now()-interval '24 hours')
  from public.push_subscriptions s
  where exists(select 1 from public.communication_deliveries d
    where d.club_id=target_club and d.profile_id_at_publication=s.profile_id);
end
$health$;
revoke all on function public.admin_get_push_health() from public,anon,authenticated;
grant execute on function public.admin_get_push_health() to authenticated,service_role;
commit;
