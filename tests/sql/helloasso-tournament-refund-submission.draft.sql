-- Experimental one-shot submission claim. No network request or live grant.
-- A lost response must be reconciled, never resubmitted automatically.
alter table pilotoki_payment_private.helloasso_tournament_refunds
  add column submission_id uuid unique,
  add column submission_started_at timestamptz,
  add constraint helloasso_refund_submission_pair check (
    (submission_id is null and submission_started_at is null)
    or (submission_id is not null and submission_started_at is not null)
  );

create function pilotoki_payment_private.guard_helloasso_refund_submission()
returns trigger language plpgsql security invoker set search_path = ''
as $$
begin
  if old.submission_id is not null and
    row(new.submission_id,new.submission_started_at) is distinct from
    row(old.submission_id,old.submission_started_at)
  then raise exception 'Immutable refund submission identity' using errcode='23514'; end if;
  return new;
end;
$$;
create trigger guard_helloasso_refund_submission
before update on pilotoki_payment_private.helloasso_tournament_refunds
for each row execute function pilotoki_payment_private.guard_helloasso_refund_submission();

create function pilotoki_payment_private.claim_helloasso_refund_submission(
  target_refund uuid, target_actor uuid, target_club uuid, target_environment text
) returns jsonb language plpgsql security invoker set search_path = ''
as $$
declare
  a pilotoki_payment_private.helloasso_tournament_attempts%rowtype;
  r pilotoki_payment_private.helloasso_tournament_refunds%rowtype;
begin
  if target_refund is null or target_environment is null
    or target_environment not in ('production','sandbox')
    or not pilotoki_payment_private.lock_helloasso_payment_authorization(target_actor,target_club)
  then return null; end if;
  perform 1 from public.tournament_teams t
    join pilotoki_payment_private.helloasso_tournament_attempts p on p.team_id=t.id
    join pilotoki_payment_private.helloasso_tournament_refunds f on f.attempt_id=p.id
    where f.id=target_refund and p.club_id=target_club
      and p.environment=target_environment for update of t;
  if not found then return null; end if;
  select p.* into a from pilotoki_payment_private.helloasso_tournament_attempts p
    join pilotoki_payment_private.helloasso_tournament_refunds f on f.attempt_id=p.id
    where f.id=target_refund and p.club_id=target_club
      and p.environment=target_environment for update of p;
  if not found or a.status<>'paid' or a.payment_id is null then return null; end if;
  select * into r from pilotoki_payment_private.helloasso_tournament_refunds
    where id=target_refund and attempt_id=a.id for update;
  if not found or r.requested_by<>target_actor or r.status<>'requested'
    or r.submission_id is not null or r.amount_cents<>a.amount_cents
  then return null; end if;
  perform 1 from pilotoki_payment_private.helloasso_connections h
    join pilotoki_payment_private.helloasso_credentials c using(credential_ref)
    where h.club_id=a.club_id and h.environment=a.environment
      and h.organization_slug=a.organization_slug and h.credential_ref=a.credential_ref
      and h.refunds_enabled and h.verified_at is not null and h.disconnected_at is null
      and not c.reconnect_required and c.refresh_claim is null
      and c.access_expires_at>clock_timestamp()+interval '1 minute'
      and c.refresh_expires_at>clock_timestamp()
    for share of h,c;
  if not found then return null; end if;
  update pilotoki_payment_private.helloasso_tournament_refunds
    set status='submitting',submission_id=gen_random_uuid(),
      submission_started_at=clock_timestamp()
    where id=r.id returning * into r;
  return jsonb_build_object('refund_id',r.id,'submission_id',r.submission_id,
    'attempt_id',a.id,'club_id',a.club_id,'environment',a.environment,
    'organization_slug',a.organization_slug,'credential_ref',a.credential_ref,
    'payment_id',a.payment_id,'amount_cents',r.amount_cents);
end;
$$;
revoke all on function pilotoki_payment_private.guard_helloasso_refund_submission() from public,anon,authenticated,service_role;
revoke all on function pilotoki_payment_private.claim_helloasso_refund_submission(uuid,uuid,uuid,text) from public,anon,authenticated,service_role;
-- Owner-only until provider contract, credential loading, reconciliation,
-- accounting and concurrent tests pass. No automatic lease expiry/reclaim.
