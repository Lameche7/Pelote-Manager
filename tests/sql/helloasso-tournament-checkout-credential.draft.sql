-- Experimental server-only lookup for a newly prepared checkout.
-- Recheck authorization and connection state immediately before token use.
-- Never expose plaintext credentials or a public RPC.
create function pilotoki_payment_private.load_helloasso_checkout_credential(
  target_attempt uuid, target_club uuid, target_environment text,
  target_organization text, target_credential uuid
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
  join pilotoki_payment_private.activity_preferences p
    on p.club_id=a.club_id and p.environment=a.environment
    and p.activity='tournament' and p.provider='helloasso'
  join public.tournament_teams t
    on t.id=a.team_id and t.tournament_id=a.tournament_id
  join public.tournaments r on r.id=a.tournament_id and r.club_id=a.club_id
  where a.id=target_attempt and a.club_id=target_club
    and a.environment=target_environment and a.organization_slug=target_organization
    and a.credential_ref=target_credential and a.status='creating'
    and a.checkout_intent_id is null
    and t.status in ('pending','accepted')
    and coalesce(public.tournament_registration_is_open(r.id),false)
    and h.disconnected_at is null and h.verified_at is not null
    and h.charges_enabled and h.cash_in_compliance='eligible'
    and not c.reconnect_required and c.refresh_claim is null
    and c.access_expires_at>clock_timestamp()+interval '1 minute'
    and c.refresh_expires_at>clock_timestamp()
$$;
revoke all on function pilotoki_payment_private.load_helloasso_checkout_credential(uuid,uuid,text,text,uuid) from public,anon,authenticated;
grant execute on function pilotoki_payment_private.load_helloasso_checkout_credential(uuid,uuid,text,text,uuid) to service_role;
