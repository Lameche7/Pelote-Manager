-- Exercise the existing guard plus the experimental HelloAsso extension.
begin;
insert into public.club_payment_policies(club_id,tournament_confirmation)
values('00000000-0000-0000-0000-000000000001','payment_required')
on conflict(club_id) do update set tournament_confirmation='payment_required';
insert into public.tournaments(id,club_id) values
 ('5a000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000001');
do $$
declare
  club uuid := '00000000-0000-0000-0000-000000000001';
  tour uuid := '5a000000-0000-0000-0000-000000000001';
  actor uuid := '20000000-0000-0000-0000-000000000003';
  cred uuid := '71000000-0000-0000-0000-000000000001';
  team uuid;
  attempt uuid;
  claim uuid;
  gen bigint;
  i integer;
  expected_status text;
  sandbox_cred uuid;
  sandbox_slug text;
begin
  -- Sandbox confirmation must never accept a real payment-required registration.
  select credential_ref,organization_slug into sandbox_cred,sandbox_slug
    from pilotoki_payment_private.helloasso_connections
    where club_id=club and environment='sandbox';
  if not found then
    sandbox_cred:=gen_random_uuid();
    sandbox_slug:='ci-registration-sandbox';
    insert into pilotoki_payment_private.helloasso_connections
      (club_id,environment,organization_slug,credential_ref,verified_at,charges_enabled,cash_in_compliance)
      values(club,'sandbox',sandbox_slug,sandbox_cred,now(),true,'eligible');
  end if;
  team:=gen_random_uuid();
  insert into public.tournament_teams(id,tournament_id,submitted_by,registration_price_cents)
    values(team,tour,actor,3000);
  insert into pilotoki_payment_private.helloasso_tournament_attempts
    (club_id,tournament_id,team_id,environment,organization_slug,credential_ref,amount_cents)
    values(club,tour,team,'sandbox',sandbox_slug,sandbox_cred,3000)
    returning id into attempt;
  if not pilotoki_payment_private.save_helloasso_tournament_checkout(attempt,'sandbox',sandbox_slug,998490,'https://www.helloasso-sandbox.com/checkout/998490')
  then raise exception 'Sandbox checkout fixture failed'; end if;
  update pilotoki_payment_private.helloasso_tournament_attempts
    set status='paid',order_id=998590,payment_id=998690,paid_at=clock_timestamp()
    where id=attempt;
  if (select status from public.tournament_teams where id=team) is distinct from 'pending'
  then raise exception 'Sandbox payment accepted real registration'; end if;
  begin
    update public.tournament_teams set status='accepted' where id=team;
    raise exception 'Sandbox payment bypassed registration guard';
  exception when check_violation then null; end;
  for i in 1..4 loop
    team:=gen_random_uuid();
    insert into public.tournament_teams(id,tournament_id,submitted_by,registration_price_cents)
      values(team,tour,actor,3000);
    if (select status from public.tournament_teams where id=team)<>'pending'
    then raise exception 'Unpaid registration accepted'; end if;
    if i=2 then
      insert into public.tournament_manual_receipts(club_id,tournament_id,team_id,amount_cents)
        values(club,tour,team,1000);
      if (select status from public.tournament_teams where id=team)<>'pending'
      then raise exception 'Partial receipt accepted'; end if;
    end if;
    if i=3 then
      insert into public.tournament_manual_receipts(club_id,tournament_id,team_id,amount_cents)
        values(club,tour,team,3000);
      if (select status from public.tournament_teams where id=team)<>'accepted'
      then raise exception 'Existing manual confirmation regressed'; end if;
      continue;
    end if;
    insert into pilotoki_payment_private.helloasso_tournament_attempts
      (club_id,tournament_id,team_id,environment,organization_slug,credential_ref,amount_cents)
    values(club,tour,team,'production','ci-race',cred,case when i=2 then 2000 else 3000 end)
    returning id into attempt;
    if not pilotoki_payment_private.save_helloasso_tournament_checkout(attempt,'production','ci-race',998400+i,'https://www.helloasso.com/checkout/'||(998400+i)::text)
    then raise exception 'Fixture checkout not saved'; end if;
    if i=4 then
      update public.tournament_teams set status='rejected' where id=team;
    end if;
    perform pilotoki_payment_private.enqueue_helloasso_tournament_verification(attempt,'production','Payment');
    select c.claim_id,c.generation into claim,gen
      from pilotoki_payment_private.claim_helloasso_tournament_verification('production',1) c;
    if not pilotoki_payment_private.record_helloasso_verified_payment(attempt,team,club,'production','ci-race',998400+i,998500+i,998600+i,case when i=2 then 2000 else 3000 end,gen,claim)
    then raise exception 'Synthetic financial confirmation rejected'; end if;
    expected_status:=case when i=4 then 'rejected' else 'accepted' end;
    if (select status from public.tournament_teams where id=team) is distinct from expected_status
    then raise exception 'Unexpected registration status for scenario %',i; end if;
    perform pilotoki_payment_private.finish_helloasso_tournament_verification(attempt,gen,claim,true);
  end loop;
end;
$$;
rollback;
