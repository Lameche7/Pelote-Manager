-- Synthetic lease scope checks. No external requests.
begin;
do $$
declare
  club uuid:='00000000-0000-0000-0000-000000000002';
  actor uuid:='20000000-0000-0000-0000-000000000004';
  tour uuid:=gen_random_uuid();
  team uuid:=gen_random_uuid();
  cred uuid;
  slug text;
  attempt uuid;
  claim uuid;
  gen bigint;
  result jsonb;
  signature text:='pilotoki_payment_private.load_sandbox_helloasso_verification_attempt(uuid,bigint,uuid)';
begin
  if has_function_privilege('authenticated',signature,'EXECUTE')
    or has_function_privilege('anon',signature,'EXECUTE')
    or has_function_privilege('service_role',signature,'EXECUTE')
  then raise exception 'Verification loader exposed prematurely'; end if;
  select credential_ref,organization_slug into cred,slug
    from pilotoki_payment_private.helloasso_connections
    where club_id=club and environment='sandbox';
  if not found then
    cred:=gen_random_uuid();
    slug:='ci-verification-scope';
    insert into pilotoki_payment_private.helloasso_connections
      (club_id,environment,organization_slug,credential_ref,verified_at,charges_enabled,cash_in_compliance)
      values(club,'sandbox',slug,cred,now(),true,'eligible');
  end if;
  insert into public.tournaments(id,club_id) values(tour,club);
  insert into public.tournament_teams(id,tournament_id,submitted_by,registration_price_cents)
    values(team,tour,actor,3000);
  insert into pilotoki_payment_private.helloasso_tournament_attempts
    (club_id,tournament_id,team_id,environment,organization_slug,credential_ref,amount_cents)
    values(club,tour,team,'sandbox',slug,cred,3000) returning id into attempt;
  if not pilotoki_payment_private.save_helloasso_tournament_checkout(attempt,'sandbox',slug,998801,'https://www.helloasso-sandbox.com/checkout/998801')
  then raise exception 'Fixture checkout unavailable'; end if;
  perform pilotoki_payment_private.enqueue_helloasso_tournament_verification(attempt,'sandbox','Payment');
  select c.claim_id,c.generation into claim,gen
    from pilotoki_payment_private.claim_helloasso_tournament_verification('sandbox',10) c
    where c.attempt_id=attempt;
  if claim is null then raise exception 'Missing fixture claim'; end if;
  result:=pilotoki_payment_private.load_sandbox_helloasso_verification_attempt(attempt,gen,claim);
  if result is distinct from jsonb_build_object(
    'attempt_id',attempt,'team_id',team,'club_id',club,'environment','sandbox',
    'organization_slug',slug,'checkout_intent_id',998801,'amount_cents',3000,'credential_ref',cred)
  then raise exception 'Incorrect attempt scope: %',result; end if;
  if pilotoki_payment_private.load_sandbox_helloasso_verification_attempt(attempt,gen,gen_random_uuid()) is not null
    or pilotoki_payment_private.load_sandbox_helloasso_verification_attempt(attempt,gen+1,claim) is not null
  then raise exception 'Wrong lease accepted'; end if;
  perform pilotoki_payment_private.enqueue_helloasso_tournament_verification(attempt,'sandbox','Order');
  if pilotoki_payment_private.load_sandbox_helloasso_verification_attempt(attempt,gen,claim) is not null
  then raise exception 'Superseded lease accepted'; end if;
  perform pilotoki_payment_private.finish_helloasso_tournament_verification(attempt,gen,claim,false);
  update pilotoki_payment_private.helloasso_tournament_verification_queue
    set next_check_at=clock_timestamp()-interval '1 second' where attempt_id=attempt;
  select c.claim_id,c.generation into claim,gen
    from pilotoki_payment_private.claim_helloasso_tournament_verification('sandbox',10) c
    where c.attempt_id=attempt;
  if pilotoki_payment_private.load_sandbox_helloasso_verification_attempt(attempt,gen,claim) is null
  then raise exception 'Replacement claim unavailable'; end if;
  update pilotoki_payment_private.helloasso_tournament_verification_queue
    set claim_until=clock_timestamp()-interval '1 second' where attempt_id=attempt;
  if pilotoki_payment_private.load_sandbox_helloasso_verification_attempt(attempt,gen,claim) is not null
  then raise exception 'Expired claim accepted'; end if;
end;
$$;
rollback;
