-- Disposable CI only. Trusted server must supply verified actor IDs.
-- No direct table grants or caller-controlled environment. Definer owner
-- is CI administrator except where explicitly isolated below; remaining ownership review is mandatory.

create function pilotoki_payment_private.user_sandbox_ha_route(uuid,uuid)
returns jsonb language sql security definer set search_path=''
as $$
  select pilotoki_payment_private.resolve_sandbox_tournament_payment_route($1,$2);
$$;
revoke all on function pilotoki_payment_private.user_sandbox_ha_route(uuid,uuid)
  from public,anon,authenticated,service_role,pilotoki_ha_sandbox_webhook,pilotoki_ha_sandbox_maintenance;
grant execute on function pilotoki_payment_private.user_sandbox_ha_route(uuid,uuid)
  to pilotoki_ha_sandbox_user;

create function pilotoki_payment_private.user_sandbox_ha_dispatch(uuid,uuid)
returns jsonb language sql security definer set search_path=''
as $$
  select pilotoki_payment_private.resolve_sandbox_tournament_payment_dispatch($1,$2);
$$;
revoke all on function pilotoki_payment_private.user_sandbox_ha_dispatch(uuid,uuid)
  from public,anon,authenticated,service_role,pilotoki_ha_sandbox_webhook,pilotoki_ha_sandbox_maintenance;
grant execute on function pilotoki_payment_private.user_sandbox_ha_dispatch(uuid,uuid)
  to pilotoki_ha_sandbox_user;

create function pilotoki_payment_private.user_sandbox_ha_return(uuid,uuid)
returns jsonb language sql security definer set search_path=''
as $$
  select pilotoki_payment_private.get_sandbox_tournament_payment_return($1,$2);
$$;
revoke all on function pilotoki_payment_private.user_sandbox_ha_return(uuid,uuid)
  from public,anon,authenticated,service_role,pilotoki_ha_sandbox_webhook,pilotoki_ha_sandbox_maintenance;
grant execute on function pilotoki_payment_private.user_sandbox_ha_return(uuid,uuid)
  to pilotoki_ha_sandbox_user;

-- Isolate the read-only return endpoint from the CI administrator first.
-- This owner cannot read credentials, write payments, or bypass sandbox RLS.
create role pilotoki_ha_user_return_owner nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
grant usage on schema pilotoki_payment_private,public to pilotoki_ha_user_return_owner;
grant select(id,team_id,tournament_id,club_id,environment,status,payment_id,order_id,paid_at)
  on pilotoki_payment_private.helloasso_tournament_attempts to pilotoki_ha_user_return_owner;
create policy ha_user_return_attempt_read on pilotoki_payment_private.helloasso_tournament_attempts
  for select to pilotoki_ha_user_return_owner using (environment='sandbox');
grant select(id,tournament_id,submitted_by) on public.tournament_teams to pilotoki_ha_user_return_owner;
grant select(id,club_id) on public.tournaments to pilotoki_ha_user_return_owner;
grant execute on function pilotoki_payment_private.get_sandbox_tournament_payment_return(uuid,uuid)
  to pilotoki_ha_user_return_owner;
alter function pilotoki_payment_private.user_sandbox_ha_return(uuid,uuid)
  owner to pilotoki_ha_user_return_owner;

create function pilotoki_payment_private.user_sandbox_ha_preferences(uuid,uuid)
returns jsonb language sql security definer set search_path=''
as $$
  select pilotoki_payment_private.get_activity_payment_preferences($1,$2,'sandbox');
$$;
revoke all on function pilotoki_payment_private.user_sandbox_ha_preferences(uuid,uuid)
  from public,anon,authenticated,service_role,pilotoki_ha_sandbox_webhook,pilotoki_ha_sandbox_maintenance;
grant execute on function pilotoki_payment_private.user_sandbox_ha_preferences(uuid,uuid)
  to pilotoki_ha_sandbox_user;

create function pilotoki_payment_private.user_sandbox_ha_select(uuid,uuid)
returns boolean language sql security definer set search_path=''
as $$
  select pilotoki_payment_private.set_sandbox_activity_payment_preference($1,$2,'tournament','helloasso');
$$;
revoke all on function pilotoki_payment_private.user_sandbox_ha_select(uuid,uuid)
  from public,anon,authenticated,service_role,pilotoki_ha_sandbox_webhook,pilotoki_ha_sandbox_maintenance;
grant execute on function pilotoki_payment_private.user_sandbox_ha_select(uuid,uuid)
  to pilotoki_ha_sandbox_user;

create function pilotoki_payment_private.user_sandbox_ha_clear(uuid,uuid)
returns boolean language sql security definer set search_path=''
as $$
  select pilotoki_payment_private.clear_sandbox_tournament_helloasso_preference($1,$2);
$$;
revoke all on function pilotoki_payment_private.user_sandbox_ha_clear(uuid,uuid)
  from public,anon,authenticated,service_role,pilotoki_ha_sandbox_webhook,pilotoki_ha_sandbox_maintenance;
grant execute on function pilotoki_payment_private.user_sandbox_ha_clear(uuid,uuid)
  to pilotoki_ha_sandbox_user;

create function pilotoki_payment_private.user_sandbox_ha_prepare(uuid,uuid)
returns jsonb language sql security definer set search_path=''
as $$
  select pilotoki_payment_private.prepare_helloasso_tournament_checkout($1,$2,'sandbox');
$$;
revoke all on function pilotoki_payment_private.user_sandbox_ha_prepare(uuid,uuid)
  from public,anon,authenticated,service_role,pilotoki_ha_sandbox_webhook,pilotoki_ha_sandbox_maintenance;
grant execute on function pilotoki_payment_private.user_sandbox_ha_prepare(uuid,uuid)
  to pilotoki_ha_sandbox_user;

-- Sandbox preparation needs row locks on the team, provider preference and
-- connection. Lock-only UPDATE grants do not imply an RLS update policy.
create role pilotoki_ha_user_prepare_owner nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
grant usage on schema pilotoki_payment_private,public to pilotoki_ha_user_prepare_owner;
grant select on public.tournament_teams,public.tournaments to pilotoki_ha_user_prepare_owner;
grant update(id) on public.tournament_teams,public.tournaments to pilotoki_ha_user_prepare_owner;
grant select(team_id,livemode,status) on public.tournament_stripe_payment_attempts to pilotoki_ha_user_prepare_owner;
grant execute on function public.tournament_registration_is_open(uuid) to pilotoki_ha_user_prepare_owner;
grant select on pilotoki_payment_private.helloasso_tournament_attempts to pilotoki_ha_user_prepare_owner;
grant insert(club_id,tournament_id,team_id,environment,organization_slug,credential_ref,amount_cents),
  update(id) on pilotoki_payment_private.helloasso_tournament_attempts to pilotoki_ha_user_prepare_owner;
create policy ha_user_prepare_attempt_read on pilotoki_payment_private.helloasso_tournament_attempts
  for select to pilotoki_ha_user_prepare_owner using (environment='sandbox');
create policy ha_user_prepare_attempt_insert on pilotoki_payment_private.helloasso_tournament_attempts
  for insert to pilotoki_ha_user_prepare_owner with check (environment='sandbox' and status='creating');
create policy ha_user_prepare_attempt_lock on pilotoki_payment_private.helloasso_tournament_attempts
  for update to pilotoki_ha_user_prepare_owner using (environment='sandbox') with check (false);
grant select on pilotoki_payment_private.helloasso_connections to pilotoki_ha_user_prepare_owner;
grant update(credential_ref) on pilotoki_payment_private.helloasso_connections to pilotoki_ha_user_prepare_owner;
create policy ha_user_prepare_connection_read on pilotoki_payment_private.helloasso_connections
  for select to pilotoki_ha_user_prepare_owner using (environment='sandbox');
create policy ha_user_prepare_connection_lock on pilotoki_payment_private.helloasso_connections
  for update to pilotoki_ha_user_prepare_owner using (environment='sandbox') with check (false);
grant select(credential_ref,reconnect_required,refresh_claim,access_expires_at,refresh_expires_at),
  update(credential_ref) on pilotoki_payment_private.helloasso_credentials to pilotoki_ha_user_prepare_owner;
create policy ha_user_prepare_credential_read on pilotoki_payment_private.helloasso_credentials
  for select to pilotoki_ha_user_prepare_owner using (
    exists(select 1 from pilotoki_payment_private.helloasso_connections h
      where h.credential_ref=helloasso_credentials.credential_ref and h.environment='sandbox')
  );
create policy ha_user_prepare_credential_lock on pilotoki_payment_private.helloasso_credentials
  for update to pilotoki_ha_user_prepare_owner using (
    exists(select 1 from pilotoki_payment_private.helloasso_connections h
      where h.credential_ref=helloasso_credentials.credential_ref and h.environment='sandbox')
  ) with check (false);
grant select(club_id,environment,activity,provider),update(club_id)
  on pilotoki_payment_private.activity_preferences to pilotoki_ha_user_prepare_owner;
create policy ha_user_prepare_preference_read on pilotoki_payment_private.activity_preferences
  for select to pilotoki_ha_user_prepare_owner using (environment='sandbox');
create policy ha_user_prepare_preference_lock on pilotoki_payment_private.activity_preferences
  for update to pilotoki_ha_user_prepare_owner using (environment='sandbox') with check (false);
grant execute on function pilotoki_payment_private.prepare_helloasso_tournament_checkout(uuid,uuid,text)
  to pilotoki_ha_user_prepare_owner;
alter function pilotoki_payment_private.user_sandbox_ha_prepare(uuid,uuid)
  owner to pilotoki_ha_user_prepare_owner;

create function pilotoki_payment_private.user_sandbox_ha_checkout_key(uuid,uuid,text,uuid)
returns jsonb language sql security definer set search_path=''
as $$
  select pilotoki_payment_private.load_helloasso_checkout_credential($1,$2,'sandbox',$3,$4);
$$;
revoke all on function pilotoki_payment_private.user_sandbox_ha_checkout_key(uuid,uuid,text,uuid)
  from public,anon,authenticated,service_role,pilotoki_ha_sandbox_webhook,pilotoki_ha_sandbox_maintenance;
grant execute on function pilotoki_payment_private.user_sandbox_ha_checkout_key(uuid,uuid,text,uuid)
  to pilotoki_ha_sandbox_user;

create function pilotoki_payment_private.user_sandbox_ha_save(uuid,text,bigint,text)
returns boolean language sql security definer set search_path=''
as $$
  select pilotoki_payment_private.save_helloasso_tournament_checkout($1,'sandbox',$2,$3,$4);
$$;
revoke all on function pilotoki_payment_private.user_sandbox_ha_save(uuid,text,bigint,text)
  from public,anon,authenticated,service_role,pilotoki_ha_sandbox_webhook,pilotoki_ha_sandbox_maintenance;
grant execute on function pilotoki_payment_private.user_sandbox_ha_save(uuid,text,bigint,text)
  to pilotoki_ha_sandbox_user;

create function pilotoki_payment_private.user_sandbox_ha_uncertain(uuid,text)
returns boolean language sql security definer set search_path=''
as $$
  select pilotoki_payment_private.mark_helloasso_checkout_uncertain($1,'sandbox',$2);
$$;
revoke all on function pilotoki_payment_private.user_sandbox_ha_uncertain(uuid,text)
  from public,anon,authenticated,service_role,pilotoki_ha_sandbox_webhook,pilotoki_ha_sandbox_maintenance;
grant execute on function pilotoki_payment_private.user_sandbox_ha_uncertain(uuid,text)
  to pilotoki_ha_sandbox_user;

-- Persist only checkout identifiers and uncertain state. This owner cannot
-- confirm payment, alter beneficiary/amount, or access provider credentials.
create role pilotoki_ha_user_checkout_write_owner nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
grant usage on schema pilotoki_payment_private to pilotoki_ha_user_checkout_write_owner;
grant select on pilotoki_payment_private.helloasso_tournament_attempts to pilotoki_ha_user_checkout_write_owner;
grant update(checkout_intent_id,checkout_redirect_url,status)
  on pilotoki_payment_private.helloasso_tournament_attempts to pilotoki_ha_user_checkout_write_owner;
create policy ha_user_checkout_write_read on pilotoki_payment_private.helloasso_tournament_attempts
  for select to pilotoki_ha_user_checkout_write_owner using (environment='sandbox');
create policy ha_user_checkout_write_update on pilotoki_payment_private.helloasso_tournament_attempts
  for update to pilotoki_ha_user_checkout_write_owner
  using (environment='sandbox' and status in ('creating','open','uncertain'))
  with check (environment='sandbox' and status in ('open','uncertain'));
grant execute on function
  pilotoki_payment_private.save_helloasso_tournament_checkout(uuid,text,text,bigint,text),
  pilotoki_payment_private.mark_helloasso_checkout_uncertain(uuid,text,text)
  to pilotoki_ha_user_checkout_write_owner;
alter function pilotoki_payment_private.user_sandbox_ha_save(uuid,text,bigint,text)
  owner to pilotoki_ha_user_checkout_write_owner;
alter function pilotoki_payment_private.user_sandbox_ha_uncertain(uuid,text)
  owner to pilotoki_ha_user_checkout_write_owner;

create function pilotoki_payment_private.user_sandbox_ha_recovery(uuid,uuid)
returns jsonb language sql security definer set search_path=''
as $$
  select pilotoki_payment_private.load_helloasso_recovery_attempt($1,$2,'sandbox');
$$;
revoke all on function pilotoki_payment_private.user_sandbox_ha_recovery(uuid,uuid)
  from public,anon,authenticated,service_role,pilotoki_ha_sandbox_webhook,pilotoki_ha_sandbox_maintenance;
grant execute on function pilotoki_payment_private.user_sandbox_ha_recovery(uuid,uuid)
  to pilotoki_ha_sandbox_user;

-- Recovery reads only the original sandbox attempt owned by the actor.
-- Keep it separate from the owner that can read provider credentials.
create role pilotoki_ha_user_recovery_owner nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
grant usage on schema pilotoki_payment_private,public to pilotoki_ha_user_recovery_owner;
grant select(id,team_id,tournament_id,club_id,credential_ref,organization_slug,environment,checkout_intent_id,status,created_at)
  on pilotoki_payment_private.helloasso_tournament_attempts to pilotoki_ha_user_recovery_owner;
create policy ha_user_recovery_attempt_read on pilotoki_payment_private.helloasso_tournament_attempts
  for select to pilotoki_ha_user_recovery_owner using (environment='sandbox');
grant select(id,tournament_id,submitted_by) on public.tournament_teams to pilotoki_ha_user_recovery_owner;
grant select(id,club_id) on public.tournaments to pilotoki_ha_user_recovery_owner;
grant execute on function pilotoki_payment_private.load_helloasso_recovery_attempt(uuid,uuid,text)
  to pilotoki_ha_user_recovery_owner;
alter function pilotoki_payment_private.user_sandbox_ha_recovery(uuid,uuid)
  owner to pilotoki_ha_user_recovery_owner;

create function pilotoki_payment_private.user_sandbox_ha_inspection_key(uuid,uuid,text,uuid,bigint)
returns jsonb language sql security definer set search_path=''
as $$
  select pilotoki_payment_private.load_helloasso_inspection_credential($1,$2,'sandbox',$3,$4,$5);
$$;
revoke all on function pilotoki_payment_private.user_sandbox_ha_inspection_key(uuid,uuid,text,uuid,bigint)
  from public,anon,authenticated,service_role,pilotoki_ha_sandbox_webhook,pilotoki_ha_sandbox_maintenance;
grant execute on function pilotoki_payment_private.user_sandbox_ha_inspection_key(uuid,uuid,text,uuid,bigint)
  to pilotoki_ha_sandbox_user;

-- Read-only encrypted credential lookup for checkout and recovery.
-- No token rotation, no payment writes, and no production credentials.
create role pilotoki_ha_user_checkout_key_owner nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
grant usage on schema pilotoki_payment_private,public to pilotoki_ha_user_checkout_key_owner;
grant select(id,club_id,tournament_id,team_id,environment,organization_slug,credential_ref,status,checkout_intent_id)
  on pilotoki_payment_private.helloasso_tournament_attempts to pilotoki_ha_user_checkout_key_owner;
create policy ha_user_checkout_key_attempt_read on pilotoki_payment_private.helloasso_tournament_attempts
  for select to pilotoki_ha_user_checkout_key_owner using (environment='sandbox');
grant select(credential_ref,club_id,environment,organization_slug,disconnected_at,verified_at,charges_enabled,cash_in_compliance)
  on pilotoki_payment_private.helloasso_connections to pilotoki_ha_user_checkout_key_owner;
create policy ha_user_checkout_key_connection_read on pilotoki_payment_private.helloasso_connections
  for select to pilotoki_ha_user_checkout_key_owner using (environment='sandbox');
grant select(credential_ref,key_version,nonce,ciphertext,reconnect_required,refresh_claim,access_expires_at,refresh_expires_at)
  on pilotoki_payment_private.helloasso_credentials to pilotoki_ha_user_checkout_key_owner;
create policy ha_user_checkout_key_credential_read on pilotoki_payment_private.helloasso_credentials
  for select to pilotoki_ha_user_checkout_key_owner using (
    exists(select 1 from pilotoki_payment_private.helloasso_connections h
      where h.credential_ref=helloasso_credentials.credential_ref and h.environment='sandbox')
  );
grant select(club_id,environment,activity,provider)
  on pilotoki_payment_private.activity_preferences to pilotoki_ha_user_checkout_key_owner;
create policy ha_user_checkout_key_preference_read on pilotoki_payment_private.activity_preferences
  for select to pilotoki_ha_user_checkout_key_owner using (environment='sandbox');
grant select(id,tournament_id,status) on public.tournament_teams to pilotoki_ha_user_checkout_key_owner;
grant select on public.tournaments to pilotoki_ha_user_checkout_key_owner;
grant execute on function public.tournament_registration_is_open(uuid) to pilotoki_ha_user_checkout_key_owner;
grant execute on function
  pilotoki_payment_private.load_helloasso_checkout_credential(uuid,uuid,text,text,uuid),
  pilotoki_payment_private.load_helloasso_inspection_credential(uuid,uuid,text,text,uuid,bigint)
  to pilotoki_ha_user_checkout_key_owner;
alter function pilotoki_payment_private.user_sandbox_ha_checkout_key(uuid,uuid,text,uuid)
  owner to pilotoki_ha_user_checkout_key_owner;
alter function pilotoki_payment_private.user_sandbox_ha_inspection_key(uuid,uuid,text,uuid,bigint)
  owner to pilotoki_ha_user_checkout_key_owner;

create function pilotoki_payment_private.user_sandbox_ha_prepare_refund(uuid,uuid,uuid,uuid,uuid)
returns jsonb language sql security definer set search_path=''
as $$
  select pilotoki_payment_private.prepare_scoped_helloasso_tournament_refund($1,$2,$3,$4,$5,'sandbox');
$$;
revoke all on function pilotoki_payment_private.user_sandbox_ha_prepare_refund(uuid,uuid,uuid,uuid,uuid)
  from public,anon,authenticated,service_role,pilotoki_ha_sandbox_webhook,pilotoki_ha_sandbox_maintenance;
grant execute on function pilotoki_payment_private.user_sandbox_ha_prepare_refund(uuid,uuid,uuid,uuid,uuid)
  to pilotoki_ha_sandbox_user;

create function pilotoki_payment_private.user_sandbox_ha_refund_sources(uuid,uuid,uuid,uuid)
returns jsonb language sql security definer set search_path=''
as $$
  select pilotoki_payment_private.list_sandbox_helloasso_refund_sources($1,$2,$3,$4);
$$;
revoke all on function pilotoki_payment_private.user_sandbox_ha_refund_sources(uuid,uuid,uuid,uuid)
  from public,anon,authenticated,service_role,pilotoki_ha_sandbox_webhook,pilotoki_ha_sandbox_maintenance;
grant execute on function pilotoki_payment_private.user_sandbox_ha_refund_sources(uuid,uuid,uuid,uuid)
  to pilotoki_ha_sandbox_user;

create function pilotoki_payment_private.user_sandbox_ha_refund_history(uuid,uuid,uuid,uuid)
returns jsonb language sql security definer set search_path=''
as $$
  select pilotoki_payment_private.list_sandbox_helloasso_refund_history($1,$2,$3,$4);
$$;
revoke all on function pilotoki_payment_private.user_sandbox_ha_refund_history(uuid,uuid,uuid,uuid)
  from public,anon,authenticated,service_role,pilotoki_ha_sandbox_webhook,pilotoki_ha_sandbox_maintenance;
grant execute on function pilotoki_payment_private.user_sandbox_ha_refund_history(uuid,uuid,uuid,uuid)
  to pilotoki_ha_sandbox_user;

create function pilotoki_payment_private.user_sandbox_ha_claim_refund(uuid,uuid,uuid)
returns jsonb language sql security definer set search_path=''
as $$
  select pilotoki_payment_private.claim_helloasso_refund_submission($1,$2,$3,'sandbox');
$$;
revoke all on function pilotoki_payment_private.user_sandbox_ha_claim_refund(uuid,uuid,uuid)
  from public,anon,authenticated,service_role,pilotoki_ha_sandbox_webhook,pilotoki_ha_sandbox_maintenance;
grant execute on function pilotoki_payment_private.user_sandbox_ha_claim_refund(uuid,uuid,uuid)
  to pilotoki_ha_sandbox_user;

create function pilotoki_payment_private.user_sandbox_ha_refund_key(uuid,uuid,uuid,uuid)
returns jsonb language sql security definer set search_path=''
as $$
  select pilotoki_payment_private.load_helloasso_refund_submission_credential($1,$2,$3,$4,'sandbox');
$$;
revoke all on function pilotoki_payment_private.user_sandbox_ha_refund_key(uuid,uuid,uuid,uuid)
  from public,anon,authenticated,service_role,pilotoki_ha_sandbox_webhook,pilotoki_ha_sandbox_maintenance;
grant execute on function pilotoki_payment_private.user_sandbox_ha_refund_key(uuid,uuid,uuid,uuid)
  to pilotoki_ha_sandbox_user;

create function pilotoki_payment_private.user_sandbox_ha_refund_outcome(uuid,uuid,uuid,text)
returns boolean language sql security definer set search_path=''
as $$
  select pilotoki_payment_private.save_helloasso_refund_submission_outcome($1,$2,$3,'sandbox',$4);
$$;
revoke all on function pilotoki_payment_private.user_sandbox_ha_refund_outcome(uuid,uuid,uuid,text)
  from public,anon,authenticated,service_role,pilotoki_ha_sandbox_webhook,pilotoki_ha_sandbox_maintenance;
grant execute on function pilotoki_payment_private.user_sandbox_ha_refund_outcome(uuid,uuid,uuid,text)
  to pilotoki_ha_sandbox_user;

-- Refund submission results are not financial confirmation. This owner may
-- only record pending or uncertain outcomes against an existing sandbox claim.
create role pilotoki_ha_user_refund_outcome_owner nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
grant usage on schema pilotoki_payment_private to pilotoki_ha_user_refund_outcome_owner;
grant select(id,club_id,environment) on pilotoki_payment_private.helloasso_tournament_attempts
  to pilotoki_ha_user_refund_outcome_owner;
create policy ha_user_refund_outcome_attempt_read on pilotoki_payment_private.helloasso_tournament_attempts
  for select to pilotoki_ha_user_refund_outcome_owner using (environment='sandbox');
grant select(id,attempt_id,submission_id,status),update(status)
  on pilotoki_payment_private.helloasso_tournament_refunds to pilotoki_ha_user_refund_outcome_owner;
create policy ha_user_refund_outcome_read on pilotoki_payment_private.helloasso_tournament_refunds
  for select to pilotoki_ha_user_refund_outcome_owner using (
    exists(select 1 from pilotoki_payment_private.helloasso_tournament_attempts a
      where a.id=attempt_id and a.environment='sandbox')
  );
create policy ha_user_refund_outcome_update on pilotoki_payment_private.helloasso_tournament_refunds
  for update to pilotoki_ha_user_refund_outcome_owner
  using (status in ('submitting','pending','uncertain') and
    exists(select 1 from pilotoki_payment_private.helloasso_tournament_attempts a
      where a.id=attempt_id and a.environment='sandbox'))
  with check (status in ('pending','uncertain') and
    exists(select 1 from pilotoki_payment_private.helloasso_tournament_attempts a
      where a.id=attempt_id and a.environment='sandbox'));
grant execute on function pilotoki_payment_private.save_helloasso_refund_submission_outcome(uuid,uuid,uuid,text,text)
  to pilotoki_ha_user_refund_outcome_owner;
alter function pilotoki_payment_private.user_sandbox_ha_refund_outcome(uuid,uuid,uuid,text)
  owner to pilotoki_ha_user_refund_outcome_owner;

-- Refund preparation and one-shot submission share the same lock order.
-- The owner cannot confirm a refund or read encrypted token material.
create role pilotoki_ha_user_refund_prepare_owner nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
grant usage on schema pilotoki_payment_private,pilotoki_private,public to pilotoki_ha_user_refund_prepare_owner;
grant select(club_id,profile_id,role_id),update(role_id) on public.club_memberships to pilotoki_ha_user_refund_prepare_owner;
grant select(role_id,permission_key),update(permission_key) on public.club_role_permissions to pilotoki_ha_user_refund_prepare_owner;
grant select(business_user_id,club_id,revoked_at,expires_at),update(business_user_id)
  on pilotoki_private.platform_admin_leases to pilotoki_ha_user_refund_prepare_owner;
create policy ha_refund_prepare_lease_read on pilotoki_private.platform_admin_leases
  for select to pilotoki_ha_user_refund_prepare_owner using (true);
create policy ha_refund_prepare_lease_lock on pilotoki_private.platform_admin_leases
  for update to pilotoki_ha_user_refund_prepare_owner using (true) with check (false);
grant select(id,tournament_id),update(id) on public.tournament_teams to pilotoki_ha_user_refund_prepare_owner;
grant select(id,club_id) on public.tournaments to pilotoki_ha_user_refund_prepare_owner;
grant select,update(id) on pilotoki_payment_private.helloasso_tournament_attempts to pilotoki_ha_user_refund_prepare_owner;
create policy ha_refund_prepare_attempt_read on pilotoki_payment_private.helloasso_tournament_attempts
  for select to pilotoki_ha_user_refund_prepare_owner using (environment='sandbox');
create policy ha_refund_prepare_attempt_lock on pilotoki_payment_private.helloasso_tournament_attempts
  for update to pilotoki_ha_user_refund_prepare_owner using (environment='sandbox') with check (false);
grant select,insert(attempt_id,requested_by,amount_cents),update(status,submission_id,submission_started_at)
  on pilotoki_payment_private.helloasso_tournament_refunds to pilotoki_ha_user_refund_prepare_owner;
create policy ha_refund_prepare_read on pilotoki_payment_private.helloasso_tournament_refunds
  for select to pilotoki_ha_user_refund_prepare_owner using (
    exists(select 1 from pilotoki_payment_private.helloasso_tournament_attempts a where a.id=attempt_id and a.environment='sandbox'));
create policy ha_refund_prepare_insert on pilotoki_payment_private.helloasso_tournament_refunds
  for insert to pilotoki_ha_user_refund_prepare_owner with check (
    status='requested' and exists(select 1 from pilotoki_payment_private.helloasso_tournament_attempts a where a.id=attempt_id and a.environment='sandbox'));
create policy ha_refund_prepare_claim on pilotoki_payment_private.helloasso_tournament_refunds
  for update to pilotoki_ha_user_refund_prepare_owner
  using (exists(select 1 from pilotoki_payment_private.helloasso_tournament_attempts a where a.id=attempt_id and a.environment='sandbox'))
  with check (status='submitting' and exists(select 1 from pilotoki_payment_private.helloasso_tournament_attempts a where a.id=attempt_id and a.environment='sandbox'));
grant select(club_id,environment,organization_slug,credential_ref,refunds_enabled,verified_at,disconnected_at),update(credential_ref)
  on pilotoki_payment_private.helloasso_connections to pilotoki_ha_user_refund_prepare_owner;
create policy ha_refund_prepare_connection_read on pilotoki_payment_private.helloasso_connections
  for select to pilotoki_ha_user_refund_prepare_owner using (environment='sandbox');
create policy ha_refund_prepare_connection_lock on pilotoki_payment_private.helloasso_connections
  for update to pilotoki_ha_user_refund_prepare_owner using (environment='sandbox') with check (false);
grant select(credential_ref,reconnect_required,refresh_claim,access_expires_at,refresh_expires_at),update(credential_ref)
  on pilotoki_payment_private.helloasso_credentials to pilotoki_ha_user_refund_prepare_owner;
create policy ha_refund_prepare_credential_read on pilotoki_payment_private.helloasso_credentials
  for select to pilotoki_ha_user_refund_prepare_owner using (
    exists(select 1 from pilotoki_payment_private.helloasso_connections h where h.credential_ref=helloasso_credentials.credential_ref and h.environment='sandbox'));
create policy ha_refund_prepare_credential_lock on pilotoki_payment_private.helloasso_credentials
  for update to pilotoki_ha_user_refund_prepare_owner using (
    exists(select 1 from pilotoki_payment_private.helloasso_connections h where h.credential_ref=helloasso_credentials.credential_ref and h.environment='sandbox')) with check (false);
grant execute on function
  pilotoki_payment_private.lock_helloasso_payment_authorization(uuid,uuid),
  pilotoki_payment_private.prepare_scoped_helloasso_tournament_refund(uuid,uuid,uuid,uuid,uuid,text),
  pilotoki_payment_private.prepare_helloasso_tournament_refund(uuid,uuid,uuid,text),
  pilotoki_payment_private.claim_helloasso_refund_submission(uuid,uuid,uuid,text)
  to pilotoki_ha_user_refund_prepare_owner;
alter function pilotoki_payment_private.user_sandbox_ha_prepare_refund(uuid,uuid,uuid,uuid,uuid)
  owner to pilotoki_ha_user_refund_prepare_owner;
alter function pilotoki_payment_private.user_sandbox_ha_claim_refund(uuid,uuid,uuid)
  owner to pilotoki_ha_user_refund_prepare_owner;

-- Refund history and eligibility use the same authorization lock as refund
-- preparation, but never need access to ciphertext or payment write grants.
create role pilotoki_ha_user_refund_read_owner nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
grant usage on schema pilotoki_payment_private,pilotoki_private,public to pilotoki_ha_user_refund_read_owner;
grant select(club_id,profile_id,role_id),update(role_id) on public.club_memberships to pilotoki_ha_user_refund_read_owner;
grant select(role_id,permission_key),update(permission_key) on public.club_role_permissions to pilotoki_ha_user_refund_read_owner;
grant select(business_user_id,club_id,revoked_at,expires_at),update(business_user_id)
  on pilotoki_private.platform_admin_leases to pilotoki_ha_user_refund_read_owner;
create policy ha_refund_read_lease on pilotoki_private.platform_admin_leases
  for select to pilotoki_ha_user_refund_read_owner using (true);
create policy ha_refund_read_lease_lock on pilotoki_private.platform_admin_leases
  for update to pilotoki_ha_user_refund_read_owner using (true) with check (false);
grant select(id,tournament_id) on public.tournament_teams to pilotoki_ha_user_refund_read_owner;
grant select(id,club_id) on public.tournaments to pilotoki_ha_user_refund_read_owner;
grant select(id,club_id,tournament_id,team_id,environment,status,payment_id,order_id,paid_at,amount_cents,organization_slug,credential_ref)
  on pilotoki_payment_private.helloasso_tournament_attempts to pilotoki_ha_user_refund_read_owner;
create policy ha_refund_read_attempt on pilotoki_payment_private.helloasso_tournament_attempts
  for select to pilotoki_ha_user_refund_read_owner using (environment='sandbox');
grant select(id,attempt_id,amount_cents,status,requested_at)
  on pilotoki_payment_private.helloasso_tournament_refunds to pilotoki_ha_user_refund_read_owner;
create policy ha_refund_read_history on pilotoki_payment_private.helloasso_tournament_refunds
  for select to pilotoki_ha_user_refund_read_owner using (
    exists(select 1 from pilotoki_payment_private.helloasso_tournament_attempts a where a.id=attempt_id and a.environment='sandbox'));
grant select(club_id,environment,organization_slug,credential_ref,refunds_enabled,verified_at,disconnected_at)
  on pilotoki_payment_private.helloasso_connections to pilotoki_ha_user_refund_read_owner;
create policy ha_refund_read_connection on pilotoki_payment_private.helloasso_connections
  for select to pilotoki_ha_user_refund_read_owner using (environment='sandbox');
grant select(credential_ref,reconnect_required,refresh_claim,access_expires_at,refresh_expires_at)
  on pilotoki_payment_private.helloasso_credentials to pilotoki_ha_user_refund_read_owner;
create policy ha_refund_read_credential on pilotoki_payment_private.helloasso_credentials
  for select to pilotoki_ha_user_refund_read_owner using (
    exists(select 1 from pilotoki_payment_private.helloasso_connections h where h.credential_ref=helloasso_credentials.credential_ref and h.environment='sandbox'));
grant execute on function
  pilotoki_payment_private.lock_helloasso_payment_authorization(uuid,uuid),
  pilotoki_payment_private.list_sandbox_helloasso_refund_sources(uuid,uuid,uuid,uuid),
  pilotoki_payment_private.list_sandbox_helloasso_refund_history(uuid,uuid,uuid,uuid)
  to pilotoki_ha_user_refund_read_owner;
alter function pilotoki_payment_private.user_sandbox_ha_refund_sources(uuid,uuid,uuid,uuid)
  owner to pilotoki_ha_user_refund_read_owner;
alter function pilotoki_payment_private.user_sandbox_ha_refund_history(uuid,uuid,uuid,uuid)
  owner to pilotoki_ha_user_refund_read_owner;

-- Refund credential access is confined to the original, freshly claimed
-- sandbox refund. Row locks require UPDATE grants, but RLS denies writes.
create role pilotoki_ha_user_refund_key_owner nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
grant usage on schema pilotoki_payment_private,pilotoki_private,public to pilotoki_ha_user_refund_key_owner;
grant select(club_id,profile_id,role_id),update(role_id) on public.club_memberships to pilotoki_ha_user_refund_key_owner;
grant select(role_id,permission_key),update(permission_key) on public.club_role_permissions to pilotoki_ha_user_refund_key_owner;
grant select(business_user_id,club_id,revoked_at,expires_at),update(business_user_id)
  on pilotoki_private.platform_admin_leases to pilotoki_ha_user_refund_key_owner;
create policy ha_refund_key_lease_read on pilotoki_private.platform_admin_leases
  for select to pilotoki_ha_user_refund_key_owner using (true);
create policy ha_refund_key_lease_lock on pilotoki_private.platform_admin_leases
  for update to pilotoki_ha_user_refund_key_owner using (true) with check (false);
grant select(id,club_id,environment,organization_slug,credential_ref,status,payment_id,amount_cents),update(id)
  on pilotoki_payment_private.helloasso_tournament_attempts to pilotoki_ha_user_refund_key_owner;
create policy ha_refund_key_attempt_read on pilotoki_payment_private.helloasso_tournament_attempts
  for select to pilotoki_ha_user_refund_key_owner using (environment='sandbox');
create policy ha_refund_key_attempt_lock on pilotoki_payment_private.helloasso_tournament_attempts
  for update to pilotoki_ha_user_refund_key_owner using (environment='sandbox') with check (false);
grant select(id,attempt_id,submission_id,requested_by,status,submission_started_at,amount_cents),update(id)
  on pilotoki_payment_private.helloasso_tournament_refunds to pilotoki_ha_user_refund_key_owner;
create policy ha_refund_key_refund_read on pilotoki_payment_private.helloasso_tournament_refunds
  for select to pilotoki_ha_user_refund_key_owner using (
    exists(select 1 from pilotoki_payment_private.helloasso_tournament_attempts a where a.id=attempt_id and a.environment='sandbox'));
create policy ha_refund_key_refund_lock on pilotoki_payment_private.helloasso_tournament_refunds
  for update to pilotoki_ha_user_refund_key_owner using (
    exists(select 1 from pilotoki_payment_private.helloasso_tournament_attempts a where a.id=attempt_id and a.environment='sandbox')) with check (false);
grant select(club_id,environment,organization_slug,credential_ref,refunds_enabled,verified_at,disconnected_at),update(credential_ref)
  on pilotoki_payment_private.helloasso_connections to pilotoki_ha_user_refund_key_owner;
create policy ha_refund_key_connection_read on pilotoki_payment_private.helloasso_connections
  for select to pilotoki_ha_user_refund_key_owner using (environment='sandbox');
create policy ha_refund_key_connection_lock on pilotoki_payment_private.helloasso_connections
  for update to pilotoki_ha_user_refund_key_owner using (environment='sandbox') with check (false);
grant select(credential_ref,key_version,nonce,ciphertext,reconnect_required,refresh_claim,access_expires_at,refresh_expires_at),update(credential_ref)
  on pilotoki_payment_private.helloasso_credentials to pilotoki_ha_user_refund_key_owner;
create policy ha_refund_key_credential_read on pilotoki_payment_private.helloasso_credentials
  for select to pilotoki_ha_user_refund_key_owner using (
    exists(select 1 from pilotoki_payment_private.helloasso_connections h where h.credential_ref=helloasso_credentials.credential_ref and h.environment='sandbox'));
create policy ha_refund_key_credential_lock on pilotoki_payment_private.helloasso_credentials
  for update to pilotoki_ha_user_refund_key_owner using (
    exists(select 1 from pilotoki_payment_private.helloasso_connections h where h.credential_ref=helloasso_credentials.credential_ref and h.environment='sandbox')) with check (false);
grant execute on function
  pilotoki_payment_private.lock_helloasso_payment_authorization(uuid,uuid),
  pilotoki_payment_private.load_helloasso_refund_submission_credential(uuid,uuid,uuid,uuid,text)
  to pilotoki_ha_user_refund_key_owner;
alter function pilotoki_payment_private.user_sandbox_ha_refund_key(uuid,uuid,uuid,uuid)
  owner to pilotoki_ha_user_refund_key_owner;

-- Sandbox preferences can change only the tournament HelloAsso selection.
-- Other activities and production configuration remain immutable
-- under this owner, and no encrypted token material is accessible.
create role pilotoki_ha_user_preferences_owner nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
grant usage on schema pilotoki_payment_private,pilotoki_private,public to pilotoki_ha_user_preferences_owner;
grant select(club_id,profile_id,role_id),update(role_id) on public.club_memberships to pilotoki_ha_user_preferences_owner;
grant select(role_id,permission_key),update(permission_key) on public.club_role_permissions to pilotoki_ha_user_preferences_owner;
grant select(business_user_id,club_id,revoked_at,expires_at),update(business_user_id)
  on pilotoki_private.platform_admin_leases to pilotoki_ha_user_preferences_owner;
create policy ha_user_preferences_lease_read on pilotoki_private.platform_admin_leases
  for select to pilotoki_ha_user_preferences_owner using (true);
create policy ha_user_preferences_lease_lock on pilotoki_private.platform_admin_leases
  for update to pilotoki_ha_user_preferences_owner using (true) with check (false);
grant select(club_id,environment,activity,provider,updated_at),
  insert(club_id,environment,activity,provider),update(provider,updated_at),delete
  on pilotoki_payment_private.activity_preferences to pilotoki_ha_user_preferences_owner;
create policy ha_user_preferences_read on pilotoki_payment_private.activity_preferences
  for select to pilotoki_ha_user_preferences_owner using (environment='sandbox');
create policy ha_user_preferences_insert on pilotoki_payment_private.activity_preferences
  for insert to pilotoki_ha_user_preferences_owner
  with check (environment='sandbox' and activity='tournament' and provider='helloasso');
create policy ha_user_preferences_update on pilotoki_payment_private.activity_preferences
  for update to pilotoki_ha_user_preferences_owner
  using (environment='sandbox' and activity='tournament')
  with check (environment='sandbox' and activity='tournament' and provider='helloasso');
create policy ha_user_preferences_delete on pilotoki_payment_private.activity_preferences
  for delete to pilotoki_ha_user_preferences_owner
  using (environment='sandbox' and activity='tournament' and provider='helloasso');
grant select(club_id,environment,credential_ref,verified_at,disconnected_at,charges_enabled,cash_in_compliance),
  update(credential_ref) on pilotoki_payment_private.helloasso_connections to pilotoki_ha_user_preferences_owner;
create policy ha_user_preferences_connection_read on pilotoki_payment_private.helloasso_connections
  for select to pilotoki_ha_user_preferences_owner using (environment='sandbox');
create policy ha_user_preferences_connection_lock on pilotoki_payment_private.helloasso_connections
  for update to pilotoki_ha_user_preferences_owner using (environment='sandbox') with check (false);
grant select(credential_ref,reconnect_required,refresh_claim,access_expires_at,refresh_expires_at),update(credential_ref)
  on pilotoki_payment_private.helloasso_credentials to pilotoki_ha_user_preferences_owner;
create policy ha_user_preferences_credential_read on pilotoki_payment_private.helloasso_credentials
  for select to pilotoki_ha_user_preferences_owner using (
    exists(select 1 from pilotoki_payment_private.helloasso_connections h
      where h.credential_ref=helloasso_credentials.credential_ref and h.environment='sandbox'));
create policy ha_user_preferences_credential_lock on pilotoki_payment_private.helloasso_credentials
  for update to pilotoki_ha_user_preferences_owner using (
    exists(select 1 from pilotoki_payment_private.helloasso_connections h
      where h.credential_ref=helloasso_credentials.credential_ref and h.environment='sandbox')) with check (false);
grant execute on function
  pilotoki_payment_private.lock_helloasso_payment_authorization(uuid,uuid),
  pilotoki_payment_private.get_activity_payment_preferences(uuid,uuid,text),
  pilotoki_payment_private.set_sandbox_activity_payment_preference(uuid,uuid,text,text),
  pilotoki_payment_private.clear_sandbox_tournament_helloasso_preference(uuid,uuid)
  to pilotoki_ha_user_preferences_owner;
alter function pilotoki_payment_private.user_sandbox_ha_preferences(uuid,uuid)
  owner to pilotoki_ha_user_preferences_owner;
alter function pilotoki_payment_private.user_sandbox_ha_select(uuid,uuid)
  owner to pilotoki_ha_user_preferences_owner;
alter function pilotoki_payment_private.user_sandbox_ha_clear(uuid,uuid)
  owner to pilotoki_ha_user_preferences_owner;

-- Mixed-provider dispatch must see active production attempts and production
-- HelloAsso selection to fail closed. Grant only routing metadata, never
-- credentials, payment identifiers, amounts, or write access to either ledger.
create role pilotoki_ha_user_route_owner nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
grant usage on schema pilotoki_payment_private,public to pilotoki_ha_user_route_owner;
grant select on public.tournament_teams,public.tournaments to pilotoki_ha_user_route_owner;
grant execute on function public.tournament_registration_is_open(uuid) to pilotoki_ha_user_route_owner;
grant select(team_id,club_id,tournament_id,livemode,status)
  on public.tournament_stripe_payment_attempts to pilotoki_ha_user_route_owner;
grant select(team_id,club_id,tournament_id,environment,status)
  on pilotoki_payment_private.helloasso_tournament_attempts to pilotoki_ha_user_route_owner;
create policy ha_user_route_attempt_read on pilotoki_payment_private.helloasso_tournament_attempts
  for select to pilotoki_ha_user_route_owner
  using (status in ('creating','open','processing','paid','uncertain','refunded'));
grant select(club_id,environment,activity,provider)
  on pilotoki_payment_private.activity_preferences to pilotoki_ha_user_route_owner;
create policy ha_user_route_preference_read on pilotoki_payment_private.activity_preferences
  for select to pilotoki_ha_user_route_owner using (activity='tournament' and provider='helloasso');
grant select(club_id,environment,credential_ref,disconnected_at,verified_at,charges_enabled,cash_in_compliance)
  on pilotoki_payment_private.helloasso_connections to pilotoki_ha_user_route_owner;
create policy ha_user_route_connection_read on pilotoki_payment_private.helloasso_connections
  for select to pilotoki_ha_user_route_owner using (environment='sandbox');
grant select(credential_ref,reconnect_required,refresh_claim,access_expires_at,refresh_expires_at)
  on pilotoki_payment_private.helloasso_credentials to pilotoki_ha_user_route_owner;
create policy ha_user_route_credential_read on pilotoki_payment_private.helloasso_credentials
  for select to pilotoki_ha_user_route_owner using (
    exists(select 1 from pilotoki_payment_private.helloasso_connections h where h.credential_ref=helloasso_credentials.credential_ref and h.environment='sandbox'));
grant execute on function
  pilotoki_payment_private.resolve_sandbox_tournament_payment_route(uuid,uuid),
  pilotoki_payment_private.resolve_sandbox_tournament_payment_dispatch(uuid,uuid)
  to pilotoki_ha_user_route_owner;
alter function pilotoki_payment_private.user_sandbox_ha_route(uuid,uuid)
  owner to pilotoki_ha_user_route_owner;
alter function pilotoki_payment_private.user_sandbox_ha_dispatch(uuid,uuid)
  owner to pilotoki_ha_user_route_owner;
