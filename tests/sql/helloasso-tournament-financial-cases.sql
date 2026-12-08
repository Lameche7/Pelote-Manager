-- Exercise actual accounting RPC with mixed receipts, test-mode isolation and refunds.
begin;
select set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000001',true);
do $$
declare
  c uuid:='00000000-0000-0000-0000-000000000001';
  t uuid:=gen_random_uuid();
  s uuid:=gen_random_uuid();
  actor uuid:='20000000-0000-0000-0000-000000000001';
  cred uuid:=gen_random_uuid();
  team uuid;
  a uuid;
  result jsonb;
  i integer;
begin
  insert into public.tournaments(id,club_id) values(t,c);
  insert into public.tournament_series(id,tournament_id,name,capacity) values(s,t,'CI mix',8);
  insert into pilotoki_payment_private.helloasso_connections(club_id,environment,organization_slug,credential_ref,verified_at,charges_enabled,cash_in_compliance)
    values(c,'sandbox','ci-finance-sandbox',cred,now(),true,'eligible');
  for i in 1..5 loop
    team:=gen_random_uuid();
    insert into public.tournament_teams(id,tournament_id,series_id,submitted_by,registration_price_cents)
      values(team,t,s,actor,3000);
    if i=1 then
      insert into public.tournament_stripe_payment_attempts(club_id,tournament_id,team_id,stripe_account_id,livemode,amount_cents,status,paid_at,stripe_payment_intent_id)
        values(c,t,team,'acct_CIRace',true,3000,'paid',now(),'pi_finance_mixed');
    elsif i=3 then
      insert into public.tournament_manual_receipts(club_id,tournament_id,team_id,amount_cents)
        values(c,t,team,3000);
    else
      insert into pilotoki_payment_private.helloasso_tournament_attempts(club_id,tournament_id,team_id,environment,organization_slug,credential_ref,amount_cents)
      values(c,t,team,case when i=5 then 'sandbox' else 'production' end,
        case when i=5 then 'ci-finance-sandbox' else 'ci-race' end,
        case when i=5 then cred else '71000000-0000-0000-0000-000000000001'::uuid end,3000)
      returning id into a;
      if not pilotoki_payment_private.save_helloasso_tournament_checkout(a,case when i=5 then 'sandbox' else 'production' end,case when i=5 then 'ci-finance-sandbox' else 'ci-race' end,980000+i,case when i=5 then 'https://www.helloasso-sandbox.com/checkout/finance-ci' else 'https://www.helloasso.com/checkout/finance-ci' end)
      then raise exception 'Fixture checkout failed'; end if;
      update pilotoki_payment_private.helloasso_tournament_attempts set status='paid',order_id=980100+i,payment_id=980200+i,paid_at=clock_timestamp() where id=a;
      if i=4 then
        result:=pilotoki_payment_private.prepare_helloasso_tournament_refund(actor,a,c,'production');
        result:=pilotoki_payment_private.claim_helloasso_refund_submission((result->>'refund_id')::uuid,actor,c,'production');
        if not pilotoki_payment_private.record_helloasso_verified_refund((result->>'refund_id')::uuid,(result->>'submission_id')::uuid,c,'production','ci-race',980200+i,980300+i,3000,clock_timestamp())
        then raise exception 'Fixture refund failed'; end if;
      end if;
    end if;
  end loop;
  result:=public.admin_get_tournament_financial_summary_for_club(c,t);
  if result->>'received_cents' is distinct from '12000'
    or result->>'refunded_cents' is distinct from '3000'
    or result->>'net_received_cents' is distinct from '9000'
    or result->>'paid_teams' is distinct from '3'
    or result->>'registered_teams' is distinct from '5'
    or result->>'maximum_cents' is distinct from '24000'
    or result->>'outstanding_cents' is distinct from '3000'
    or result->'series'->0->>'net_received_cents' is distinct from '9000'
  then raise exception 'Mixed finance totals incorrect: %',result; end if;
  perform set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000002',true);
  begin
    perform public.admin_get_tournament_financial_summary_for_club(c,t);
    raise exception 'Cross-club financial access allowed' using errcode='XX000';
  exception when insufficient_privilege then null;
  end;
end;
$$;
rollback;
