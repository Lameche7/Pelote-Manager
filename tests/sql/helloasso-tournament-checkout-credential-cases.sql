-- Synthetic checkout credential isolation tests.
begin;
insert into public.tournaments(id,club_id) values
 ('54000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000002');
insert into public.tournament_teams(id,tournament_id,submitted_by,registration_price_cents)
values ('64000000-0000-0000-0000-000000000001','54000000-0000-0000-0000-000000000001',
 '20000000-0000-0000-0000-000000000004',3000);
set local role service_role;
do $$
declare
  club uuid := '00000000-0000-0000-0000-000000000002';
  other_club uuid := '00000000-0000-0000-0000-000000000001';
  tour uuid := '54000000-0000-0000-0000-000000000001';
  team uuid := '64000000-0000-0000-0000-000000000001';
  cred uuid := gen_random_uuid();
  attempt uuid;
  envelope jsonb;
begin
  insert into pilotoki_payment_private.helloasso_connections
    (club_id,environment,organization_slug,credential_ref,verified_at,charges_enabled,cash_in_compliance)
  values(club,'production','ci-credential',cred,now(),true,'eligible');
  insert into pilotoki_payment_private.helloasso_credentials
    (credential_ref,key_version,nonce,ciphertext,access_expires_at,refresh_expires_at)
  values(cred,'ci-v1',repeat('A',16),repeat('B',32),now()+interval '20 minutes',now()+interval '1 day');
  insert into pilotoki_payment_private.activity_preferences(club_id,environment,activity,provider)
    values(club,'production','tournament','helloasso');
  insert into pilotoki_payment_private.helloasso_tournament_attempts
    (club_id,tournament_id,team_id,environment,organization_slug,credential_ref,amount_cents)
  values(club,tour,team,'production','ci-credential',cred,3000)
  returning id into attempt;
  envelope:=pilotoki_payment_private.load_helloasso_checkout_credential(attempt,club,'production','ci-credential',cred);
  if envelope is distinct from jsonb_build_object('key_version','ci-v1','nonce',repeat('A',16),'ciphertext',repeat('B',32))
  then raise exception 'Expected encrypted envelope missing'; end if;
  if pilotoki_payment_private.load_helloasso_checkout_credential(attempt,other_club,'production','ci-credential',cred) is not null
    or pilotoki_payment_private.load_helloasso_checkout_credential(attempt,club,'sandbox','ci-credential',cred) is not null
    or pilotoki_payment_private.load_helloasso_checkout_credential(attempt,club,'production','ci-race',cred) is not null
    or pilotoki_payment_private.load_helloasso_checkout_credential(attempt,club,'production','ci-credential',gen_random_uuid()) is not null
    or pilotoki_payment_private.load_helloasso_checkout_credential(gen_random_uuid(),club,'production','ci-credential',cred) is not null
  then raise exception 'Incorrect scope leaked credential'; end if;
  update pilotoki_payment_private.helloasso_credentials set reconnect_required=true where credential_ref=cred;
  if pilotoki_payment_private.load_helloasso_checkout_credential(attempt,club,'production','ci-credential',cred) is not null
  then raise exception 'Disconnected credential exposed'; end if;
  update pilotoki_payment_private.helloasso_credentials set reconnect_required=false,refresh_claim=gen_random_uuid(),refresh_started_at=now() where credential_ref=cred;
  if pilotoki_payment_private.load_helloasso_checkout_credential(attempt,club,'production','ci-credential',cred) is not null
  then raise exception 'Refreshing credential exposed'; end if;
  update pilotoki_payment_private.helloasso_credentials set refresh_claim=null,refresh_started_at=null,access_expires_at=now()-interval '1 minute' where credential_ref=cred;
  if pilotoki_payment_private.load_helloasso_checkout_credential(attempt,club,'production','ci-credential',cred) is not null
  then raise exception 'Expired credential exposed'; end if;
  update pilotoki_payment_private.helloasso_credentials set access_expires_at=now()+interval '20 minutes' where credential_ref=cred;
  perform pilotoki_payment_private.mark_helloasso_checkout_uncertain(attempt,'production','ci-credential');
  if pilotoki_payment_private.load_helloasso_checkout_credential(attempt,club,'production','ci-credential',cred) is not null
  then raise exception 'Uncertain attempt allowed token reuse'; end if;
end;
$$;
reset role;
do $$
begin
  if has_function_privilege('anon','pilotoki_payment_private.load_helloasso_checkout_credential(uuid,uuid,text,text,uuid)','EXECUTE')
    or has_function_privilege('authenticated','pilotoki_payment_private.load_helloasso_checkout_credential(uuid,uuid,text,text,uuid)','EXECUTE')
  then raise exception 'Credential lookup exposed'; end if;
end;
$$;
rollback;
