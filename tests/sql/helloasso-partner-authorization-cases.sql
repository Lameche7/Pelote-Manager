-- Ephemeral CI only; fixture mirrors the existing private lease table.
begin;
insert into public.club_role_permissions(role_id,permission_key)
values ('10000000-0000-0000-0000-000000000001','payments.manage');
grant select, update on public.club_memberships, public.club_role_permissions to service_role;
set local role service_role;
do $check$
declare
  a uuid := '00000000-0000-0000-0000-000000000001';
  b uuid := '00000000-0000-0000-0000-000000000002';
  local_admin uuid := '20000000-0000-0000-0000-000000000001';
  platform_admin uuid := '20000000-0000-0000-0000-000000000099';
begin
  if not pilotoki_payment_private.lock_helloasso_payment_authorization(local_admin,a)
  then raise exception 'Local permission refused'; end if;
  if pilotoki_payment_private.lock_helloasso_payment_authorization(local_admin,b)
  then raise exception 'Local permission escaped club'; end if;
  if pilotoki_payment_private.lock_helloasso_payment_authorization(platform_admin,a)
  then raise exception 'Missing lease accepted'; end if;
  if pilotoki_payment_private.lock_helloasso_payment_authorization(null,a)
  then raise exception 'Anonymous actor accepted'; end if;
end;
$check$;
reset role;
insert into pilotoki_private.platform_admin_leases(business_user_id,club_id,created_at,expires_at)
values ('20000000-0000-0000-0000-000000000099','00000000-0000-0000-0000-000000000001',now(),now()+interval '5 minutes');
set local role service_role;
do $check$
declare
  a uuid := '00000000-0000-0000-0000-000000000001';
  b uuid := '00000000-0000-0000-0000-000000000002';
  actor uuid := '20000000-0000-0000-0000-000000000099';
begin
  if not pilotoki_payment_private.lock_helloasso_payment_authorization(actor,a)
  then raise exception 'Valid scoped lease refused'; end if;
  if pilotoki_payment_private.lock_helloasso_payment_authorization(actor,b)
  then raise exception 'Lease escaped club'; end if;
end;
$check$;
reset role;
update pilotoki_private.platform_admin_leases set club_id='00000000-0000-0000-0000-000000000002';
set local role service_role;
do $check$
begin
  if pilotoki_payment_private.lock_helloasso_payment_authorization('20000000-0000-0000-0000-000000000099','00000000-0000-0000-0000-000000000001')
  then raise exception 'Previous club lease accepted'; end if;
  if not pilotoki_payment_private.lock_helloasso_payment_authorization('20000000-0000-0000-0000-000000000099','00000000-0000-0000-0000-000000000002')
  then raise exception 'New club lease refused'; end if;
end;
$check$;
reset role;
update pilotoki_private.platform_admin_leases set revoked_at=now();
set local role service_role;
do $check$
begin
  if pilotoki_payment_private.lock_helloasso_payment_authorization('20000000-0000-0000-0000-000000000099','00000000-0000-0000-0000-000000000002')
  then raise exception 'Revoked lease accepted'; end if;
end;
$check$;
reset role;
update pilotoki_private.platform_admin_leases set revoked_at=null,created_at=now()-interval '6 minutes',expires_at=now()-interval '1 minute';
set local role service_role;
do $check$
begin
  if pilotoki_payment_private.lock_helloasso_payment_authorization('20000000-0000-0000-0000-000000000099','00000000-0000-0000-0000-000000000002')
  then raise exception 'Expired lease accepted'; end if;
end;
$check$;
reset role;
do $check$
begin
  if has_function_privilege('authenticated','pilotoki_payment_private.lock_helloasso_payment_authorization(uuid,uuid)','EXECUTE')
    or has_function_privilege('anon','pilotoki_payment_private.lock_helloasso_payment_authorization(uuid,uuid)','EXECUTE')
  then raise exception 'Client can invoke financial guard'; end if;
end;
$check$;
rollback;
