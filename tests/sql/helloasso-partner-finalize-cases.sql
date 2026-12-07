-- Ephemeral CI only.
begin;
insert into public.club_role_permissions(role_id,permission_key)
values ('10000000-0000-0000-0000-000000000001','payments.manage'),
       ('10000000-0000-0000-0000-000000000002','payments.manage');
-- Row locking requires UPDATE privilege even for FOR SHARE.
grant select, update on public.club_memberships, public.club_role_permissions to service_role;
set local role service_role;
do $check$
declare
  a uuid := '00000000-0000-0000-0000-000000000001';
  b uuid := '00000000-0000-0000-0000-000000000002';
  actor_a uuid := '20000000-0000-0000-0000-000000000001';
  actor_b uuid := '20000000-0000-0000-0000-000000000002';
  ref_a uuid := gen_random_uuid();
  ref_b uuid := gen_random_uuid();
  callback text := 'https://example.test/helloasso/callback';
  proof jsonb := jsonb_build_object('version',1,'keyVersion','ci-v1','nonce','fixture','ciphertext','fixture');
  nonce text := repeat('A',16);
  cipher text := repeat('A',32);
  access_expiry timestamptz := now()+interval '30 minutes';
  refresh_expiry timestamptz := now()+interval '1 day';
begin
  insert into pilotoki_payment_private.helloasso_oauth_states
    (state_hash,club_id,actor_id,environment,redirect_uri,verifier_envelope,consumed_at)
  values
    (repeat('a',64),a,actor_a,'sandbox',callback,proof,now()),
    (repeat('b',64),b,actor_b,'sandbox',callback,proof,now()),
    (repeat('c',64),a,actor_a,'sandbox',callback,proof,now()),
    (repeat('d',64),b,actor_b,'sandbox',callback,proof,null);

  if pilotoki_payment_private.finalize_helloasso_connection(
    repeat('a',64),actor_b,a,'sandbox',callback,'ci-a',ref_a,'eligible','ci-v1',nonce,cipher,access_expiry,refresh_expiry
  ) then raise exception 'Wrong actor accepted'; end if;

  if not pilotoki_payment_private.finalize_helloasso_connection(
    repeat('a',64),actor_a,a,'sandbox',callback,'ci-a',ref_a,'eligible','ci-v1',nonce,cipher,access_expiry,refresh_expiry
  ) then raise exception 'Valid first connection rejected'; end if;
  if not exists (
    select 1 from pilotoki_payment_private.helloasso_connections h
    join pilotoki_payment_private.helloasso_credentials c using (credential_ref)
    where h.club_id=a and h.credential_ref=ref_a and h.verified_at is not null
      and h.cash_in_compliance='eligible' and not h.charges_enabled and not h.refunds_enabled
  ) then raise exception 'Incomplete or activated connection'; end if;
  if pilotoki_payment_private.finalize_helloasso_connection(
    repeat('a',64),actor_a,a,'sandbox',callback,'ci-a',ref_a,'eligible','ci-v1',nonce,cipher,access_expiry,refresh_expiry
  ) then raise exception 'Completed authorization replayed'; end if;
  if pilotoki_payment_private.finalize_helloasso_connection(
    repeat('c',64),actor_a,a,'sandbox',callback,'ci-replacement',gen_random_uuid(),'eligible','ci-v1',nonce,cipher,access_expiry,refresh_expiry
  ) then raise exception 'Existing beneficiary replaced'; end if;
  if pilotoki_payment_private.finalize_helloasso_connection(
    repeat('b',64),actor_b,b,'sandbox',callback,'ci-a',ref_b,'eligible','ci-v1',nonce,cipher,access_expiry,refresh_expiry
  ) then raise exception 'Foreign beneficiary accepted'; end if;
  if pilotoki_payment_private.finalize_helloasso_connection(
    repeat('d',64),actor_b,b,'sandbox',callback,'ci-b',ref_b,'eligible','ci-v1',nonce,cipher,access_expiry,refresh_expiry
  ) then raise exception 'Unconsumed state accepted'; end if;
  if pilotoki_payment_private.finalize_helloasso_connection(
    repeat('b',64),actor_b,b,'sandbox',callback,'ci-b',ref_b,'eligible','ci-v1','invalid',cipher,access_expiry,refresh_expiry
  ) then raise exception 'Invalid envelope accepted'; end if;
  if exists (select 1 from pilotoki_payment_private.helloasso_connections where club_id=b)
    or exists (select 1 from pilotoki_payment_private.helloasso_credentials where credential_ref=ref_b)
    or exists (select 1 from pilotoki_payment_private.helloasso_oauth_states where state_hash=repeat('b',64) and completed_at is not null)
  then raise exception 'Partial connection survived failure'; end if;

  -- Simulate permission revocation between initiation and completion.
  update public.club_role_permissions set permission_key='settings.manage'
    where role_id='10000000-0000-0000-0000-000000000002' and permission_key='payments.manage';
  if pilotoki_payment_private.finalize_helloasso_connection(
    repeat('b',64),actor_b,b,'sandbox',callback,'ci-b',ref_b,'unknown','ci-v1',nonce,cipher,access_expiry,refresh_expiry
  ) then raise exception 'Revoked administrator accepted'; end if;
  update public.club_role_permissions set permission_key='payments.manage'
    where role_id='10000000-0000-0000-0000-000000000002' and permission_key='settings.manage';
  if not pilotoki_payment_private.finalize_helloasso_connection(
    repeat('b',64),actor_b,b,'sandbox',callback,'ci-b',ref_b,'unknown','ci-v1',nonce,cipher,access_expiry,refresh_expiry
  ) then raise exception 'Valid unverified connection rejected'; end if;
  if not exists (
    select 1 from pilotoki_payment_private.helloasso_connections
    where club_id=b and verified_at is null and not charges_enabled and not refunds_enabled
  ) then raise exception 'Unverified connection activated'; end if;
end;
$check$;
reset role;
do $check$
declare
  endpoint regprocedure := 'pilotoki_payment_private.finalize_helloasso_connection(text,uuid,uuid,text,text,text,uuid,text,text,text,text,timestamptz,timestamptz)'::regprocedure;
begin
  if has_function_privilege('anon',endpoint,'EXECUTE')
    or has_function_privilege('authenticated',endpoint,'EXECUTE')
    or not has_function_privilege('service_role',endpoint,'EXECUTE')
  then raise exception 'Unexpected finalize permission'; end if;
end;
$check$;
rollback;
