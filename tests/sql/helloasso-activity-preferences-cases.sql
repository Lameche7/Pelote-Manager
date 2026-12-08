begin;
insert into public.club_role_permissions(role_id,permission_key)
values ('10000000-0000-0000-0000-000000000001','payments.manage');
grant select, update on public.club_memberships, public.club_role_permissions to service_role;
set local role service_role;
do $$
declare
  a uuid := '00000000-0000-0000-0000-000000000001';
  b uuid := '00000000-0000-0000-0000-000000000002';
  actor uuid := '20000000-0000-0000-0000-000000000001';
  cred uuid := gen_random_uuid();
begin
  if pilotoki_payment_private.get_activity_payment_preferences(actor,a,'sandbox') is distinct from '{}'::jsonb
    or pilotoki_payment_private.get_activity_payment_preferences(actor,b,'sandbox') is not null
    or pilotoki_payment_private.get_activity_payment_preferences(actor,a,'invalid') is not null
  then raise exception 'Preference read scope incorrect'; end if;
  if pilotoki_payment_private.set_sandbox_activity_payment_preference(actor,a,'tournament','helloasso')
  then raise exception 'Unconnected preference accepted'; end if;
  insert into pilotoki_payment_private.helloasso_connections
    (club_id,environment,organization_slug,credential_ref,verified_at,charges_enabled,cash_in_compliance)
  values(a,'sandbox','ci-preferences',cred,now(),true,'eligible');
  insert into pilotoki_payment_private.helloasso_credentials
    (credential_ref,key_version,nonce,ciphertext,access_expires_at,refresh_expires_at)
  values(cred,'ci-v1',repeat('A',16),repeat('B',32),now()+interval '20 minutes',now()+interval '1 day');
  if pilotoki_payment_private.set_sandbox_activity_payment_preference(actor,b,'tournament','helloasso')
    or pilotoki_payment_private.set_sandbox_activity_payment_preference(actor,a,'licence','helloasso')
    or pilotoki_payment_private.set_sandbox_activity_payment_preference(actor,a,'reservation','helloasso')
    or pilotoki_payment_private.set_sandbox_activity_payment_preference(actor,a,'tournament','stripe')
  then raise exception 'Unsupported route accepted'; end if;
  if not pilotoki_payment_private.set_sandbox_activity_payment_preference(actor,a,'tournament','helloasso')
    or not pilotoki_payment_private.set_sandbox_activity_payment_preference(actor,a,'tournament','helloasso')
  then raise exception 'Sandbox preference write failed'; end if;
  if pilotoki_payment_private.get_activity_payment_preferences(actor,a,'sandbox') is distinct from '{"tournament":"helloasso"}'::jsonb
    or pilotoki_payment_private.get_activity_payment_preferences(actor,a,'production') is distinct from '{}'::jsonb
  then raise exception 'Environment isolation failed'; end if;
  update pilotoki_payment_private.helloasso_credentials set reconnect_required=true where credential_ref=cred;
  if pilotoki_payment_private.set_sandbox_activity_payment_preference(actor,a,'tournament','helloasso')
  then raise exception 'Reconnect-required write accepted'; end if;
  update public.club_role_permissions set permission_key='settings.manage'
    where role_id='10000000-0000-0000-0000-000000000001' and permission_key='payments.manage';
  if pilotoki_payment_private.get_activity_payment_preferences(actor,a,'sandbox') is not null
    or pilotoki_payment_private.set_sandbox_activity_payment_preference(actor,a,'tournament','helloasso')
  then raise exception 'Revoked permission accepted'; end if;
end;
$$;
reset role;
do $$
begin
  if has_function_privilege('authenticated','pilotoki_payment_private.get_activity_payment_preferences(uuid,uuid,text)','EXECUTE')
    or has_function_privilege('anon','pilotoki_payment_private.set_sandbox_activity_payment_preference(uuid,uuid,text,text)','EXECUTE')
    or has_function_privilege('authenticated','pilotoki_payment_private.set_sandbox_activity_payment_preference(uuid,uuid,text,text)','EXECUTE')
  then raise exception 'Private preference function exposed'; end if;
end;
$$;
rollback;
