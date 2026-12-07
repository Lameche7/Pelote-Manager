-- Experimental only. A trusted server supplies the authenticated actor UUID.
-- This guard is not a browser RPC and grants no general administrative rights.
create function pilotoki_payment_private.lock_helloasso_payment_authorization(
  target_actor_id uuid, target_club_id uuid
) returns boolean language plpgsql security invoker set search_path = ''
as $$
begin
  if target_actor_id is null or target_club_id is null then return false; end if;
  perform 1 from public.club_memberships m
    join public.club_role_permissions p on p.role_id=m.role_id
    where m.club_id=target_club_id and m.profile_id=target_actor_id
      and p.permission_key='payments.manage'
    for share of m,p;
  if found then return true; end if;

  -- Lock the exact lease row so revocation or club switching cannot race
  -- the transaction that finalizes a connection. Check wall-clock expiry.
  perform 1 from pilotoki_private.platform_admin_leases l
    where l.business_user_id=target_actor_id and l.club_id=target_club_id
      and l.revoked_at is null and l.expires_at>clock_timestamp()
    for share;
  return found;
end;
$$;
revoke all on function pilotoki_payment_private.lock_helloasso_payment_authorization(uuid,uuid)
  from public,anon,authenticated;
grant execute on function pilotoki_payment_private.lock_helloasso_payment_authorization(uuid,uuid)
  to service_role;
