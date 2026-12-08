-- Experimental read-only recovery, never a production migration.
-- Actor identity and environment originate from trusted server context.
create function pilotoki_payment_private.load_helloasso_recovery_attempt(
  target_actor uuid, target_team uuid, target_environment text
) returns jsonb language sql security invoker set search_path = ''
as $$
  select jsonb_build_object(
    'attempt_id',a.id,'team_id',a.team_id,'club_id',a.club_id,
    'credential_ref',a.credential_ref,'organization_slug',a.organization_slug,
    'environment',a.environment,'checkout_intent_id',a.checkout_intent_id,
    'status',a.status,'created_at',a.created_at
  )
  from pilotoki_payment_private.helloasso_tournament_attempts a
  join public.tournament_teams t on t.id=a.team_id and t.tournament_id=a.tournament_id
  join public.tournaments r on r.id=a.tournament_id and r.club_id=a.club_id
  where t.id=target_team and t.submitted_by=target_actor
    and a.environment=target_environment
    and a.status in ('creating','open','processing','paid','uncertain','refunded')
$$;

-- Inspection must remain possible after registration closes or payment
-- preferences change. It must still use the original beneficiary's credential.
-- A revoked connection requires manual reconciliation, not another charge.
create function pilotoki_payment_private.load_helloasso_inspection_credential(
  target_attempt uuid, target_club uuid, target_environment text,
  target_organization text, target_credential uuid, target_intent bigint
) returns jsonb language sql security invoker set search_path = ''
as $$
  select jsonb_build_object(
    'key_version',c.key_version,'nonce',c.nonce,'ciphertext',c.ciphertext
  )
  from pilotoki_payment_private.helloasso_tournament_attempts a
  join pilotoki_payment_private.helloasso_connections h
    on h.credential_ref=a.credential_ref and h.club_id=a.club_id
    and h.environment=a.environment and h.organization_slug=a.organization_slug
  join pilotoki_payment_private.helloasso_credentials c
    on c.credential_ref=h.credential_ref
  where a.id=target_attempt and a.club_id=target_club
    and a.environment=target_environment and a.organization_slug=target_organization
    and a.credential_ref=target_credential and a.checkout_intent_id=target_intent
    and a.status in ('open','processing','uncertain')
    and h.disconnected_at is null and h.verified_at is not null
    and not c.reconnect_required and c.refresh_claim is null
    and c.access_expires_at>clock_timestamp()+interval '1 minute'
    and c.refresh_expires_at>clock_timestamp()
$$;

revoke all on function pilotoki_payment_private.load_helloasso_recovery_attempt(uuid,uuid,text) from public,anon,authenticated;
grant execute on function pilotoki_payment_private.load_helloasso_recovery_attempt(uuid,uuid,text) to service_role;
revoke all on function pilotoki_payment_private.load_helloasso_inspection_credential(uuid,uuid,text,text,uuid,bigint) from public,anon,authenticated;
grant execute on function pilotoki_payment_private.load_helloasso_inspection_credential(uuid,uuid,text,text,uuid,bigint) to service_role;
