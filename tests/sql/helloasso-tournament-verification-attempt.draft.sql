-- Sandbox only: a leased worker may load the original scoped attempt.
-- No application role grant. No secrets in the attempt snapshot.
create function pilotoki_payment_private.load_sandbox_helloasso_verification_attempt(
  target_attempt uuid,target_generation bigint,target_claim uuid
) returns jsonb language sql security invoker set search_path=''
as $$
  select jsonb_build_object(
    'attempt_id',a.id,'team_id',a.team_id,'club_id',a.club_id,
    'environment',a.environment,'organization_slug',a.organization_slug,
    'checkout_intent_id',a.checkout_intent_id,'amount_cents',a.amount_cents,
    'credential_ref',a.credential_ref
  )
  from pilotoki_payment_private.helloasso_tournament_attempts a
  join pilotoki_payment_private.helloasso_tournament_verification_queue q on q.attempt_id=a.id
  join public.tournament_teams t on t.id=a.team_id and t.tournament_id=a.tournament_id
  join public.tournaments tour on tour.id=t.tournament_id and tour.club_id=a.club_id
  where a.id=target_attempt and a.environment='sandbox'
    and a.status in ('open','processing','uncertain','paid')
    and a.checkout_intent_id is not null
    and q.claim_id=target_claim and q.claimed_generation=target_generation
    and q.generation=target_generation and q.claim_until>clock_timestamp()
$$;
revoke all on function pilotoki_payment_private.load_sandbox_helloasso_verification_attempt(uuid,bigint,uuid) from public,anon,authenticated,service_role;
