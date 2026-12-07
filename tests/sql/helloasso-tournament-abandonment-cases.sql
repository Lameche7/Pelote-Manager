-- Synthetic final abandonment evidence; no live provider call.
-- Run as database owner because application execution is deliberately revoked.
begin;
insert into public.tournaments(id,club_id) values
 ('56000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000002');
insert into public.tournament_teams(id,tournament_id,submitted_by,registration_price_cents)
values ('66000000-0000-0000-0000-000000000001','56000000-0000-0000-0000-000000000001',
 '20000000-0000-0000-0000-000000000004',3000);
do $$
declare
  club uuid := '00000000-0000-0000-0000-000000000002';
  tour uuid := '56000000-0000-0000-0000-000000000001';
  team uuid := '66000000-0000-0000-0000-000000000001';
  actor uuid := '20000000-0000-0000-0000-000000000004';
  cred uuid := gen_random_uuid();
  attempt uuid;
  result jsonb;
  signature text := 'pilotoki_payment_private.release_helloasso_abandoned_checkout(uuid,uuid,uuid,text,text,bigint,timestamptz,boolean)';
begin
  if has_function_privilege('service_role',signature,'EXECUTE')
    or has_function_privilege('authenticated',signature,'EXECUTE')
    or has_function_privilege('anon',signature,'EXECUTE')
  then raise exception 'Abandonment transition enabled prematurely'; end if;
  insert into pilotoki_payment_private.helloasso_connections
    (club_id,environment,organization_slug,credential_ref,verified_at,charges_enabled,cash_in_compliance)
  values(club,'production','ci-abandonment',cred,now(),true,'eligible');
  insert into pilotoki_payment_private.helloasso_credentials
    (credential_ref,key_version,nonce,ciphertext,access_expires_at,refresh_expires_at)
  values(cred,'ci-v1',repeat('A',16),repeat('B',32),now()+interval '20 minutes',now()+interval '1 day');
  insert into pilotoki_payment_private.activity_preferences(club_id,environment,activity,provider)
    values(club,'production','tournament','helloasso');
  insert into pilotoki_payment_private.helloasso_tournament_attempts
    (club_id,tournament_id,team_id,environment,organization_slug,credential_ref,amount_cents,created_at)
  values(club,tour,team,'production','ci-abandonment',cred,3000,now()-interval '1 hour')
  returning id into attempt;
  if not pilotoki_payment_private.save_helloasso_tournament_checkout(attempt,'production','ci-abandonment',987656,'https://www.helloasso.com/checkout/987656')
  then raise exception 'Fixture checkout not saved'; end if;
  if pilotoki_payment_private.release_helloasso_abandoned_checkout(attempt,team,club,'production','ci-abandonment',987656,clock_timestamp(),false)
    or pilotoki_payment_private.release_helloasso_abandoned_checkout(attempt,team,club,'production','ci-abandonment',987656,now()-interval '2 minutes',true)
    or pilotoki_payment_private.release_helloasso_abandoned_checkout(attempt,team,club,'production','ci-abandonment',987656,now()+interval '2 minutes',true)
    or pilotoki_payment_private.release_helloasso_abandoned_checkout(attempt,team,club,'production','ci-abandonment',987657,clock_timestamp(),true)
    or pilotoki_payment_private.release_helloasso_abandoned_checkout(attempt,team,club,'sandbox','ci-abandonment',987656,clock_timestamp(),true)
  then raise exception 'Invalid abandonment accepted'; end if;
  result:=pilotoki_payment_private.prepare_helloasso_tournament_checkout(actor,team,'production');
  if result->>'action' is distinct from 'reconcile' then raise exception 'Original attempt not retained'; end if;
  if not pilotoki_payment_private.release_helloasso_abandoned_checkout(attempt,team,club,'production','ci-abandonment',987656,clock_timestamp(),true)
  then raise exception 'Confirmed synthetic abandonment rejected'; end if;
  if pilotoki_payment_private.release_helloasso_abandoned_checkout(attempt,team,club,'production','ci-abandonment',987656,clock_timestamp(),true)
  then raise exception 'Abandonment released twice'; end if;
  result:=pilotoki_payment_private.prepare_helloasso_tournament_checkout(actor,team,'production');
  if result->>'action' is distinct from 'create'
    or result->>'attempt_id'=attempt::text
    or result->>'amount_cents' is distinct from '3000'
  then raise exception 'Replacement attempt incorrect'; end if;
  if not exists(select 1 from pilotoki_payment_private.helloasso_tournament_attempts
    where id=attempt and status='expired' and checkout_intent_id=987656 and team_id=team)
  then raise exception 'Historical attempt lost'; end if;
  result:=pilotoki_payment_private.prepare_helloasso_tournament_checkout(actor,team,'production');
  if result->>'action' is distinct from 'reconcile'
  then raise exception 'Duplicate replacement allowed'; end if;
end;
$$;
rollback;
