-- Synthetic routing fixtures, rolled back after assertions.
begin;
do $$
declare
  club uuid:='00000000-0000-0000-0000-000000000002';
  actor uuid:='20000000-0000-0000-0000-000000000004';
  tour uuid:=gen_random_uuid();
  team uuid:=gen_random_uuid();
  stripe_team uuid:=gen_random_uuid();
  live_team uuid:=gen_random_uuid();
  cred uuid:=gen_random_uuid();
  other_tour uuid:=gen_random_uuid();
  other_team uuid:=gen_random_uuid();
  other_actor uuid:='20000000-0000-0000-0000-000000000001';
  stale_team uuid:=gen_random_uuid();
  result jsonb;
  signature text:='pilotoki_payment_private.resolve_sandbox_tournament_payment_route(uuid,uuid)';
begin
  if has_function_privilege('authenticated',signature,'EXECUTE')
    or has_function_privilege('anon',signature,'EXECUTE')
    or has_function_privilege('service_role',signature,'EXECUTE')
  then raise exception 'Routing exposed prematurely'; end if;
  insert into public.tournaments(id,club_id) values(tour,club),
    (other_tour,'00000000-0000-0000-0000-000000000001');
  insert into public.tournament_teams(id,tournament_id,submitted_by,registration_price_cents)
    values(other_team,other_tour,other_actor,3000);
  insert into public.tournament_teams(id,tournament_id,submitted_by,registration_price_cents)
    values(team,tour,actor,3000),(stripe_team,tour,actor,3000),(live_team,tour,actor,3000);
  if pilotoki_payment_private.resolve_sandbox_tournament_payment_route(gen_random_uuid(),team) is not null
    or pilotoki_payment_private.resolve_sandbox_tournament_payment_route(actor,gen_random_uuid()) is not null
  then raise exception 'Unauthorized route exposed'; end if;
  result:=pilotoki_payment_private.resolve_sandbox_tournament_payment_route(actor,team);
  if result is distinct from '{"route":"blocked","reason":"not_configured"}'::jsonb
  then raise exception 'Missing preference accepted: %',result; end if;
  insert into pilotoki_payment_private.activity_preferences(club_id,environment,activity,provider)
    values(club,'sandbox','tournament','helloasso');
  result:=pilotoki_payment_private.resolve_sandbox_tournament_payment_route(actor,team);
  if result is distinct from '{"route":"blocked","reason":"connection_unavailable"}'::jsonb
  then raise exception 'Missing connection accepted: %',result; end if;
  insert into pilotoki_payment_private.helloasso_connections
    (club_id,environment,organization_slug,credential_ref,verified_at,charges_enabled,cash_in_compliance)
    values(club,'sandbox','ci-player-route',cred,now(),true,'eligible');
  insert into pilotoki_payment_private.helloasso_credentials
    (credential_ref,key_version,nonce,ciphertext,access_expires_at,refresh_expires_at)
    values(cred,'ci-v1',repeat('A',16),repeat('B',32),now()+interval '20 minutes',now()+interval '1 day');
  result:=pilotoki_payment_private.resolve_sandbox_tournament_payment_route(actor,team);
  if result is distinct from '{"route":"helloasso","action":"start"}'::jsonb
  then raise exception 'Eligible route unavailable: %',result; end if;
  if pilotoki_payment_private.resolve_sandbox_tournament_payment_dispatch(other_actor,other_team) is distinct from '{"route":"stripe"}'::jsonb
    or pilotoki_payment_private.resolve_sandbox_tournament_payment_dispatch(actor,team) is distinct from '{"route":"helloasso","action":"start"}'::jsonb
    or pilotoki_payment_private.resolve_sandbox_tournament_payment_dispatch(actor,other_team) is not null
  then raise exception 'Mixed provider dispatch isolation failed'; end if;
  update pilotoki_payment_private.helloasso_credentials set reconnect_required=true where credential_ref=cred;
  result:=pilotoki_payment_private.resolve_sandbox_tournament_payment_route(actor,team);
  if result->>'reason' is distinct from 'connection_unavailable'
  then raise exception 'Reconnect ignored'; end if;
  update pilotoki_payment_private.helloasso_credentials set reconnect_required=false where credential_ref=cred;
  insert into public.club_stripe_connections(club_id,stripe_account_id,livemode,charges_enabled,verified_at)
    values(club,'acct_CIRouteSandbox',false,true,now());
  insert into public.tournament_stripe_payment_attempts(club_id,tournament_id,team_id,stripe_account_id,livemode,amount_cents)
    values(club,tour,stripe_team,'acct_CIRouteSandbox',false,3000);
  result:=pilotoki_payment_private.resolve_sandbox_tournament_payment_route(actor,stripe_team);
  if result is distinct from '{"route":"blocked","reason":"existing_stripe"}'::jsonb
  then raise exception 'Existing Stripe attempt ignored'; end if;
  if pilotoki_payment_private.resolve_sandbox_tournament_payment_dispatch(actor,stripe_team) is distinct from '{"route":"stripe"}'::jsonb
  then raise exception 'Original Stripe route lost'; end if;
  insert into public.tournament_manual_receipts(club_id,tournament_id,team_id,amount_cents)
    values(club,tour,live_team,3000);
  result:=pilotoki_payment_private.resolve_sandbox_tournament_payment_route(actor,live_team);
  if result is distinct from '{"route":"helloasso","action":"start"}'::jsonb
  then raise exception 'Live receipt leaked into sandbox routing'; end if;
  result:=pilotoki_payment_private.prepare_helloasso_tournament_checkout(actor,team,'sandbox');
  if result->>'action' is distinct from 'create' then raise exception 'Fixture preparation failed'; end if;
  insert into public.tournament_teams(id,tournament_id,submitted_by,registration_price_cents)
    values(stale_team,tour,actor,3000);
  create trigger guard_sandbox_stripe_provider_selection
    before insert on public.tournament_stripe_payment_attempts
    for each row execute function pilotoki_payment_private.guard_sandbox_stripe_provider_selection();
  begin
    insert into public.tournament_stripe_payment_attempts(club_id,tournament_id,team_id,stripe_account_id,livemode,amount_cents)
      values(club,tour,stale_team,'acct_CIRouteSandbox',false,3000);
    raise exception 'Stale Stripe checkout accepted';
  exception when check_violation then
    if sqlerrm<>'Selected provider is HelloAsso' then raise; end if;
  end;
  delete from pilotoki_payment_private.activity_preferences
    where club_id=club and environment='sandbox' and activity='tournament';
  if pilotoki_payment_private.load_helloasso_checkout_credential(
    (result->>'attempt_id')::uuid,club,'sandbox','ci-player-route',cred) is not null
  then raise exception 'Checkout token exposed after deactivation'; end if;
  insert into public.tournament_stripe_payment_attempts(club_id,tournament_id,team_id,stripe_account_id,livemode,amount_cents)
    values(club,tour,stale_team,'acct_CIRouteSandbox',false,3000);
  update public.tournaments set registration_open=false where id=tour;
  result:=pilotoki_payment_private.resolve_sandbox_tournament_payment_route(actor,team);
  if result is distinct from '{"route":"helloasso","action":"review"}'::jsonb
  then raise exception 'Existing HelloAsso payment lost after configuration change'; end if;
  if pilotoki_payment_private.resolve_sandbox_tournament_payment_dispatch(actor,team) is distinct from '{"route":"helloasso","action":"review"}'::jsonb
  then raise exception 'Original HelloAsso route lost'; end if;
  result:=pilotoki_payment_private.resolve_sandbox_tournament_payment_route(actor,live_team);
  if result->>'reason' is distinct from 'registration_unavailable'
  then raise exception 'Closed registration accepted'; end if;
end;
$$;
rollback;
