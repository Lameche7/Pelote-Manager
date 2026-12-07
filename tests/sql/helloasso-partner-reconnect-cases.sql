-- Ephemeral CI only.
begin;
insert into public.club_role_permissions(role_id,permission_key)
values ('10000000-0000-0000-0000-000000000001','payments.manage');
grant select, update on public.club_memberships, public.club_role_permissions to service_role;
set local role service_role;
do $check$
declare
  a uuid := '00000000-0000-0000-0000-000000000001';
  actor_a uuid := '20000000-0000-0000-0000-000000000001';
  ref_a uuid := gen_random_uuid();
  claim uuid := gen_random_uuid();
  callback text := 'https://example.test/helloasso/callback';
  proof jsonb := jsonb_build_object('version',1,'keyVersion','ci-v1','nonce','fixture','ciphertext','fixture');
  nonce text := repeat('A',16);
  old_cipher text := repeat('A',32);
  new_cipher text := repeat('B',32);
  access_expiry timestamptz := now()+interval '30 minutes';
  refresh_expiry timestamptz := now()+interval '1 day';
begin
  insert into pilotoki_payment_private.helloasso_connections
    (club_id,environment,organization_slug,credential_ref,verified_at,cash_in_compliance,charges_enabled,refunds_enabled)
  values (a,'sandbox','ci-a',ref_a,now(),'eligible',true,true);
  insert into pilotoki_payment_private.helloasso_credentials
    (credential_ref,key_version,nonce,ciphertext,access_expires_at,refresh_expires_at)
  values (ref_a,'ci-v1',nonce,old_cipher,access_expiry,refresh_expiry);
  insert into pilotoki_payment_private.helloasso_oauth_states
    (state_hash,club_id,actor_id,environment,redirect_uri,verifier_envelope,consumed_at)
  values (repeat('a',64),a,actor_a,'sandbox',callback,proof,now()),
         (repeat('b',64),a,actor_a,'sandbox',callback,proof,now());

  if pilotoki_payment_private.reconnect_helloasso_connection(
    repeat('a',64),actor_a,a,'sandbox',callback,'ci-other',ref_a,1,'eligible','ci-v2',nonce,new_cipher,access_expiry,refresh_expiry
  ) then raise exception 'Changed beneficiary accepted'; end if;
  if pilotoki_payment_private.reconnect_helloasso_connection(
    repeat('a',64),actor_a,a,'sandbox',callback,'ci-a',ref_a,99,'eligible','ci-v2',nonce,new_cipher,access_expiry,refresh_expiry
  ) then raise exception 'Wrong revision accepted'; end if;
  if not pilotoki_payment_private.claim_helloasso_refresh(ref_a,1,claim)
  then raise exception 'Could not establish refresh claim'; end if;
  if pilotoki_payment_private.reconnect_helloasso_connection(
    repeat('a',64),actor_a,a,'sandbox',callback,'ci-a',ref_a,1,'eligible','ci-v2',nonce,new_cipher,access_expiry,refresh_expiry
  ) then raise exception 'Active refresh overwritten'; end if;
  if not pilotoki_payment_private.fail_helloasso_refresh(ref_a,1,claim)
  then raise exception 'Could not mark reconnect required'; end if;
  if pilotoki_payment_private.reconnect_helloasso_connection(
    repeat('a',64),actor_a,a,'sandbox',callback,'ci-a',ref_a,2,'eligible','ci-v2','invalid',new_cipher,access_expiry,refresh_expiry
  ) then raise exception 'Invalid envelope accepted'; end if;
  if not exists (
    select 1 from pilotoki_payment_private.helloasso_credentials
    where credential_ref=ref_a and revision=2 and ciphertext=old_cipher and reconnect_required
  ) then raise exception 'Failed reconnect altered credentials'; end if;
  if not pilotoki_payment_private.reconnect_helloasso_connection(
    repeat('a',64),actor_a,a,'sandbox',callback,'ci-a',ref_a,2,'eligible','ci-v2',nonce,new_cipher,access_expiry,refresh_expiry
  ) then raise exception 'Valid reconnect rejected'; end if;
  if not exists (
    select 1 from pilotoki_payment_private.helloasso_connections h
    join pilotoki_payment_private.helloasso_credentials c using (credential_ref)
    where h.club_id=a and h.organization_slug='ci-a' and h.credential_ref=ref_a
      and c.revision=3 and c.ciphertext=new_cipher and c.key_version='ci-v2'
      and not c.reconnect_required and not h.charges_enabled and not h.refunds_enabled
  ) then raise exception 'Reconnect failed to preserve identity or disable capabilities'; end if;
  if pilotoki_payment_private.reconnect_helloasso_connection(
    repeat('a',64),actor_a,a,'sandbox',callback,'ci-a',ref_a,3,'eligible','ci-v2',nonce,new_cipher,access_expiry,refresh_expiry
  ) then raise exception 'Completed state replayed'; end if;
  if pilotoki_payment_private.reconnect_helloasso_connection(
    repeat('b',64),actor_a,a,'sandbox',callback,'ci-a',ref_a,2,'eligible','ci-v2',nonce,new_cipher,access_expiry,refresh_expiry
  ) then raise exception 'Stale revision overwrote reconnect'; end if;
end;
$check$;
reset role;
do $check$
declare
  endpoint regprocedure := 'pilotoki_payment_private.reconnect_helloasso_connection(text,uuid,uuid,text,text,text,uuid,bigint,text,text,text,text,timestamptz,timestamptz)'::regprocedure;
begin
  if has_function_privilege('anon',endpoint,'EXECUTE')
    or has_function_privilege('authenticated',endpoint,'EXECUTE')
    or not has_function_privilege('service_role',endpoint,'EXECUTE')
  then raise exception 'Unexpected reconnect permission'; end if;
end;
$check$;
rollback;
