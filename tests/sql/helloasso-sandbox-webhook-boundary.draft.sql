-- Experimental sandbox-only webhook entry boundary, for disposable CI.
-- This narrow privilege boundary is intentional: no direct table grants
-- to the caller, no dynamic SQL, fixed search path and fixed environment.
-- In production a dedicated non-login owner with minimal privileges must
-- be provisioned and reviewed before any deployment.
create function pilotoki_payment_private.enqueue_sandbox_helloasso_webhook(
  target_attempt uuid,event_type text
) returns boolean language sql security definer set search_path=''
as $$
  select pilotoki_payment_private.enqueue_helloasso_tournament_verification(
    target_attempt,'sandbox',event_type
  );
$$;
revoke all on function pilotoki_payment_private.enqueue_sandbox_helloasso_webhook(uuid,text)
  from public,anon,authenticated,service_role,pilotoki_ha_sandbox_user,pilotoki_ha_sandbox_maintenance;
grant execute on function pilotoki_payment_private.enqueue_sandbox_helloasso_webhook(uuid,text)
  to pilotoki_ha_sandbox_webhook;
