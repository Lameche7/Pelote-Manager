-- Synthetic checkout persistence tests. No external provider calls.
begin;
insert into public.tournaments(id,club_id) values
 ('53000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000002');
insert into public.tournament_teams(id,tournament_id,submitted_by,registration_price_cents)
select ('63000000-0000-0000-0000-00000000000'||n)::uuid,
 '53000000-0000-0000-0000-000000000001',
 '20000000-0000-0000-0000-000000000004',3000
from generate_series(1,3) n;
set local role service_role;
do $$
declare
  club uuid := '00000000-0000-0000-0000-000000000002';
  tour uuid := '53000000-0000-0000-0000-000000000001';
  cred uuid := gen_random_uuid();
  a uuid;
  b uuid;
  c uuid;
  url text := 'https://www.helloasso.com/checkout/123';
begin
  insert into pilotoki_payment_private.helloasso_connections
    (club_id,environment,organization_slug,credential_ref,verified_at,charges_enabled,cash_in_compliance)
  values(club,'production','ci-persistence',cred,now(),true,'eligible');
  insert into pilotoki_payment_private.helloasso_tournament_attempts
    (club_id,tournament_id,team_id,environment,organization_slug,credential_ref,amount_cents)
  values(club,tour,'63000000-0000-0000-0000-000000000001','production','ci-persistence',cred,3000)
  returning id into a;
  insert into pilotoki_payment_private.helloasso_tournament_attempts
    (club_id,tournament_id,team_id,environment,organization_slug,credential_ref,amount_cents)
  values(club,tour,'63000000-0000-0000-0000-000000000002','production','ci-persistence',cred,3000)
  returning id into b;
  insert into pilotoki_payment_private.helloasso_tournament_attempts
    (club_id,tournament_id,team_id,environment,organization_slug,credential_ref,amount_cents)
  values(club,tour,'63000000-0000-0000-0000-000000000003','production','ci-persistence',cred,3000)
  returning id into c;

  if pilotoki_payment_private.save_helloasso_tournament_checkout(a,'production','other-club',123,url)
    or pilotoki_payment_private.save_helloasso_tournament_checkout(a,'sandbox','ci-persistence',123,url)
    or pilotoki_payment_private.save_helloasso_tournament_checkout(a,'production','ci-persistence',123,'https://helloasso.com.evil.example/')
    or pilotoki_payment_private.save_helloasso_tournament_checkout(a,'production','ci-persistence',123,'https://www.helloasso-sandbox.com/checkout/123')
  then raise exception 'Invalid checkout scope or URL accepted'; end if;
  if not pilotoki_payment_private.save_helloasso_tournament_checkout(a,'production','ci-persistence',123,url)
    or not pilotoki_payment_private.save_helloasso_tournament_checkout(a,'production','ci-persistence',123,url)
  then raise exception 'Valid idempotent persistence rejected'; end if;
  if pilotoki_payment_private.save_helloasso_tournament_checkout(a,'production','ci-persistence',124,url)
    or pilotoki_payment_private.save_helloasso_tournament_checkout(a,'production','ci-persistence',123,url||'/other')
    or pilotoki_payment_private.save_helloasso_tournament_checkout(b,'production','ci-persistence',123,url)
    or pilotoki_payment_private.mark_helloasso_checkout_uncertain(a,'production','ci-persistence')
  then raise exception 'Existing checkout overwritten or duplicated'; end if;
  if not exists (
    select 1 from pilotoki_payment_private.helloasso_tournament_attempts
    where id=a and status='open' and checkout_intent_id=123 and checkout_redirect_url=url
  ) then raise exception 'Checkout response not persisted atomically'; end if;
  begin
    update pilotoki_payment_private.helloasso_tournament_attempts
      set checkout_redirect_url=url||'/changed' where id=a;
    raise exception 'Direct redirect overwrite accepted';
  exception when check_violation then null; end;
  if not pilotoki_payment_private.mark_helloasso_checkout_uncertain(c,'production','ci-persistence')
    or not pilotoki_payment_private.mark_helloasso_checkout_uncertain(c,'production','ci-persistence')
    or pilotoki_payment_private.save_helloasso_tournament_checkout(c,'production','ci-persistence',125,url)
  then raise exception 'Unsafe uncertain checkout transition'; end if;
  if not exists (select 1 from pilotoki_payment_private.helloasso_tournament_attempts where id=c and status='uncertain')
  then raise exception 'Uncertain state missing'; end if;
  begin
    insert into pilotoki_payment_private.helloasso_tournament_attempts
      (club_id,tournament_id,team_id,environment,organization_slug,credential_ref,amount_cents)
    values(club,tour,'63000000-0000-0000-0000-000000000003','production','ci-persistence',cred,3000);
    raise exception 'Uncertain attempt allowed duplicate';
  exception when unique_violation then null; end;
end;
$$;
reset role;
do $$
begin
  if has_function_privilege('authenticated','pilotoki_payment_private.save_helloasso_tournament_checkout(uuid,text,text,bigint,text)','EXECUTE')
    or has_function_privilege('anon','pilotoki_payment_private.mark_helloasso_checkout_uncertain(uuid,text,text)','EXECUTE')
  then raise exception 'Private checkout operations exposed'; end if;
end;
$$;
rollback;
