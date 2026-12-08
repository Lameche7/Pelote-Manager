-- Experimental sandbox-only refund reconciliation queue.
-- A lease permits read-only provider inspection, never a new refund POST.
alter table pilotoki_payment_private.helloasso_tournament_refunds
  add column reconciliation_claim uuid,
  add column reconciliation_until timestamptz,
  add column reconciliation_next_at timestamptz not null default clock_timestamp(),
  add constraint helloasso_refund_reconciliation_lease_pair check (
    (reconciliation_claim is null and reconciliation_until is null)
    or (reconciliation_claim is not null and reconciliation_until is not null)
  );

create function pilotoki_payment_private.claim_sandbox_helloasso_refund_reviews(batch_limit integer)
returns jsonb language plpgsql security invoker set search_path=''
as $$
declare
  result jsonb;
begin
  if batch_limit is null or batch_limit not between 1 and 10
  then raise exception 'Invalid refund review batch'; end if;
  with candidates as (
    select r.id
    from pilotoki_payment_private.helloasso_tournament_refunds r
    join pilotoki_payment_private.helloasso_tournament_attempts a on a.id=r.attempt_id
    where a.environment='sandbox' and a.status='paid'
      and r.status in ('submitting','pending','uncertain')
      and r.submission_id is not null
      and r.submission_started_at<clock_timestamp()-interval '1 minute'
      and r.reconciliation_next_at<=clock_timestamp()
      and (r.reconciliation_until is null or r.reconciliation_until<=clock_timestamp())
    order by r.reconciliation_next_at,r.id
    limit batch_limit for update of r skip locked
  ), claimed as (
    update pilotoki_payment_private.helloasso_tournament_refunds r
      set reconciliation_claim=gen_random_uuid(),
          reconciliation_until=clock_timestamp()+interval '2 minutes'
    from candidates c where r.id=c.id
    returning r.id,r.attempt_id,r.reconciliation_claim
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'refund_id',c.id,'club_id',a.club_id,'claim_id',c.reconciliation_claim
  )),'[]'::jsonb) into result
  from claimed c join pilotoki_payment_private.helloasso_tournament_attempts a
    on a.id=c.attempt_id;
  return result;
end;
$$;

-- Never update financial status here. Confirmation is independently verified.
create function pilotoki_payment_private.finish_sandbox_helloasso_refund_review(
  target_refund uuid,target_claim uuid
) returns boolean language plpgsql security invoker set search_path=''
as $$
begin
  update pilotoki_payment_private.helloasso_tournament_refunds r
    set reconciliation_claim=null,reconciliation_until=null,
        reconciliation_next_at=clock_timestamp()+interval '5 minutes'
  from pilotoki_payment_private.helloasso_tournament_attempts a
  where r.id=target_refund and r.attempt_id=a.id and a.environment='sandbox'
    and r.reconciliation_claim=target_claim
    and r.reconciliation_until>clock_timestamp();
  return found;
end;
$$;
revoke all on function pilotoki_payment_private.claim_sandbox_helloasso_refund_reviews(integer) from public,anon,authenticated,service_role;
revoke all on function pilotoki_payment_private.finish_sandbox_helloasso_refund_review(uuid,uuid) from public,anon,authenticated,service_role;
