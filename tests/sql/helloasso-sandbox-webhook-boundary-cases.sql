-- Exercise the role against isolated synthetic data, not a live database.
begin;
insert into public.tournaments(id,club_id) values
 ('58000000-0000-0000-0000-000000000091','00000000-0000-0000-0000-000000000001');
insert into public.tournament_teams(id,tournament_id,submitted_by,registration_price_cents)
values ('68000000-0000-0000-0000-000000000091','58000000-0000-0000-0000-000000000091',
 '20000000-0000-0000-0000-000000000003',3000);
insert into pilotoki_payment_private.helloasso_connections
 (club_id,environment,organization_slug,credential_ref,verified_at,charges_enabled,cash_in_compliance)
values ('00000000-0000-0000-0000-000000000001','sandbox','ci-webhook-boundary',
 '71000000-0000-0000-0000-000000000091',now(),true,'eligible');
insert into pilotoki_payment_private.helloasso_tournament_attempts
 (id,club_id,tournament_id,team_id,environment,organization_slug,credential_ref,amount_cents)
values
 ('69000000-0000-0000-0000-000000000091','00000000-0000-0000-0000-000000000001',
 '58000000-0000-0000-0000-000000000091','68000000-0000-0000-0000-000000000091',
 'sandbox','ci-webhook-boundary','71000000-0000-0000-0000-000000000091',3000),
 ('69000000-0000-0000-0000-000000000092','00000000-0000-0000-0000-000000000001',
 '58000000-0000-0000-0000-000000000091','68000000-0000-0000-0000-000000000091',
 'production','ci-race','71000000-0000-0000-0000-000000000001',3000);
do $$
begin
  if not pilotoki_payment_private.save_helloasso_tournament_checkout(
    '69000000-0000-0000-0000-000000000091','sandbox','ci-webhook-boundary',
    998091,'https://www.helloasso-sandbox.com/checkout/998091')
  or not pilotoki_payment_private.save_helloasso_tournament_checkout(
    '69000000-0000-0000-0000-000000000092','production','ci-race',
    998092,'https://www.helloasso.com/checkout/998092')
  then raise exception 'Fixture checkout not saved'; end if;
end;
$$;
set local role pilotoki_ha_sandbox_webhook;
do $$
begin
  if not pilotoki_payment_private.enqueue_sandbox_helloasso_webhook(
    '69000000-0000-0000-0000-000000000091','Payment')
  then raise exception 'Sandbox notification rejected'; end if;
  if pilotoki_payment_private.enqueue_sandbox_helloasso_webhook(
    '69000000-0000-0000-0000-000000000092','Payment')
  then raise exception 'Production notification accepted'; end if;
  if pilotoki_payment_private.enqueue_sandbox_helloasso_webhook(gen_random_uuid(),'Order')
    or pilotoki_payment_private.enqueue_sandbox_helloasso_webhook(
      '69000000-0000-0000-0000-000000000091','Other')
  then raise exception 'Invalid notification accepted'; end if;
  if has_function_privilege(current_user,
    'pilotoki_payment_private.enqueue_helloasso_tournament_verification(uuid,text,text)','EXECUTE')
    or has_table_privilege(current_user,
    'pilotoki_payment_private.helloasso_tournament_attempts','SELECT,INSERT,UPDATE,DELETE')
  then raise exception 'Underlying privileges exposed'; end if;
end;
$$;
reset role;
do $$
begin
  if not exists(select 1 from pilotoki_payment_private.helloasso_tournament_verification_queue
    where attempt_id='69000000-0000-0000-0000-000000000091')
    or exists(select 1 from pilotoki_payment_private.helloasso_tournament_verification_queue
    where attempt_id='69000000-0000-0000-0000-000000000092')
  then raise exception 'Queue environment isolation failed'; end if;
  if exists(select 1 from pilotoki_payment_private.helloasso_tournament_attempts
    where id in ('69000000-0000-0000-0000-000000000091','69000000-0000-0000-0000-000000000092')
    and status<>'open')
  then raise exception 'Webhook changed financial status'; end if;
  if exists(select 1 from pg_roles where rolname in
    ('anon','authenticated','service_role','pilotoki_ha_sandbox_user','pilotoki_ha_sandbox_maintenance')
    and has_function_privilege(rolname,'pilotoki_payment_private.enqueue_sandbox_helloasso_webhook(uuid,text)','EXECUTE'))
  then raise exception 'Unexpected webhook entry access'; end if;
end;
$$;
-- The definer owner itself is unable to read production attempts or credentials.
set local role pilotoki_ha_webhook_owner;
do $$
begin
  if exists(select id from pilotoki_payment_private.helloasso_tournament_attempts
    where environment='production')
  then raise exception 'Production attempt visible to webhook owner'; end if;
  if has_table_privilege(current_user,'pilotoki_payment_private.helloasso_credentials','SELECT')
    or has_column_privilege(current_user,'pilotoki_payment_private.helloasso_tournament_attempts','amount_cents','SELECT')
    or has_table_privilege(current_user,'pilotoki_payment_private.helloasso_tournament_verification_queue','DELETE')
  then raise exception 'Excessive webhook owner privileges'; end if;
  if pilotoki_payment_private.enqueue_helloasso_tournament_verification(
    '69000000-0000-0000-0000-000000000092','production','Payment')
  then raise exception 'Owner bypassed sandbox isolation'; end if;
end;
$$;
reset role;
rollback;
