-- Ephemeral database only. All identities and amounts are synthetic.
begin;
insert into public.tournaments(id,club_id) values
 ('50000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000001'),
 ('50000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000002');
insert into public.tournament_teams(id,tournament_id,submitted_by,registration_price_cents) values
 ('60000000-0000-0000-0000-000000000001','50000000-0000-0000-0000-000000000001','20000000-0000-0000-0000-000000000003',3000),
 ('60000000-0000-0000-0000-000000000002','50000000-0000-0000-0000-000000000002','20000000-0000-0000-0000-000000000004',2500);
set local role service_role;
do $$
declare
  a uuid := '00000000-0000-0000-0000-000000000001';
  b uuid := '00000000-0000-0000-0000-000000000002';
  ta uuid := '50000000-0000-0000-0000-000000000001';
  tb uuid := '50000000-0000-0000-0000-000000000002';
  ea uuid := '60000000-0000-0000-0000-000000000001';
  eb uuid := '60000000-0000-0000-0000-000000000002';
  ca uuid := gen_random_uuid();
  cb uuid := gen_random_uuid();
  pa uuid;
  pb uuid;
begin
  insert into pilotoki_payment_private.helloasso_connections
    (club_id,environment,organization_slug,credential_ref,verified_at,charges_enabled,cash_in_compliance)
  values (a,'sandbox','fixture-a',ca,now(),true,'eligible'),
    (b,'sandbox','fixture-b',cb,now(),true,'eligible');
  insert into pilotoki_payment_private.helloasso_tournament_attempts
    (club_id,tournament_id,team_id,environment,organization_slug,credential_ref,amount_cents)
  values (a,ta,ea,'sandbox','fixture-a',ca,3000) returning id into pa;
  insert into pilotoki_payment_private.helloasso_tournament_attempts
    (club_id,tournament_id,team_id,environment,organization_slug,credential_ref,amount_cents)
  values (b,tb,eb,'sandbox','fixture-b',cb,2500) returning id into pb;
  begin
    insert into pilotoki_payment_private.helloasso_tournament_attempts
      (club_id,tournament_id,team_id,environment,organization_slug,credential_ref,amount_cents)
    values (a,ta,ea,'sandbox','fixture-a',ca,3000);
    raise exception 'Duplicate active attempt accepted';
  exception when unique_violation then null; end;
  begin
    insert into pilotoki_payment_private.helloasso_tournament_attempts
      (club_id,tournament_id,team_id,environment,organization_slug,credential_ref,amount_cents)
    values (b,tb,eb,'sandbox','fixture-a',ca,2500);
    raise exception 'Wrong beneficiary accepted';
  exception when check_violation then null; end;
  begin
    insert into pilotoki_payment_private.helloasso_tournament_attempts
      (club_id,tournament_id,team_id,environment,organization_slug,credential_ref,amount_cents)
    values (a,ta,eb,'sandbox','fixture-a',ca,3000);
    raise exception 'Wrong team accepted';
  exception when check_violation then null; end;
  begin
    update pilotoki_payment_private.helloasso_tournament_attempts set amount_cents=1 where id=pa;
    raise exception 'Amount changed';
  exception when check_violation then null; end;
  begin
    update pilotoki_payment_private.helloasso_tournament_attempts set organization_slug='fixture-b' where id=pa;
    raise exception 'Beneficiary changed';
  exception when check_violation then null; end;
  update pilotoki_payment_private.helloasso_tournament_attempts
    set status='open',checkout_intent_id=101 where id=pa;
  begin
    update pilotoki_payment_private.helloasso_tournament_attempts
      set checkout_intent_id=102 where id=pa;
    raise exception 'Checkout reference changed';
  exception when check_violation then null; end;
  begin
    update pilotoki_payment_private.helloasso_tournament_attempts
      set status='open',checkout_intent_id=101 where id=pb;
    raise exception 'Checkout reused across clubs';
  exception when unique_violation then null; end;
  begin
    update pilotoki_payment_private.helloasso_tournament_attempts set status='paid' where id=pa;
    raise exception 'Paid without order accepted';
  exception when check_violation then null; end;
  update pilotoki_payment_private.helloasso_connections
    set charges_enabled=false,disconnected_at=now() where credential_ref=ca;
  update pilotoki_payment_private.helloasso_tournament_attempts
    set status='paid',order_id=201,paid_at=now() where id=pa;
  if not exists (select 1 from pilotoki_payment_private.helloasso_tournament_attempts where id=pa and status='paid')
  then raise exception 'Historical reconciliation blocked'; end if;
end;
$$;
reset role;
do $$
begin
  if has_table_privilege('anon','pilotoki_payment_private.helloasso_tournament_attempts','SELECT')
    or has_table_privilege('authenticated','pilotoki_payment_private.helloasso_tournament_attempts','SELECT')
    or has_table_privilege('authenticated','pilotoki_payment_private.helloasso_tournament_attempts','UPDATE')
    or has_table_privilege('anon','pilotoki_payment_private.helloasso_tournament_attempts','INSERT')
  then raise exception 'Public payment storage exposure'; end if;
end;
$$;
rollback;
