-- Experimental atomic full refund confirmation; trusted synthetic evidence only.
alter table pilotoki_payment_private.helloasso_tournament_refunds
  add column provider_refund_id bigint check (provider_refund_id between 1 and 2147483647),
  add column confirmed_at timestamptz,
  add constraint helloasso_refund_confirmation_pair check (
    (status='succeeded' and provider_refund_id is not null and confirmed_at is not null)
    or (status<>'succeeded' and provider_refund_id is null and confirmed_at is null)
  );

create function pilotoki_payment_private.record_helloasso_verified_refund(
  target_refund uuid, target_submission uuid, target_club uuid,
  target_environment text, target_organization text, target_payment bigint,
  target_provider_refund bigint, target_amount integer, observed_at timestamptz
) returns boolean language plpgsql security invoker set search_path=''
as $$
declare
  a pilotoki_payment_private.helloasso_tournament_attempts%rowtype;
  r pilotoki_payment_private.helloasso_tournament_refunds%rowtype;
begin
  if target_provider_refund is null or target_provider_refund not between 1 and 2147483647
    or observed_at is null or observed_at>clock_timestamp()
    or observed_at<clock_timestamp()-interval '1 minute'
  then return false; end if;
  perform 1 from public.tournament_teams t
    join pilotoki_payment_private.helloasso_tournament_attempts p on p.team_id=t.id
    join pilotoki_payment_private.helloasso_tournament_refunds f on f.attempt_id=p.id
    where f.id=target_refund and p.club_id=target_club
      and p.environment=target_environment for update of t;
  if not found then return false; end if;
  select p.* into a from pilotoki_payment_private.helloasso_tournament_attempts p
    join pilotoki_payment_private.helloasso_tournament_refunds f on f.attempt_id=p.id
    where f.id=target_refund and p.club_id=target_club
      and p.environment=target_environment and p.organization_slug=target_organization
      and p.payment_id=target_payment and p.amount_cents=target_amount for update of p;
  if not found then return false; end if;
  select * into r from pilotoki_payment_private.helloasso_tournament_refunds
    where id=target_refund and submission_id=target_submission
      and attempt_id=a.id and amount_cents=target_amount for update;
  if not found or r.submission_started_at is null or observed_at<r.submission_started_at
  then return false; end if;
  if r.status='succeeded' then
    return coalesce(a.status='refunded' and r.provider_refund_id=target_provider_refund,false);
  end if;
  if a.status<>'paid' or r.status not in ('submitting','pending','uncertain')
  then return false; end if;
  -- Preserve the accepted registration. The original amount is retained for audit,
  -- but a refunded attempt no longer contributes to the paid registration total.
  update pilotoki_payment_private.helloasso_tournament_refunds
    set status='succeeded',provider_refund_id=target_provider_refund,confirmed_at=observed_at
    where id=r.id;
  update pilotoki_payment_private.helloasso_tournament_attempts
    set status='refunded' where id=a.id;
  return true;
end;
$$;
revoke all on function pilotoki_payment_private.record_helloasso_verified_refund(uuid,uuid,uuid,text,text,bigint,bigint,integer,timestamptz)
  from public,anon,authenticated,service_role;
-- Owner-only until actual provider evidence and privilege boundaries are validated.
-- Never invoke from a browser, a webhook payload, or a successful POST alone.
