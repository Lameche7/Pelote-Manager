-- Synthetic webhook queue and worker lease checks. No external API.
begin;
insert into public.tournaments(id,club_id) values
 ('58000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000001');
insert into public.tournament_teams(id,tournament_id,submitted_by,registration_price_cents)
values ('68000000-0000-0000-0000-000000000001','58000000-0000-0000-0000-000000000001',
 '20000000-0000-0000-0000-000000000003',3000);
set local role service_role;
do $$
declare
  attempt uuid;
  first_claim uuid;
  second_claim uuid;
  gen bigint;
begin
  insert into pilotoki_payment_private.helloasso_tournament_attempts
    (club_id,tournament_id,team_id,environment,organization_slug,credential_ref,amount_cents)
  values('00000000-0000-0000-0000-000000000001','58000000-0000-0000-0000-000000000001',
    '68000000-0000-0000-0000-000000000001','production','ci-race',
    '71000000-0000-0000-0000-000000000001',3000)
  returning id into attempt;
  if pilotoki_payment_private.enqueue_helloasso_tournament_verification(attempt,'production','Order')
  then raise exception 'Unknown provider intent queued'; end if;
  if not pilotoki_payment_private.save_helloasso_tournament_checkout(attempt,'production','ci-race',998001,'https://www.helloasso.com/checkout/998001')
  then raise exception 'Fixture checkout not saved'; end if;
  if pilotoki_payment_private.enqueue_helloasso_tournament_verification(attempt,'sandbox','Order')
    or pilotoki_payment_private.enqueue_helloasso_tournament_verification(gen_random_uuid(),'production','Payment')
    or pilotoki_payment_private.enqueue_helloasso_tournament_verification(attempt,'production','Other')
  then raise exception 'Invalid notification queued'; end if;
  if not pilotoki_payment_private.enqueue_helloasso_tournament_verification(attempt,'production','Order')
    or not pilotoki_payment_private.enqueue_helloasso_tournament_verification(attempt,'production','Payment')
  then raise exception 'Valid hint rejected'; end if;
  if (select count(*) from pilotoki_payment_private.helloasso_tournament_verification_queue where attempt_id=attempt)<>1
  then raise exception 'Hints not coalesced'; end if;
  select c.claim_id,c.generation into first_claim,gen
    from pilotoki_payment_private.claim_helloasso_tournament_verification('production',1) c;
  if first_claim is null or gen<>2 then raise exception 'Initial claim incorrect'; end if;
  if exists(select 1 from pilotoki_payment_private.claim_helloasso_tournament_verification('production',1))
  then raise exception 'Duplicate active claim'; end if;
  if not pilotoki_payment_private.enqueue_helloasso_tournament_verification(attempt,'production','Payment')
  then raise exception 'New hint rejected'; end if;
  if pilotoki_payment_private.finish_helloasso_tournament_verification(attempt,3,first_claim,true)
  then raise exception 'Unclaimed generation acknowledged'; end if;
  if not pilotoki_payment_private.finish_helloasso_tournament_verification(attempt,2,first_claim,true)
  then raise exception 'Valid acknowledgment rejected'; end if;
  if not exists(select 1 from pilotoki_payment_private.helloasso_tournament_verification_queue
    where attempt_id=attempt and generation=3 and claim_id is null and next_check_at>clock_timestamp())
  then raise exception 'New hint lost'; end if;
  update pilotoki_payment_private.helloasso_tournament_verification_queue
    set next_check_at=clock_timestamp()-interval '1 second' where attempt_id=attempt;
  select c.claim_id into first_claim from pilotoki_payment_private.claim_helloasso_tournament_verification('production',1) c;
  update pilotoki_payment_private.helloasso_tournament_verification_queue
    set claim_until=clock_timestamp()-interval '1 second' where attempt_id=attempt;
  select c.claim_id into second_claim from pilotoki_payment_private.claim_helloasso_tournament_verification('production',1) c;
  if second_claim is null or second_claim=first_claim then raise exception 'Expired claim not replaced'; end if;
  if pilotoki_payment_private.finish_helloasso_tournament_verification(attempt,3,first_claim,true)
  then raise exception 'Stale worker acknowledged replacement claim'; end if;
  if not pilotoki_payment_private.finish_helloasso_tournament_verification(attempt,3,second_claim,true)
  then raise exception 'Replacement claim not acknowledged'; end if;
  if exists(select 1 from pilotoki_payment_private.helloasso_tournament_verification_queue where attempt_id=attempt)
  then raise exception 'Completed generation retained'; end if;
  if not exists(select 1 from pilotoki_payment_private.helloasso_tournament_attempts where id=attempt and status='open')
  then raise exception 'Queue modified financial status'; end if;
end;
$$;
rollback;
