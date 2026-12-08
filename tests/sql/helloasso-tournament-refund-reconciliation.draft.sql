-- Experimental owner-only reconciliation reads; no production migration.
create function pilotoki_payment_private.load_helloasso_refund_reconciliation(
  target_refund uuid, target_club uuid, target_environment text
) returns jsonb language sql security invoker set search_path=''
as $$
  select jsonb_build_object(
    'refund_id',r.id,'submission_id',r.submission_id,'club_id',a.club_id,
    'credential_ref',a.credential_ref,'environment',a.environment,
    'organization_slug',a.organization_slug,'order_id',a.order_id,
    'payment_id',a.payment_id,'amount_cents',a.amount_cents)
  from pilotoki_payment_private.helloasso_tournament_refunds r
  join pilotoki_payment_private.helloasso_tournament_attempts a on a.id=r.attempt_id
  where r.id=target_refund and a.club_id=target_club
    and a.environment=target_environment and a.status='paid'
    and a.order_id is not null and a.payment_id is not null
    and a.amount_cents=r.amount_cents and r.submission_id is not null
    and r.status in ('submitting','pending','uncertain');
$$;

create function pilotoki_payment_private.load_helloasso_refund_reconciliation_credential(
  target_refund uuid,target_submission uuid,target_club uuid,
  target_environment text,target_organization text,target_credential uuid,
  target_order bigint,target_payment bigint,target_amount integer
) returns jsonb language sql security invoker set search_path=''
as $$
  select jsonb_build_object('key_version',c.key_version,'nonce',c.nonce,'ciphertext',c.ciphertext)
  from pilotoki_payment_private.helloasso_tournament_refunds r
  join pilotoki_payment_private.helloasso_tournament_attempts a on a.id=r.attempt_id
  join pilotoki_payment_private.helloasso_connections h
    on h.credential_ref=a.credential_ref and h.club_id=a.club_id
    and h.environment=a.environment and h.organization_slug=a.organization_slug
  join pilotoki_payment_private.helloasso_credentials c on c.credential_ref=h.credential_ref
  where r.id=target_refund and r.submission_id=target_submission
    and r.status in ('submitting','pending','uncertain')
    and a.club_id=target_club and a.environment=target_environment
    and a.organization_slug=target_organization and a.credential_ref=target_credential
    and a.order_id=target_order and a.payment_id=target_payment
    and a.amount_cents=target_amount and r.amount_cents=target_amount
    and a.status='paid' and h.verified_at is not null and h.disconnected_at is null
    and not c.reconnect_required and c.refresh_claim is null
    and c.access_expires_at>clock_timestamp()+interval '1 minute'
    and c.refresh_expires_at>clock_timestamp();
$$;
revoke all on function pilotoki_payment_private.load_helloasso_refund_reconciliation(uuid,uuid,text) from public,anon,authenticated,service_role;
revoke all on function pilotoki_payment_private.load_helloasso_refund_reconciliation_credential(uuid,uuid,uuid,text,text,uuid,bigint,bigint,integer) from public,anon,authenticated,service_role;
-- Read-only inspection remains possible after refund permission is withdrawn.
-- No caller is authorized yet; a trusted worker must be designed separately.

-- Sandbox-only bounded work discovery. A durable cooldown avoids repeatedly
-- selecting the same unresolved refunds and starving later requests.
alter table pilotoki_payment_private.helloasso_tournament_refunds
  add column next_reconciliation_at timestamptz not null default clock_timestamp();

create function pilotoki_payment_private.claim_sandbox_helloasso_refund_checks(target_limit integer)
returns jsonb language plpgsql security invoker set search_path=''
as $$
declare
  result jsonb;
begin
  if target_limit is null or target_limit<1 or target_limit>10
  then return '[]'::jsonb; end if;
  with selected as (
    select r.id
    from pilotoki_payment_private.helloasso_tournament_refunds r
    join pilotoki_payment_private.helloasso_tournament_attempts a on a.id=r.attempt_id
    where a.environment='sandbox' and a.status='paid'
      and r.status in ('submitting','pending','uncertain')
      and r.submission_id is not null
      and r.next_reconciliation_at<=clock_timestamp()
      and a.payment_id is not null and a.order_id is not null
    order by r.next_reconciliation_at,r.id
    limit target_limit for update of r skip locked
  ), claimed as (
    update pilotoki_payment_private.helloasso_tournament_refunds r
    set next_reconciliation_at=clock_timestamp()+interval '2 minutes'
    from selected s where r.id=s.id
    returning r.id,r.attempt_id
  )
  select coalesce(jsonb_agg(jsonb_build_object('refund_id',c.id,'club_id',a.club_id)),'[]'::jsonb)
    into result from claimed c
    join pilotoki_payment_private.helloasso_tournament_attempts a on a.id=c.attempt_id;
  return result;
end;
$$;
revoke all on function pilotoki_payment_private.claim_sandbox_helloasso_refund_checks(integer) from public,anon,authenticated,service_role;
