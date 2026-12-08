-- Synthetic verified payment evidence. Owner-only, never a real payment.
begin;
insert into public.tournaments(id,club_id) values
 ('59000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000001');
insert into public.tournament_teams(id,tournament_id,submitted_by,registration_price_cents)
values
 ('69000000-0000-0000-0000-000000000001','59000000-0000-0000-0000-000000000001','20000000-0000-0000-0000-000000000003',3000),
 ('69000000-0000-0000-0000-000000000002','59000000-0000-0000-0000-000000000001','20000000-0000-0000-0000-000000000003',3000);
do $$
declare
  club uuid := '00000000-0000-0000-0000-000000000001';
  tour uuid := '59000000-0000-0000-0000-000000000001';
  team uuid := '69000000-0000-0000-0000-000000000001';
  other_team uuid := '69000000-0000-0000-0000-000000000002';
  cred uuid := '71000000-0000-0000-0000-000000000001';
  attempt uuid;
  other_attempt uuid;
  claim uuid;
  gen bigint;
  paid_time timestamptz;
  signature text := 'pilotoki_payment_private.record_helloasso_verified_payment(uuid,uuid,uuid,text,text,bigint,bigint,bigint,integer,bigint,uuid)';
begin
  if has_function_privilege('service_role',signature,'EXECUTE')
    or has_function_privilege('authenticated',signature,'EXECUTE')
    or has_function_privilege('anon',signature,'EXECUTE')
  then raise exception 'Payment confirmation enabled prematurely'; end if;
  insert into pilotoki_payment_private.helloasso_tournament_attempts
    (club_id,tournament_id,team_id,environment,organization_slug,credential_ref,amount_cents)
  values(club,tour,team,'production','ci-race',cred,3000)
  returning id into attempt;
  if not pilotoki_payment_private.save_helloasso_tournament_checkout(attempt,'production','ci-race',998101,'https://www.helloasso.com/checkout/998101')
  then raise exception 'Fixture checkout not saved'; end if;
  if not pilotoki_payment_private.enqueue_helloasso_tournament_verification(attempt,'production','Payment')
  then raise exception 'Fixture notification not queued'; end if;
  select c.claim_id,c.generation into claim,gen
    from pilotoki_payment_private.claim_helloasso_tournament_verification('production',1) c;
  if claim is null then raise exception 'Fixture claim missing'; end if;
  if pilotoki_payment_private.record_helloasso_verified_payment(attempt,team,club,'production','ci-race',998101,998201,998301,2999,gen,claim)
    or pilotoki_payment_private.record_helloasso_verified_payment(attempt,team,club,'sandbox','ci-race',998101,998201,998301,3000,gen,claim)
    or pilotoki_payment_private.record_helloasso_verified_payment(attempt,other_team,club,'production','ci-race',998101,998201,998301,3000,gen,claim)
    or pilotoki_payment_private.record_helloasso_verified_payment(attempt,team,club,'production','wrong-club',998101,998201,998301,3000,gen,claim)
    or pilotoki_payment_private.record_helloasso_verified_payment(attempt,team,club,'production','ci-race',998101,998201,998301,3000,gen,gen_random_uuid())
  then raise exception 'Invalid financial confirmation accepted'; end if;
  perform pilotoki_payment_private.enqueue_helloasso_tournament_verification(attempt,'production','Order');
  if pilotoki_payment_private.record_helloasso_verified_payment(attempt,team,club,'production','ci-race',998101,998201,998301,3000,gen,claim)
  then raise exception 'Superseded confirmation accepted'; end if;
  perform pilotoki_payment_private.finish_helloasso_tournament_verification(attempt,gen,claim,false);
  update pilotoki_payment_private.helloasso_tournament_verification_queue
    set next_check_at=clock_timestamp()-interval '1 second' where attempt_id=attempt;
  select c.claim_id,c.generation into claim,gen
    from pilotoki_payment_private.claim_helloasso_tournament_verification('production',1) c;
  if not pilotoki_payment_private.record_helloasso_verified_payment(attempt,team,club,'production','ci-race',998101,998201,998301,3000,gen,claim)
  then raise exception 'Valid synthetic payment rejected'; end if;
  select paid_at into paid_time from pilotoki_payment_private.helloasso_tournament_attempts where id=attempt and status='paid';
  if paid_time is null then raise exception 'Missing paid timestamp'; end if;
  if not pilotoki_payment_private.record_helloasso_verified_payment(attempt,team,club,'production','ci-race',998101,998201,998301,3000,gen,claim)
    or pilotoki_payment_private.record_helloasso_verified_payment(attempt,team,club,'production','ci-race',998101,998201,998302,3000,gen,claim)
  then raise exception 'Confirmation replay incorrect'; end if;
  if (select paid_at from pilotoki_payment_private.helloasso_tournament_attempts where id=attempt) is distinct from paid_time
  then raise exception 'Replay changed original paid timestamp'; end if;
  perform pilotoki_payment_private.finish_helloasso_tournament_verification(attempt,gen,claim,true);
  insert into pilotoki_payment_private.helloasso_tournament_attempts
    (club_id,tournament_id,team_id,environment,organization_slug,credential_ref,amount_cents)
  values(club,tour,other_team,'production','ci-race',cred,3000)
  returning id into other_attempt;
  perform pilotoki_payment_private.save_helloasso_tournament_checkout(other_attempt,'production','ci-race',998102,'https://www.helloasso.com/checkout/998102');
  perform pilotoki_payment_private.enqueue_helloasso_tournament_verification(other_attempt,'production','Payment');
  select c.claim_id,c.generation into claim,gen
    from pilotoki_payment_private.claim_helloasso_tournament_verification('production',1) c;
  if pilotoki_payment_private.record_helloasso_verified_payment(other_attempt,other_team,club,'production','ci-race',998102,998202,998301,3000,gen,claim)
  then raise exception 'Duplicate transaction assigned to another team'; end if;
  if not exists(select 1 from pilotoki_payment_private.helloasso_tournament_attempts where id=other_attempt and status='open' and payment_id is null)
  then raise exception 'Duplicate transaction changed second attempt'; end if;
  begin
    update pilotoki_payment_private.helloasso_tournament_attempts set payment_id=998399 where id=attempt;
    raise exception 'Payment identity was mutable';
  exception when check_violation then null;
  end;
end;
$$;
rollback;
