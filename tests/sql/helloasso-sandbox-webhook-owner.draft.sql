-- Disposable CI only. Dedicated non-login owner for the webhook entry.
-- No membership, no RLS bypass, no access to credentials or public tables.
create role pilotoki_ha_webhook_owner nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
grant usage on schema pilotoki_payment_private to pilotoki_ha_webhook_owner;

grant select(id,environment,checkout_intent_id)
  on pilotoki_payment_private.helloasso_tournament_attempts to pilotoki_ha_webhook_owner;
create policy ha_webhook_owner_attempt_read on pilotoki_payment_private.helloasso_tournament_attempts
  for select to pilotoki_ha_webhook_owner using (environment='sandbox');

grant select(attempt_id,generation,requested_at,last_event_type),
  insert(attempt_id,last_event_type),update(requested_at,generation,last_event_type)
  on pilotoki_payment_private.helloasso_tournament_verification_queue to pilotoki_ha_webhook_owner;
create policy ha_webhook_owner_queue_read on pilotoki_payment_private.helloasso_tournament_verification_queue
  for select to pilotoki_ha_webhook_owner using (
    exists(select 1 from pilotoki_payment_private.helloasso_tournament_attempts a
      where a.id=attempt_id and a.environment='sandbox')
  );
create policy ha_webhook_owner_queue_insert on pilotoki_payment_private.helloasso_tournament_verification_queue
  for insert to pilotoki_ha_webhook_owner with check (
    exists(select 1 from pilotoki_payment_private.helloasso_tournament_attempts a
      where a.id=attempt_id and a.environment='sandbox')
  );
create policy ha_webhook_owner_queue_update on pilotoki_payment_private.helloasso_tournament_verification_queue
  for update to pilotoki_ha_webhook_owner using (
    exists(select 1 from pilotoki_payment_private.helloasso_tournament_attempts a
      where a.id=attempt_id and a.environment='sandbox')
  ) with check (
    exists(select 1 from pilotoki_payment_private.helloasso_tournament_attempts a
      where a.id=attempt_id and a.environment='sandbox')
  );
grant execute on function pilotoki_payment_private.enqueue_helloasso_tournament_verification(uuid,text,text)
  to pilotoki_ha_webhook_owner;
alter function pilotoki_payment_private.enqueue_sandbox_helloasso_webhook(uuid,text)
  owner to pilotoki_ha_webhook_owner;
