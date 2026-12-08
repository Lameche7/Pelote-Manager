-- Isolated checkout tests. No payment provider requests.
begin;
insert into public.tournaments(id,club_id) values
 ('52000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000002');
insert into public.tournament_teams(id,tournament_id,submitted_by,registration_price_cents)
select ('62000000-0000-0000-0000-00000000000'||n)::uuid,
 '52000000-0000-0000-0000-000000000001',
 '20000000-0000-0000-0000-000000000004',3000
from generate_series(1,4) n;
set local role service_role;
do $$
declare
  club uuid := '00000000-0000-0000-0000-000000000002';
  tour uuid := '52000000-0000-0000-0000-000000000001';
  actor uuid := '20000000-0000-0000-0000-000000000004';
  other_actor uuid := '20000000-0000-0000-0000-000000000003';
  team uuid := '62000000-0000-0000-0000-000000000001';
  team2 uuid := '62000000-0000-0000-0000-000000000002';
  team3 uuid := '62000000-0000-0000-0000-000000000003';
  team4 uuid := '62000000-0000-0000-0000-000000000004';
  cred uuid := gen_random_uuid();
  first_result jsonb;
  second_result jsonb;
begin
  insert into pilotoki_payment_private.helloasso_connections
    (club_id,environment,organization_slug,credential_ref,verified_at,charges_enabled,cash_in_compliance)
  values(club,'production','ci-checkout',cred,now(),true,'eligible');
  insert into pilotoki_payment_private.helloasso_credentials
    (credential_ref,key_version,nonce,ciphertext,access_expires_at,refresh_expires_at)
  values(cred,'ci-v1',repeat('A',16),repeat('A',32),now()+interval '20 minutes',now()+interval '1 day');
  begin
    perform pilotoki_payment_private.prepare_helloasso_tournament_checkout(other_actor,team,'production');
    raise exception 'Wrong actor accepted';
  exception when insufficient_privilege then null; end;
  begin
    perform pilotoki_payment_private.prepare_helloasso_tournament_checkout(actor,team,'production');
    raise exception 'Missing preference accepted';
  exception when invalid_parameter_value then null; end;
  insert into pilotoki_payment_private.activity_preferences(club_id,environment,activity,provider)
    values(club,'production','tournament','helloasso');
  insert into public.tournament_manual_receipts(club_id,tournament_id,team_id,amount_cents)
    values(club,tour,team,1000);
  first_result:=pilotoki_payment_private.prepare_helloasso_tournament_checkout(actor,team,'production');
  if first_result->>'action' is distinct from 'create'
    or first_result->>'amount_cents' is distinct from '2000'
    or first_result->>'club_id' is distinct from club::text
    or first_result->>'organization_slug' is distinct from 'ci-checkout'
  then raise exception 'Incorrect checkout preparation'; end if;
  second_result:=pilotoki_payment_private.prepare_helloasso_tournament_checkout(actor,team,'production');
  if second_result->>'action' is distinct from 'reconcile'
    or second_result->>'attempt_id' is distinct from first_result->>'attempt_id'
  then raise exception 'Duplicate checkout preparation'; end if;
  update pilotoki_payment_private.helloasso_credentials set reconnect_required=true where credential_ref=cred;
  begin
    perform pilotoki_payment_private.prepare_helloasso_tournament_checkout(actor,team2,'production');
    raise exception 'Unavailable connection accepted';
  exception when invalid_parameter_value then null; end;
  update pilotoki_payment_private.helloasso_credentials set reconnect_required=false where credential_ref=cred;
  insert into public.tournament_manual_receipts(club_id,tournament_id,team_id,amount_cents)
    values(club,tour,team2,3000);
  begin
    perform pilotoki_payment_private.prepare_helloasso_tournament_checkout(actor,team2,'production');
    raise exception 'Fully paid team accepted';
  exception when invalid_parameter_value then null; end;
  insert into public.tournament_payment_refunds(club_id,tournament_id,team_id,status)
    values(club,tour,team3,'pending');
  begin
    perform pilotoki_payment_private.prepare_helloasso_tournament_checkout(actor,team3,'production');
    raise exception 'Pending refund accepted';
  exception when invalid_parameter_value then null; end;
  update public.tournaments set registration_open=false where id=tour;
  begin
    perform pilotoki_payment_private.prepare_helloasso_tournament_checkout(actor,team4,'production');
    raise exception 'Closed tournament accepted';
  exception when invalid_parameter_value then null; end;
end;
$$;
rollback;
