-- Disposable CI only. Dedicated maintenance definer, without RLS bypass.
create role pilotoki_ha_maintenance_owner nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
grant usage on schema pilotoki_payment_private,public to pilotoki_ha_maintenance_owner;

grant select on pilotoki_payment_private.helloasso_tournament_attempts,
  pilotoki_payment_private.helloasso_tournament_refunds,
  pilotoki_payment_private.helloasso_tournament_verification_queue
  to pilotoki_ha_maintenance_owner;
grant update(status,order_id,payment_id,paid_at) on pilotoki_payment_private.helloasso_tournament_attempts to pilotoki_ha_maintenance_owner;
grant update(status,provider_refund_id,confirmed_at,next_reconciliation_at) on pilotoki_payment_private.helloasso_tournament_refunds to pilotoki_ha_maintenance_owner;
grant update(claim_id,claim_until,claimed_generation,next_check_at),
  delete on pilotoki_payment_private.helloasso_tournament_verification_queue to pilotoki_ha_maintenance_owner;

create policy ha_maintenance_attempt_read on pilotoki_payment_private.helloasso_tournament_attempts
  for select to pilotoki_ha_maintenance_owner using (environment='sandbox');
create policy ha_maintenance_attempt_update on pilotoki_payment_private.helloasso_tournament_attempts
  for update to pilotoki_ha_maintenance_owner using (environment='sandbox') with check (environment='sandbox');
create policy ha_maintenance_refund_read on pilotoki_payment_private.helloasso_tournament_refunds
  for select to pilotoki_ha_maintenance_owner using (
    exists(select 1 from pilotoki_payment_private.helloasso_tournament_attempts a where a.id=attempt_id and a.environment='sandbox')
  );
create policy ha_maintenance_refund_update on pilotoki_payment_private.helloasso_tournament_refunds
  for update to pilotoki_ha_maintenance_owner using (
    exists(select 1 from pilotoki_payment_private.helloasso_tournament_attempts a where a.id=attempt_id and a.environment='sandbox')
  ) with check (
    exists(select 1 from pilotoki_payment_private.helloasso_tournament_attempts a where a.id=attempt_id and a.environment='sandbox')
  );
create policy ha_maintenance_queue_read on pilotoki_payment_private.helloasso_tournament_verification_queue
  for select to pilotoki_ha_maintenance_owner using (
    exists(select 1 from pilotoki_payment_private.helloasso_tournament_attempts a where a.id=attempt_id and a.environment='sandbox')
  );
create policy ha_maintenance_queue_update on pilotoki_payment_private.helloasso_tournament_verification_queue
  for update to pilotoki_ha_maintenance_owner using (
    exists(select 1 from pilotoki_payment_private.helloasso_tournament_attempts a where a.id=attempt_id and a.environment='sandbox')
  ) with check (
    exists(select 1 from pilotoki_payment_private.helloasso_tournament_attempts a where a.id=attempt_id and a.environment='sandbox')
  );
create policy ha_maintenance_queue_delete on pilotoki_payment_private.helloasso_tournament_verification_queue
  for delete to pilotoki_ha_maintenance_owner using (
    exists(select 1 from pilotoki_payment_private.helloasso_tournament_attempts a where a.id=attempt_id and a.environment='sandbox')
  );

grant select(credential_ref,club_id,environment,organization_slug,disconnected_at,verified_at)
  on pilotoki_payment_private.helloasso_connections to pilotoki_ha_maintenance_owner;
create policy ha_maintenance_connection_read on pilotoki_payment_private.helloasso_connections
  for select to pilotoki_ha_maintenance_owner using (environment='sandbox');
grant select(credential_ref,key_version,nonce,ciphertext,reconnect_required,refresh_claim,access_expires_at,refresh_expires_at)
  on pilotoki_payment_private.helloasso_credentials to pilotoki_ha_maintenance_owner;
create policy ha_maintenance_credential_read on pilotoki_payment_private.helloasso_credentials
  for select to pilotoki_ha_maintenance_owner using (
    exists(select 1 from pilotoki_payment_private.helloasso_connections h
      where h.credential_ref=helloasso_credentials.credential_ref and h.environment='sandbox')
  );

-- UPDATE on one column is required for SELECT FOR UPDATE. No policy granting
-- actual team updates is introduced here. The real schema must be reviewed.
grant select(id,tournament_id),update(id) on public.tournament_teams to pilotoki_ha_maintenance_owner;
grant select(id,club_id) on public.tournaments to pilotoki_ha_maintenance_owner;
grant select(team_id,livemode,status) on public.tournament_stripe_payment_attempts to pilotoki_ha_maintenance_owner;

grant execute on function
  pilotoki_payment_private.claim_helloasso_tournament_verification(text,integer),
  pilotoki_payment_private.finish_helloasso_tournament_verification(uuid,bigint,uuid,boolean),
  pilotoki_payment_private.load_sandbox_helloasso_verification_attempt(uuid,bigint,uuid),
  pilotoki_payment_private.record_helloasso_verified_payment(uuid,uuid,uuid,text,text,bigint,bigint,bigint,integer,bigint,uuid),
  pilotoki_payment_private.load_sandbox_helloasso_verification_credential(uuid,bigint,uuid),
  pilotoki_payment_private.load_helloasso_refund_reconciliation(uuid,uuid,text),
  pilotoki_payment_private.load_helloasso_refund_reconciliation_credential(uuid,uuid,uuid,text,text,uuid,bigint,bigint,integer),
  pilotoki_payment_private.record_helloasso_verified_refund(uuid,uuid,uuid,text,text,bigint,bigint,integer,timestamptz),
  pilotoki_payment_private.claim_sandbox_helloasso_refund_checks(integer)
  to pilotoki_ha_maintenance_owner;

alter function pilotoki_payment_private.claim_sandbox_ha_payment_checks(integer) owner to pilotoki_ha_maintenance_owner;
alter function pilotoki_payment_private.finish_sandbox_ha_payment_check(uuid,bigint,uuid,boolean) owner to pilotoki_ha_maintenance_owner;
alter function pilotoki_payment_private.read_sandbox_ha_payment_check(uuid,bigint,uuid) owner to pilotoki_ha_maintenance_owner;
alter function pilotoki_payment_private.confirm_sandbox_ha_payment(uuid,uuid,uuid,text,bigint,bigint,bigint,integer,bigint,uuid) owner to pilotoki_ha_maintenance_owner;
alter function pilotoki_payment_private.read_sandbox_ha_payment_key(uuid,bigint,uuid) owner to pilotoki_ha_maintenance_owner;
alter function pilotoki_payment_private.read_sandbox_ha_refund_check(uuid,uuid) owner to pilotoki_ha_maintenance_owner;
alter function pilotoki_payment_private.read_sandbox_ha_refund_key(uuid,uuid,uuid,text,uuid,bigint,bigint,integer) owner to pilotoki_ha_maintenance_owner;
alter function pilotoki_payment_private.confirm_sandbox_ha_refund(uuid,uuid,uuid,text,bigint,bigint,integer,timestamptz) owner to pilotoki_ha_maintenance_owner;
alter function pilotoki_payment_private.claim_sandbox_ha_refund_checks(integer) owner to pilotoki_ha_maintenance_owner;
