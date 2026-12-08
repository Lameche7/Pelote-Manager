-- Ephemeral CI only.
begin;
insert into public.club_role_permissions(role_id,permission_key)
values ('10000000-0000-0000-0000-000000000001','payments.manage');
grant select, update on public.club_memberships, public.club_role_permissions to service_role;
set local role service_role;
do $check$
declare
  a uuid := '00000000-0000-0000-0000-000000000001';
  b uuid := '00000000-0000-0000-0000-000000000002';
  actor uuid := '20000000-0000-0000-0000-000000000001';
  other_actor uuid := '20000000-0000-0000-0000-000000000002';
  callback text := 'https://example.test/helloasso/callback';
  hash text := repeat('a',64);
  proof jsonb := jsonb_build_object('version',1,'keyVersion','ci-v1','nonce','fixture','ciphertext','fixture');
  ref uuid := gen_random_uuid();
  expected jsonb := jsonb_build_object('connected',false,'compliance','unknown','chargesEnabled',false,'refundsEnabled',false);
  status jsonb;
begin
  if pilotoki_payment_private.resolve_helloasso_connection_target(actor,b,'sandbox') is not null
  then raise exception 'Foreign club target disclosed'; end if;
  if pilotoki_payment_private.resolve_helloasso_connection_target(actor,a,'invalid') is not null
  then raise exception 'Invalid target environment accepted'; end if;
  if pilotoki_payment_private.resolve_helloasso_connection_target(actor,a,'sandbox') is distinct from jsonb_build_object('kind','first')
  then raise exception 'First connection target not recognized'; end if;
  if pilotoki_payment_private.begin_helloasso_state(actor,b,'sandbox',callback,hash,proof)
  then raise exception 'Foreign club initiation accepted'; end if;
  if pilotoki_payment_private.get_helloasso_connection_status(actor,b,'sandbox') is not null
  then raise exception 'Foreign club status disclosed'; end if;
  if pilotoki_payment_private.get_helloasso_connection_status(actor,a,'invalid') is not null
  then raise exception 'Invalid environment accepted'; end if;
  if pilotoki_payment_private.get_helloasso_connection_status(actor,a,'sandbox') is distinct from expected
  then raise exception 'Unexpected absent connection status'; end if;
  if not pilotoki_payment_private.begin_helloasso_state(actor,a,'sandbox',callback,hash,proof)
  then raise exception 'Valid initiation refused'; end if;
  if pilotoki_payment_private.begin_helloasso_state(actor,a,'sandbox',callback,hash,proof)
  then raise exception 'Duplicate state accepted'; end if;
  if pilotoki_payment_private.consume_authorized_helloasso_state(other_actor,a,'sandbox',callback,hash) is not null
  then raise exception 'Foreign actor consumed state'; end if;
  if pilotoki_payment_private.consume_authorized_helloasso_state(actor,a,'production',callback,hash) is not null
  then raise exception 'Cross-environment consumption'; end if;
  update public.club_role_permissions set permission_key='settings.manage'
    where role_id='10000000-0000-0000-0000-000000000001' and permission_key='payments.manage';
  if pilotoki_payment_private.consume_authorized_helloasso_state(actor,a,'sandbox',callback,hash) is not null
  then raise exception 'Revoked actor consumed state'; end if;
  if pilotoki_payment_private.get_helloasso_connection_status(actor,a,'sandbox') is not null
  then raise exception 'Revoked actor read status'; end if;
  update public.club_role_permissions set permission_key='payments.manage'
    where role_id='10000000-0000-0000-0000-000000000001' and permission_key='settings.manage';
  if pilotoki_payment_private.consume_authorized_helloasso_state(actor,a,'sandbox',callback,hash) is distinct from proof
  then raise exception 'Valid state consumption failed'; end if;
  if pilotoki_payment_private.consume_authorized_helloasso_state(actor,a,'sandbox',callback,hash) is not null
  then raise exception 'State replay accepted'; end if;

  insert into pilotoki_payment_private.helloasso_connections
    (club_id,environment,organization_slug,credential_ref,verified_at,cash_in_compliance,charges_enabled,refunds_enabled)
  values (a,'sandbox','ci-a',ref,now(),'eligible',true,true);
  insert into pilotoki_payment_private.helloasso_credentials
    (credential_ref,key_version,nonce,ciphertext,access_expires_at,refresh_expires_at)
  values (ref,'ci-v1',repeat('A',16),repeat('B',32),now()+interval '30 minutes',now()+interval '1 day');
  if pilotoki_payment_private.resolve_helloasso_connection_target(actor,a,'sandbox') is distinct from jsonb_build_object('kind','existing','organizationSlug','ci-a','credentialRef',ref,'revision',1)
  then raise exception 'Existing target incorrect or private fields disclosed'; end if;
  if pilotoki_payment_private.resolve_helloasso_connection_target(actor,a,'production') is distinct from jsonb_build_object('kind','first')
  then raise exception 'Sandbox target leaked into production'; end if;
  status := pilotoki_payment_private.get_helloasso_connection_status(actor,a,'sandbox');
  if status is distinct from jsonb_build_object('connected',true,'compliance','eligible','chargesEnabled',true,'refundsEnabled',true)
  then raise exception 'Unexpected status or private field disclosed'; end if;
  if pilotoki_payment_private.get_helloasso_connection_status(actor,a,'production') is distinct from expected
  then raise exception 'Sandbox connection leaked into production'; end if;
  update pilotoki_payment_private.helloasso_credentials set reconnect_required=true where credential_ref=ref;
  status := pilotoki_payment_private.get_helloasso_connection_status(actor,a,'sandbox');
  if status is distinct from jsonb_build_object('connected',false,'compliance','eligible','chargesEnabled',false,'refundsEnabled',false)
  then raise exception 'Reconnect-required state exposes financial capabilities'; end if;
end;
$check$;
reset role;
do $check$
declare
  endpoint regprocedure;
begin
  foreach endpoint in array array[
    'pilotoki_payment_private.resolve_helloasso_connection_target(uuid,uuid,text)'::regprocedure,
    'pilotoki_payment_private.begin_helloasso_state(uuid,uuid,text,text,text,jsonb)'::regprocedure,
    'pilotoki_payment_private.get_helloasso_connection_status(uuid,uuid,text)'::regprocedure,
    'pilotoki_payment_private.consume_authorized_helloasso_state(uuid,uuid,text,text,text)'::regprocedure
  ] loop
    if has_function_privilege('anon',endpoint,'EXECUTE')
      or has_function_privilege('authenticated',endpoint,'EXECUTE')
      or not has_function_privilege('service_role',endpoint,'EXECUTE')
    then raise exception 'Unexpected server endpoint permission: %',endpoint; end if;
  end loop;
end;
$check$;
rollback;
