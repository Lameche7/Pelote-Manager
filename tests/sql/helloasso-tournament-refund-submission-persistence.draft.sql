-- Experimental credential retrieval and submission outcome persistence.
-- The original one-shot claim remains immutable. No retry grant.
create function pilotoki_payment_private.load_helloasso_refund_submission_credential(
  target_refund uuid, target_submission uuid, target_actor uuid,
  target_club uuid, target_environment text
) returns jsonb language plpgsql security invoker set search_path=''
as $$
declare
  result jsonb;
begin
  if not pilotoki_payment_private.lock_helloasso_payment_authorization(target_actor,target_club)
  then return null; end if;
  select jsonb_build_object('key_version',c.key_version,'nonce',c.nonce,'ciphertext',c.ciphertext)
    into result
    from pilotoki_payment_private.helloasso_tournament_refunds r
    join pilotoki_payment_private.helloasso_tournament_attempts a on a.id=r.attempt_id
    join pilotoki_payment_private.helloasso_connections h
      on h.credential_ref=a.credential_ref and h.club_id=a.club_id
      and h.environment=a.environment and h.organization_slug=a.organization_slug
    join pilotoki_payment_private.helloasso_credentials c on c.credential_ref=h.credential_ref
    where r.id=target_refund and r.submission_id=target_submission
      and r.requested_by=target_actor and r.status='submitting'
      and r.submission_started_at>clock_timestamp()-interval '1 minute'
      and a.club_id=target_club and a.environment=target_environment
      and a.status='paid' and a.payment_id is not null and a.amount_cents=r.amount_cents
      and h.refunds_enabled and h.verified_at is not null and h.disconnected_at is null
      and not c.reconnect_required and c.refresh_claim is null
      and c.access_expires_at>clock_timestamp()+interval '1 minute'
      and c.refresh_expires_at>clock_timestamp()
    for share of r,a,h,c;
  return result;
end;
$$;

create function pilotoki_payment_private.save_helloasso_refund_submission_outcome(
  target_refund uuid, target_submission uuid, target_club uuid,
  target_environment text, outcome text
) returns boolean language plpgsql security invoker set search_path=''
as $$
declare
  current_status text;
begin
  if outcome is null or outcome not in ('pending','uncertain') then return false; end if;
  select r.status into current_status
    from pilotoki_payment_private.helloasso_tournament_refunds r
    join pilotoki_payment_private.helloasso_tournament_attempts a on a.id=r.attempt_id
    where r.id=target_refund and r.submission_id=target_submission
      and a.club_id=target_club and a.environment=target_environment
    for update of r;
  if not found then return false; end if;
  if current_status=outcome then return true; end if;
  if current_status<>'submitting' then return false; end if;
  update pilotoki_payment_private.helloasso_tournament_refunds
    set status=outcome where id=target_refund;
  return true;
end;
$$;
revoke all on function pilotoki_payment_private.load_helloasso_refund_submission_credential(uuid,uuid,uuid,uuid,text) from public,anon,authenticated,service_role;
revoke all on function pilotoki_payment_private.save_helloasso_refund_submission_outcome(uuid,uuid,uuid,text,text) from public,anon,authenticated,service_role;
-- Owner-only. Neither outcome confirms a refund or modifies the payment.
