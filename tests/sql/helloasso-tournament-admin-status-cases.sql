-- Exercise combined team overview, historical sources and aggregate reconciliation.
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
  teams uuid[] := array[]::uuid[];
  overview jsonb;
  item jsonb;
  expected_status text[] := array['paid','paid','partial','refunded','unpaid','processing','refund_pending'];
  expected_sources jsonb[] := array['["stripe"]'::jsonb,'["helloasso"]'::jsonb,'["manual"]'::jsonb,'["helloasso"]'::jsonb,'[]'::jsonb,'["helloasso"]'::jsonb,'["helloasso"]'::jsonb];
  expected_received integer[] := array[3000,3000,1500,3000,0,0,3000];
begin
  insert into public.tournaments(id,club_id) values(t,c);
  insert into public.tournament_series(id,tournament_id,name,capacity) values(s,t,'CI mix',8);
  insert into pilotoki_payment_private.helloasso_connections(club_id,environment,organization_slug,credential_ref,verified_at,charges_enabled,cash_in_compliance)
    values(c,'sandbox','ci-finance-sandbox',cred,now(),true,'eligible');
  for i in 1..7 loop
    team:=gen_random_uuid();
    teams:=array_append(teams,team);
    insert into public.tournament_teams(id,tournament_id,series_id,submitted_by,registration_price_cents)
      values(team,t,s,actor,3000);
    if i=1 then
      insert into public.tournament_stripe_payment_attempts(club_id,tournament_id,team_id,stripe_account_id,livemode,amount_cents,status,paid_at,stripe_payment_intent_id)
        values(c,t,team,'acct_CIRace',true,3000,'paid',now(),'pi_finance_mixed');
    elsif i=3 then
      insert into public.tournament_manual_receipts(club_id,tournament_id,team_id,amount_cents)
        values(c,t,team,1500);
    else
      insert into pilotoki_payment_private.helloasso_tournament_attempts(club_id,tournament_id,team_id,environment,organization_slug,credential_ref,amount_cents)
      values(c,t,team,case when i=5 then 'sandbox' else 'production' end,
        case when i=5 then 'ci-finance-sandbox' else 'ci-race' end,
        case when i=5 then cred else '71000000-0000-0000-0000-000000000001'::uuid end,3000)
      returning id into a;
      if not pilotoki_payment_private.save_helloasso_tournament_checkout(a,case when i=5 then 'sandbox' else 'production' end,case when i=5 then 'ci-finance-sandbox' else 'ci-race' end,980000+i,case when i=5 then 'https://www.helloasso-sandbox.com/checkout/finance-ci' else 'https://www.helloasso.com/checkout/finance-ci' end)
      then raise exception 'Fixture checkout failed'; end if;
      if i<>6 then
        update pilotoki_payment_private.helloasso_tournament_attempts set status='paid',order_id=980100+i,payment_id=980200+i,paid_at=clock_timestamp() where id=a;
      end if;
      if i=7 then
        result:=pilotoki_payment_private.prepare_helloasso_tournament_refund(actor,a,c,'production');
        if result->>'action' is distinct from 'prepared' then raise exception 'Pending refund fixture failed'; end if;
      end if;
      if i=4 then
        result:=pilotoki_payment_private.prepare_helloasso_tournament_refund(actor,a,c,'production');
        result:=pilotoki_payment_private.claim_helloasso_refund_submission((result->>'refund_id')::uuid,actor,c,'production');
        if not pilotoki_payment_private.record_helloasso_verified_refund((result->>'refund_id')::uuid,(result->>'submission_id')::uuid,c,'production','ci-race',980200+i,980300+i,3000,clock_timestamp())
        then raise exception 'Fixture refund failed'; end if;
      end if;
    end if;
  end loop;
  result:=public.admin_get_tournament_financial_summary_for_club(c,t);
  overview:=public.admin_list_tournament_payments_for_club(c,t);
  if jsonb_array_length(overview)<>7 then raise exception 'Unexpected team count'; end if;
  for i in 1..7 loop
    select value into item from jsonb_array_elements(overview) where value->>'team_id'=teams[i]::text;
    if item->>'status' is distinct from expected_status[i]
      or item->'sources' is distinct from expected_sources[i]
      or (item->>'received_cents')::integer is distinct from expected_received[i]
      or (item->>'refunded_cents')::integer is distinct from (case when i=4 then 3000 else 0 end)
      or (item->>'refund_pending_cents')::integer is distinct from (case when i=7 then 3000 else 0 end)
    then raise exception 'Unexpected team overview case %: %',i,item; end if;
    if i in (2,4,6,7) and item->>'can_refund' is distinct from 'false'
    then raise exception 'Legacy refund exposed for HelloAsso'; end if;
    if i in (6,7) and item->>'can_record_manual' is distinct from 'false'
    then raise exception 'Manual action exposed for unresolved payment'; end if;
  end loop;
  if (select sum((value->>'received_cents')::bigint) from jsonb_array_elements(overview)) is distinct from (result->>'received_cents')::bigint
    or (select sum((value->>'refunded_cents')::bigint) from jsonb_array_elements(overview)) is distinct from (result->>'refunded_cents')::bigint
    or (select sum((value->>'refund_pending_cents')::bigint) from jsonb_array_elements(overview)) is distinct from (result->>'refund_pending_cents')::bigint
  then raise exception 'Individual and aggregate totals differ'; end if;
  perform set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000002',true);
  begin
    perform public.admin_list_tournament_payments_for_club(c,t);
    raise exception 'Cross-club team overview access allowed' using errcode='XX000';
  exception when insufficient_privilege then null;
  end;
end;
$$;
rollback;
