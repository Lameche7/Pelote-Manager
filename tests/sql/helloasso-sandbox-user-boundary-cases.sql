begin;
do $$
declare
  fn record;
  role_name text;
begin
  if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='pilotoki_payment_private'
      and has_function_privilege('pilotoki_ha_sandbox_user',p.oid,'EXECUTE'))<>18
  then raise exception 'Unexpected user grant count'; end if;
  for fn in select p.oid,p.prosecdef,p.proconfig from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='pilotoki_payment_private'
      and has_function_privilege('pilotoki_ha_sandbox_user',p.oid,'EXECUTE')
  loop
    if not fn.prosecdef or not ('search_path=""'=any(fn.proconfig))
    then raise exception 'Unsafe entry configuration: %',fn.oid::regprocedure; end if;
    foreach role_name in array array['anon','authenticated','service_role','pilotoki_ha_sandbox_webhook','pilotoki_ha_sandbox_maintenance'] loop
      if has_function_privilege(role_name,fn.oid,'EXECUTE')
      then raise exception 'User service privilege leaked: %',role_name; end if;
    end loop;
  end loop;
end;
$$;
set local role pilotoki_ha_sandbox_user;
do $$
declare
  missing uuid := gen_random_uuid();
begin
  if pilotoki_payment_private.user_sandbox_ha_route(missing,missing) is not null
    or pilotoki_payment_private.user_sandbox_ha_dispatch(missing,missing) is not null
    or pilotoki_payment_private.user_sandbox_ha_return(missing,missing) is not null
    or pilotoki_payment_private.user_sandbox_ha_preferences(missing,missing) is not null
    or pilotoki_payment_private.user_sandbox_ha_recovery(missing,missing) is not null
    or pilotoki_payment_private.user_sandbox_ha_refund_sources(missing,missing,missing,missing) is not null
    or pilotoki_payment_private.user_sandbox_ha_refund_history(missing,missing,missing,missing) is not null
  then raise exception 'Unknown actor or transaction exposed'; end if;
  if pilotoki_payment_private.user_sandbox_ha_select(missing,missing)
    or pilotoki_payment_private.user_sandbox_ha_clear(missing,missing)
    or pilotoki_payment_private.user_sandbox_ha_save(missing,'fixture',1,'https://www.helloasso-sandbox.com/checkout/1')
    or pilotoki_payment_private.user_sandbox_ha_uncertain(missing,'fixture')
    or pilotoki_payment_private.user_sandbox_ha_refund_outcome(missing,missing,missing,'pending')
  then raise exception 'Unknown transaction accepted'; end if;
  -- A technical user must not be able to assume either background role.
  if pg_has_role(current_user,'pilotoki_ha_sandbox_webhook','MEMBER')
    or pg_has_role(current_user,'pilotoki_ha_sandbox_maintenance','MEMBER')
  then raise exception 'Background role membership exposed'; end if;
  -- No direct write or read of the payment ledger, even in sandbox.
  if has_table_privilege(current_user,'pilotoki_payment_private.helloasso_tournament_attempts','SELECT,INSERT,UPDATE,DELETE')
    or has_table_privilege(current_user,'pilotoki_payment_private.helloasso_tournament_refunds','SELECT,INSERT,UPDATE,DELETE')
    or has_table_privilege(current_user,'pilotoki_payment_private.helloasso_tournament_verification_queue','SELECT,INSERT,UPDATE,DELETE')
  then raise exception 'Direct payment ledger privilege exposed'; end if;
  if has_table_privilege(current_user,'pilotoki_payment_private.helloasso_credentials','SELECT')
    or has_function_privilege(current_user,'pilotoki_payment_private.prepare_helloasso_tournament_checkout(uuid,uuid,text)','EXECUTE')
    or has_function_privilege(current_user,'pilotoki_payment_private.confirm_sandbox_ha_payment(uuid,uuid,uuid,text,bigint,bigint,bigint,integer,bigint,uuid)','EXECUTE')
  then raise exception 'Underlying privilege exposed'; end if;
end;
$$;
-- Exercise successful calls through the restricted owners, not just missing IDs.
reset role;
select set_config('pilotoki.test_user_tour',gen_random_uuid()::text,true);
select set_config('pilotoki.test_user_team',gen_random_uuid()::text,true);
select set_config('pilotoki.test_user_team2',gen_random_uuid()::text,true);
select set_config('pilotoki.test_user_team3',gen_random_uuid()::text,true);
select set_config('pilotoki.test_user_attempt',gen_random_uuid()::text,true);
select set_config('pilotoki.test_user_attempt2',gen_random_uuid()::text,true);
do $$
declare
  club uuid:='00000000-0000-0000-0000-000000000002';
  actor uuid:='20000000-0000-0000-0000-000000000004';
  tour uuid:=current_setting('pilotoki.test_user_tour')::uuid;
  team uuid:=current_setting('pilotoki.test_user_team')::uuid;
  cred uuid;
  slug text;
begin
  insert into public.tournaments(id,club_id) values(tour,club);
  insert into public.tournament_teams(id,tournament_id,submitted_by,registration_price_cents)
    values(team,tour,actor,3000),
          (current_setting('pilotoki.test_user_team2')::uuid,tour,actor,3000),
          (current_setting('pilotoki.test_user_team3')::uuid,tour,actor,3000);
  select credential_ref,organization_slug into cred,slug
    from pilotoki_payment_private.helloasso_connections where club_id=club and environment='sandbox';
  if not found then
    cred:=gen_random_uuid();
    slug:='ci-user-boundary';
    insert into pilotoki_payment_private.helloasso_connections
      (club_id,environment,organization_slug,credential_ref,verified_at,charges_enabled,cash_in_compliance)
      values(club,'sandbox',slug,cred,now(),true,'eligible');
  else
    update pilotoki_payment_private.helloasso_connections
      set verified_at=now(),disconnected_at=null,charges_enabled=true,cash_in_compliance='eligible'
      where credential_ref=cred;
  end if;
  perform set_config('pilotoki.test_user_slug',slug,true);
  insert into pilotoki_payment_private.helloasso_credentials
    (credential_ref,key_version,nonce,ciphertext,access_expires_at,refresh_expires_at)
    values(cred,'ci-v1',repeat('A',16),repeat('B',32),now()+interval '20 minutes',now()+interval '1 day')
    on conflict (credential_ref) do update set
      key_version=excluded.key_version,nonce=excluded.nonce,ciphertext=excluded.ciphertext,
      access_expires_at=excluded.access_expires_at,refresh_expires_at=excluded.refresh_expires_at,
      reconnect_required=false,refresh_claim=null,refresh_started_at=null;
  insert into pilotoki_payment_private.activity_preferences(club_id,environment,activity,provider)
    values(club,'sandbox','tournament','helloasso')
    on conflict (club_id,environment,activity) do update set provider=excluded.provider;
  perform set_config('pilotoki.test_user_cred',cred::text,true);
  insert into pilotoki_payment_private.helloasso_tournament_attempts
    (id,club_id,tournament_id,team_id,environment,organization_slug,credential_ref,amount_cents)
    values(current_setting('pilotoki.test_user_attempt')::uuid,club,tour,team,'sandbox',slug,cred,3000),
          (current_setting('pilotoki.test_user_attempt2')::uuid,club,tour,current_setting('pilotoki.test_user_team2')::uuid,'sandbox',slug,cred,3000);
end;
$$;
set local role pilotoki_ha_sandbox_user;
do $$
declare
  actor uuid:='20000000-0000-0000-0000-000000000004';
  team uuid:=current_setting('pilotoki.test_user_team')::uuid;
  attempt uuid:=current_setting('pilotoki.test_user_attempt')::uuid;
  uncertain_attempt uuid:=current_setting('pilotoki.test_user_attempt2')::uuid;
  url text:='https://www.helloasso-sandbox.com/checkout/998799';
  club uuid:='00000000-0000-0000-0000-000000000002';
  new_team uuid:=current_setting('pilotoki.test_user_team3')::uuid;
  cred uuid:=current_setting('pilotoki.test_user_cred')::uuid;
  slug text:=current_setting('pilotoki.test_user_slug');
  prepared jsonb;
  repeated jsonb;
  new_attempt uuid;
begin
  begin
    perform pilotoki_payment_private.user_sandbox_ha_prepare(gen_random_uuid(),new_team);
    raise exception 'Another player could prepare checkout';
  exception when insufficient_privilege then null;
  end;
  prepared:=pilotoki_payment_private.user_sandbox_ha_prepare(actor,new_team);
  new_attempt:=(prepared->>'attempt_id')::uuid;
  if new_attempt is null or prepared->>'action' is distinct from 'create'
    or prepared->>'club_id' is distinct from club::text
    or prepared->>'team_id' is distinct from new_team::text
    or prepared->>'environment' is distinct from 'sandbox'
    or prepared->>'amount_cents' is distinct from '3000'
  then raise exception 'Restricted checkout preparation failed: %',prepared; end if;
  repeated:=pilotoki_payment_private.user_sandbox_ha_prepare(actor,new_team);
  if repeated->>'action' is distinct from 'reconcile'
    or repeated->>'attempt_id' is distinct from new_attempt::text
  then raise exception 'Restricted checkout preparation duplicated attempt'; end if;
  if pilotoki_payment_private.user_sandbox_ha_checkout_key(new_attempt,club,slug,cred)
    is distinct from jsonb_build_object('key_version','ci-v1','nonce',repeat('A',16),'ciphertext',repeat('B',32))
  then raise exception 'Restricted checkout credential lookup failed'; end if;
  if pilotoki_payment_private.user_sandbox_ha_checkout_key(new_attempt,gen_random_uuid(),slug,cred) is not null
    or pilotoki_payment_private.user_sandbox_ha_checkout_key(new_attempt,club,slug,gen_random_uuid()) is not null
  then raise exception 'Restricted checkout credential scope leak'; end if;
  if pilotoki_payment_private.user_sandbox_ha_return(actor,attempt)->>'status' is distinct from 'pending_verification'
    or pilotoki_payment_private.user_sandbox_ha_recovery(actor,team)->>'attempt_id' is distinct from attempt::text
    or pilotoki_payment_private.user_sandbox_ha_return(gen_random_uuid(),attempt) is not null
    or pilotoki_payment_private.user_sandbox_ha_recovery(gen_random_uuid(),team) is not null
  then raise exception 'Restricted return or recovery scope failed'; end if;
  if pilotoki_payment_private.user_sandbox_ha_save(attempt,'wrong-club',998799,url)
  then raise exception 'Wrong beneficiary accepted'; end if;
  if not pilotoki_payment_private.user_sandbox_ha_save(attempt,current_setting('pilotoki.test_user_slug'),998799,url)
    or not pilotoki_payment_private.user_sandbox_ha_save(attempt,current_setting('pilotoki.test_user_slug'),998799,url)
  then raise exception 'Restricted checkout persistence failed'; end if;
  if pilotoki_payment_private.user_sandbox_ha_save(attempt,current_setting('pilotoki.test_user_slug'),998798,url)
    or pilotoki_payment_private.user_sandbox_ha_uncertain(attempt,current_setting('pilotoki.test_user_slug'))
  then raise exception 'Persisted checkout changed'; end if;
  if not pilotoki_payment_private.user_sandbox_ha_uncertain(uncertain_attempt,current_setting('pilotoki.test_user_slug'))
    or pilotoki_payment_private.user_sandbox_ha_save(uncertain_attempt,current_setting('pilotoki.test_user_slug'),998797,url)
  then raise exception 'Restricted uncertain transition failed'; end if;
  if pilotoki_payment_private.user_sandbox_ha_return(actor,attempt)->>'status' is distinct from 'pending_verification'
    or pilotoki_payment_private.user_sandbox_ha_recovery(actor,team)->>'status' is distinct from 'open'
  then raise exception 'Checkout response incorrectly confirmed or lost'; end if;
end;
$$;
rollback;
