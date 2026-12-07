-- Synthetic data; no provider calls.
begin;
insert into public.tournaments(id,club_id) values
 ('50000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000001');
insert into public.tournament_teams(id,tournament_id,submitted_by,registration_price_cents)
select ('60000000-0000-0000-0000-00000000000'||n)::uuid,
 '50000000-0000-0000-0000-000000000001',
 '20000000-0000-0000-0000-000000000003',3000
from generate_series(1,3) n;
set local role service_role;
do $$
declare
  a uuid := '00000000-0000-0000-0000-000000000001';
  t uuid := '50000000-0000-0000-0000-000000000001';
  e1 uuid := '60000000-0000-0000-0000-000000000001';
  e2 uuid := '60000000-0000-0000-0000-000000000002';
  e3 uuid := '60000000-0000-0000-0000-000000000003';
  c uuid := gen_random_uuid();
  cs uuid := gen_random_uuid();
begin
  insert into public.club_stripe_connections(club_id,stripe_account_id,livemode,charges_enabled,verified_at)
  values(a,'acct_CIFixture',true,true,now());
  insert into pilotoki_payment_private.helloasso_connections
    (club_id,environment,organization_slug,credential_ref,verified_at,charges_enabled,cash_in_compliance)
  values(a,'production','fixture-cross',c,now(),true,'eligible'),
    (a,'sandbox','fixture-cross',cs,now(),true,'eligible');
  insert into public.tournament_manual_receipts(club_id,tournament_id,team_id,amount_cents)
  values(a,t,e1,1000);
  begin
    insert into pilotoki_payment_private.helloasso_tournament_attempts
      (club_id,tournament_id,team_id,environment,organization_slug,credential_ref,amount_cents)
    values(a,t,e1,'production','fixture-cross',c,3000);
    raise exception 'Excess amount accepted';
  exception when check_violation then null; end;
  insert into pilotoki_payment_private.helloasso_tournament_attempts
    (club_id,tournament_id,team_id,environment,organization_slug,credential_ref,amount_cents)
  values(a,t,e1,'production','fixture-cross',c,2000);
  begin
    insert into public.tournament_stripe_payment_attempts
      (club_id,tournament_id,team_id,stripe_account_id,livemode,amount_cents)
    values(a,t,e1,'acct_CIFixture',true,2000);
    raise exception 'Stripe duplicate accepted';
  exception when check_violation then null; end;
  begin
    insert into public.tournament_manual_receipts(club_id,tournament_id,team_id,amount_cents)
    values(a,t,e1,2000);
    raise exception 'Manual duplicate accepted';
  exception when check_violation then null; end;
  insert into public.tournament_stripe_payment_attempts
    (club_id,tournament_id,team_id,stripe_account_id,livemode,amount_cents)
  values(a,t,e2,'acct_CIFixture',true,3000);
  begin
    insert into pilotoki_payment_private.helloasso_tournament_attempts
      (club_id,tournament_id,team_id,environment,organization_slug,credential_ref,amount_cents)
    values(a,t,e2,'production','fixture-cross',c,3000);
    raise exception 'HelloAsso duplicate accepted';
  exception when check_violation then null; end;
  -- Test mode never consumes live receipts or blocks live payments.
  insert into pilotoki_payment_private.helloasso_tournament_attempts
    (club_id,tournament_id,team_id,environment,organization_slug,credential_ref,amount_cents)
  values(a,t,e2,'sandbox','fixture-cross',cs,3000);
  insert into public.tournament_manual_receipts(club_id,tournament_id,team_id,amount_cents)
  values(a,t,e3,3000);
  begin
    insert into pilotoki_payment_private.helloasso_tournament_attempts
      (club_id,tournament_id,team_id,environment,organization_slug,credential_ref,amount_cents)
    values(a,t,e3,'production','fixture-cross',c,3000);
    raise exception 'Already paid registration accepted';
  exception when check_violation then null; end;
end;
$$;
rollback;
