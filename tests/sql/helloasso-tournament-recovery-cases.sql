-- Synthetic read-only recovery tests.
begin;
insert into public.tournaments(id,club_id) values
 ('55000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000002');
insert into public.tournament_teams(id,tournament_id,submitted_by,registration_price_cents)
values ('65000000-0000-0000-0000-000000000001','55000000-0000-0000-0000-000000000001',
 '20000000-0000-0000-0000-000000000004',3000);
set local role service_role;
do $$
declare
  club uuid := '00000000-0000-0000-0000-000000000002';
  other_club uuid := '00000000-0000-0000-0000-000000000001';
  tour uuid := '55000000-0000-0000-0000-000000000001';
  team uuid := '65000000-0000-0000-0000-000000000001';
  actor uuid := '20000000-0000-0000-0000-000000000004';
  other_actor uuid := '20000000-0000-0000-0000-000000000003';
  cred uuid := gen_random_uuid();
  attempt uuid;
  result jsonb;
begin
  insert into pilotoki_payment_private.helloasso_connections
    (club_id,environment,organization_slug,credential_ref,verified_at,charges_enabled,cash_in_compliance)
  values(club,'production','ci-recovery',cred,now(),true,'eligible');
  insert into pilotoki_payment_private.helloasso_credentials
    (credential_ref,key_version,nonce,ciphertext,access_expires_at,refresh_expires_at)
  values(cred,'ci-v1',repeat('A',16),repeat('B',32),now()+interval '20 minutes',now()+interval '1 day');
  insert into pilotoki_payment_private.activity_preferences(club_id,environment,activity,provider)
    values(club,'production','tournament','helloasso');
  result:=pilotoki_payment_private.prepare_helloasso_tournament_checkout(actor,team,'production');
  attempt:=(result->>'attempt_id')::uuid;
  if not pilotoki_payment_private.save_helloasso_tournament_checkout(attempt,'production','ci-recovery',987654,'https://www.helloasso.com/checkout/987654')
  then raise exception 'Fixture checkout not saved'; end if;
  result:=pilotoki_payment_private.load_helloasso_recovery_attempt(actor,team,'production');
  if result->>'attempt_id' is distinct from attempt::text
    or result->>'checkout_intent_id' is distinct from '987654'
    or result->>'status' is distinct from 'open'
    or result->>'club_id' is distinct from club::text
    or result ? 'ciphertext'
  then raise exception 'Invalid recovery attempt'; end if;
  if pilotoki_payment_private.load_helloasso_recovery_attempt(other_actor,team,'production') is not null
    or pilotoki_payment_private.load_helloasso_recovery_attempt(actor,team,'sandbox') is not null
    or pilotoki_payment_private.load_helloasso_recovery_attempt(actor,gen_random_uuid(),'production') is not null
  then raise exception 'Unauthorized recovery attempt exposed'; end if;
  update public.tournaments set registration_open=false where id=tour;
  update pilotoki_payment_private.helloasso_connections set charges_enabled=false where credential_ref=cred;
  if pilotoki_payment_private.load_helloasso_recovery_attempt(actor,team,'production') is null
    or pilotoki_payment_private.load_helloasso_inspection_credential(attempt,club,'production','ci-recovery',cred,987654)
      is distinct from jsonb_build_object('key_version','ci-v1','nonce',repeat('A',16),'ciphertext',repeat('B',32))
  then raise exception 'Historical checkout cannot be inspected'; end if;
  if pilotoki_payment_private.load_helloasso_inspection_credential(attempt,other_club,'production','ci-recovery',cred,987654) is not null
    or pilotoki_payment_private.load_helloasso_inspection_credential(attempt,club,'sandbox','ci-recovery',cred,987654) is not null
    or pilotoki_payment_private.load_helloasso_inspection_credential(attempt,club,'production','other-club',cred,987654) is not null
    or pilotoki_payment_private.load_helloasso_inspection_credential(attempt,club,'production','ci-recovery',cred,987655) is not null
    or pilotoki_payment_private.load_helloasso_inspection_credential(attempt,club,'production','ci-recovery',gen_random_uuid(),987654) is not null
  then raise exception 'Incorrect inspection scope'; end if;
  update pilotoki_payment_private.helloasso_credentials set reconnect_required=true where credential_ref=cred;
  if pilotoki_payment_private.load_helloasso_inspection_credential(attempt,club,'production','ci-recovery',cred,987654) is not null
  then raise exception 'Revoked token exposed'; end if;
end;
$$;
reset role;
do $$
begin
  if has_function_privilege('authenticated','pilotoki_payment_private.load_helloasso_recovery_attempt(uuid,uuid,text)','EXECUTE')
    or has_function_privilege('anon','pilotoki_payment_private.load_helloasso_recovery_attempt(uuid,uuid,text)','EXECUTE')
    or has_function_privilege('authenticated','pilotoki_payment_private.load_helloasso_inspection_credential(uuid,uuid,text,text,uuid,bigint)','EXECUTE')
    or has_function_privilege('anon','pilotoki_payment_private.load_helloasso_inspection_credential(uuid,uuid,text,text,uuid,bigint)','EXECUTE')
  then raise exception 'Recovery RPC exposed'; end if;
end;
$$;
rollback;
