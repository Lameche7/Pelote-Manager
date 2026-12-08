-- Experimental sandbox-only maintenance entry points, disposable CI only.
-- No dynamic SQL or caller-controlled environment. No direct table grants.
-- These narrowly scoped definer wrappers are owned by the CI administrator;
-- a separately reviewed minimal non-login owner is required before activation.

create function pilotoki_payment_private.claim_sandbox_ha_payment_checks(integer)
returns table(attempt_id uuid,generation bigint,claim_id uuid) language sql security definer set search_path=''
as $$
  select * from pilotoki_payment_private.claim_helloasso_tournament_verification('sandbox',$1);
$$;
revoke all on function pilotoki_payment_private.claim_sandbox_ha_payment_checks(integer)
  from public,anon,authenticated,service_role,pilotoki_ha_sandbox_user,pilotoki_ha_sandbox_webhook;
grant execute on function pilotoki_payment_private.claim_sandbox_ha_payment_checks(integer)
  to pilotoki_ha_sandbox_maintenance;

create function pilotoki_payment_private.finish_sandbox_ha_payment_check(uuid,bigint,uuid,boolean)
returns boolean language sql security definer set search_path=''
as $$
  select case when exists(select 1 from pilotoki_payment_private.helloasso_tournament_attempts where id=$1 and environment='sandbox') then pilotoki_payment_private.finish_helloasso_tournament_verification($1,$2,$3,$4) else false end;
$$;
revoke all on function pilotoki_payment_private.finish_sandbox_ha_payment_check(uuid,bigint,uuid,boolean)
  from public,anon,authenticated,service_role,pilotoki_ha_sandbox_user,pilotoki_ha_sandbox_webhook;
grant execute on function pilotoki_payment_private.finish_sandbox_ha_payment_check(uuid,bigint,uuid,boolean)
  to pilotoki_ha_sandbox_maintenance;

create function pilotoki_payment_private.read_sandbox_ha_payment_check(uuid,bigint,uuid)
returns jsonb language sql security definer set search_path=''
as $$
  select pilotoki_payment_private.load_sandbox_helloasso_verification_attempt($1,$2,$3);
$$;
revoke all on function pilotoki_payment_private.read_sandbox_ha_payment_check(uuid,bigint,uuid)
  from public,anon,authenticated,service_role,pilotoki_ha_sandbox_user,pilotoki_ha_sandbox_webhook;
grant execute on function pilotoki_payment_private.read_sandbox_ha_payment_check(uuid,bigint,uuid)
  to pilotoki_ha_sandbox_maintenance;

create function pilotoki_payment_private.confirm_sandbox_ha_payment(uuid,uuid,uuid,text,bigint,bigint,bigint,integer,bigint,uuid)
returns boolean language sql security definer set search_path=''
as $$
  select pilotoki_payment_private.record_helloasso_verified_payment($1,$2,$3,'sandbox',$4,$5,$6,$7,$8,$9,$10);
$$;
revoke all on function pilotoki_payment_private.confirm_sandbox_ha_payment(uuid,uuid,uuid,text,bigint,bigint,bigint,integer,bigint,uuid)
  from public,anon,authenticated,service_role,pilotoki_ha_sandbox_user,pilotoki_ha_sandbox_webhook;
grant execute on function pilotoki_payment_private.confirm_sandbox_ha_payment(uuid,uuid,uuid,text,bigint,bigint,bigint,integer,bigint,uuid)
  to pilotoki_ha_sandbox_maintenance;

create function pilotoki_payment_private.read_sandbox_ha_payment_key(uuid,bigint,uuid)
returns jsonb language sql security definer set search_path=''
as $$
  select pilotoki_payment_private.load_sandbox_helloasso_verification_credential($1,$2,$3);
$$;
revoke all on function pilotoki_payment_private.read_sandbox_ha_payment_key(uuid,bigint,uuid)
  from public,anon,authenticated,service_role,pilotoki_ha_sandbox_user,pilotoki_ha_sandbox_webhook;
grant execute on function pilotoki_payment_private.read_sandbox_ha_payment_key(uuid,bigint,uuid)
  to pilotoki_ha_sandbox_maintenance;

create function pilotoki_payment_private.read_sandbox_ha_refund_check(uuid,uuid)
returns jsonb language sql security definer set search_path=''
as $$
  select pilotoki_payment_private.load_helloasso_refund_reconciliation($1,$2,'sandbox');
$$;
revoke all on function pilotoki_payment_private.read_sandbox_ha_refund_check(uuid,uuid)
  from public,anon,authenticated,service_role,pilotoki_ha_sandbox_user,pilotoki_ha_sandbox_webhook;
grant execute on function pilotoki_payment_private.read_sandbox_ha_refund_check(uuid,uuid)
  to pilotoki_ha_sandbox_maintenance;

create function pilotoki_payment_private.read_sandbox_ha_refund_key(uuid,uuid,uuid,text,uuid,bigint,bigint,integer)
returns jsonb language sql security definer set search_path=''
as $$
  select pilotoki_payment_private.load_helloasso_refund_reconciliation_credential($1,$2,$3,'sandbox',$4,$5,$6,$7,$8);
$$;
revoke all on function pilotoki_payment_private.read_sandbox_ha_refund_key(uuid,uuid,uuid,text,uuid,bigint,bigint,integer)
  from public,anon,authenticated,service_role,pilotoki_ha_sandbox_user,pilotoki_ha_sandbox_webhook;
grant execute on function pilotoki_payment_private.read_sandbox_ha_refund_key(uuid,uuid,uuid,text,uuid,bigint,bigint,integer)
  to pilotoki_ha_sandbox_maintenance;

create function pilotoki_payment_private.confirm_sandbox_ha_refund(uuid,uuid,uuid,text,bigint,bigint,integer,timestamptz)
returns boolean language sql security definer set search_path=''
as $$
  select pilotoki_payment_private.record_helloasso_verified_refund($1,$2,$3,'sandbox',$4,$5,$6,$7,$8);
$$;
revoke all on function pilotoki_payment_private.confirm_sandbox_ha_refund(uuid,uuid,uuid,text,bigint,bigint,integer,timestamptz)
  from public,anon,authenticated,service_role,pilotoki_ha_sandbox_user,pilotoki_ha_sandbox_webhook;
grant execute on function pilotoki_payment_private.confirm_sandbox_ha_refund(uuid,uuid,uuid,text,bigint,bigint,integer,timestamptz)
  to pilotoki_ha_sandbox_maintenance;

create function pilotoki_payment_private.claim_sandbox_ha_refund_checks(integer)
returns jsonb language sql security definer set search_path=''
as $$
  select pilotoki_payment_private.claim_sandbox_helloasso_refund_checks($1);
$$;
revoke all on function pilotoki_payment_private.claim_sandbox_ha_refund_checks(integer)
  from public,anon,authenticated,service_role,pilotoki_ha_sandbox_user,pilotoki_ha_sandbox_webhook;
grant execute on function pilotoki_payment_private.claim_sandbox_ha_refund_checks(integer)
  to pilotoki_ha_sandbox_maintenance;
