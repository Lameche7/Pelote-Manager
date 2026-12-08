-- Synthetic return lookup fixtures; no real checkout or provider call.
begin;
do $$
declare
  club uuid:='00000000-0000-0000-0000-000000000002';
  actor uuid:='20000000-0000-0000-0000-000000000004';
  tour uuid:=gen_random_uuid();
  team uuid:=gen_random_uuid();
  cred uuid:=gen_random_uuid();
  live_cred uuid;
  live_slug text;
  attempt uuid;
  live_attempt uuid;
  result jsonb;
  signature text:='pilotoki_payment_private.get_sandbox_tournament_payment_return(uuid,uuid)';
begin
  if has_function_privilege('authenticated',signature,'EXECUTE')
    or has_function_privilege('anon',signature,'EXECUTE')
    or has_function_privilege('service_role',signature,'EXECUTE')
  then raise exception 'Return lookup exposed prematurely'; end if;
  insert into public.tournaments(id,club_id) values(tour,club);
  insert into public.tournament_teams(id,tournament_id,submitted_by,registration_price_cents)
    values(team,tour,actor,3000);
  insert into pilotoki_payment_private.helloasso_connections
    (club_id,environment,organization_slug,credential_ref,verified_at,charges_enabled,cash_in_compliance)
    values(club,'sandbox','ci-return',cred,now(),true,'eligible');
  select credential_ref,organization_slug into live_cred,live_slug
    from pilotoki_payment_private.helloasso_connections where club_id=club and environment='production';
  if not found then
    live_cred:=gen_random_uuid();
    live_slug:='ci-return';
    insert into pilotoki_payment_private.helloasso_connections
      (club_id,environment,organization_slug,credential_ref,verified_at,charges_enabled,cash_in_compliance)
      values(club,'production',live_slug,live_cred,now(),true,'eligible');
  end if;
  insert into pilotoki_payment_private.helloasso_tournament_attempts
    (club_id,tournament_id,team_id,environment,organization_slug,credential_ref,amount_cents)
    values(club,tour,team,'sandbox','ci-return',cred,3000) returning id into attempt;
  insert into pilotoki_payment_private.helloasso_tournament_attempts
    (club_id,tournament_id,team_id,environment,organization_slug,credential_ref,amount_cents)
    values(club,tour,team,'production',live_slug,live_cred,3000) returning id into live_attempt;
  if pilotoki_payment_private.get_sandbox_tournament_payment_return(actor,live_attempt) is not null
    or pilotoki_payment_private.get_sandbox_tournament_payment_return(gen_random_uuid(),attempt) is not null
    or pilotoki_payment_private.get_sandbox_tournament_payment_return(actor,gen_random_uuid()) is not null
  then raise exception 'Return scope leak'; end if;
  result:=pilotoki_payment_private.get_sandbox_tournament_payment_return(actor,attempt);
  if result is distinct from jsonb_build_object('team_id',team,'tournament_id',tour,'status','pending_verification')
  then raise exception 'Creating payment incorrectly confirmed: %',result; end if;
  if not pilotoki_payment_private.save_helloasso_tournament_checkout(attempt,'sandbox','ci-return',998701,'https://www.helloasso-sandbox.com/checkout/998701')
  then raise exception 'Fixture checkout not saved'; end if;
  result:=pilotoki_payment_private.get_sandbox_tournament_payment_return(actor,attempt);
  if result->>'status' is distinct from 'pending_verification'
  then raise exception 'Checkout URL treated as payment'; end if;
  update pilotoki_payment_private.helloasso_tournament_attempts
    set status='paid',order_id=998702,payment_id=998703,paid_at=clock_timestamp()
    where id=attempt;
  result:=pilotoki_payment_private.get_sandbox_tournament_payment_return(actor,attempt);
  if result is distinct from jsonb_build_object('team_id',team,'tournament_id',tour,'status','confirmed')
  then raise exception 'Persisted payment not recognized: %',result; end if;
end;
$$;
rollback;
