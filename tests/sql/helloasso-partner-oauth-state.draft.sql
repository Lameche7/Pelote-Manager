-- Experimental schema, not a production migration.
-- Only the trusted server may create or consume an authorization.
-- The PKCE verifier must be encrypted before insertion.
create table pilotoki_payment_private.helloasso_oauth_states (
  state_hash text primary key check (state_hash ~ '^[0-9a-f]{64}$'),
  club_id uuid not null references public.clubs(id) on delete restrict,
  actor_id uuid not null,
  environment text not null check (environment in ('sandbox','production')),
  redirect_uri text not null check (redirect_uri like 'https://%'),
  verifier_envelope jsonb not null check (
    jsonb_typeof(verifier_envelope) = 'object'
    and verifier_envelope ?& array['version','keyVersion','nonce','ciphertext']
  ),
  created_at timestamptz not null default clock_timestamp(),
  expires_at timestamptz not null default (clock_timestamp() + interval '10 minutes'),
  consumed_at timestamptz,
  check (expires_at > created_at and expires_at <= created_at + interval '11 minutes')
);
alter table pilotoki_payment_private.helloasso_oauth_states enable row level security;
revoke all on pilotoki_payment_private.helloasso_oauth_states from public, anon, authenticated;
grant select, insert, update, delete on pilotoki_payment_private.helloasso_oauth_states to service_role;

-- The caller must authenticate the actor and recheck payments.manage or an
-- explicitly authorized platform lease for the club before calling this.
-- No state, code or verifier is returned to the browser.
create function pilotoki_payment_private.consume_helloasso_oauth_state(
  target_state_hash text, target_actor_id uuid, target_club_id uuid,
  target_environment text, target_redirect_uri text
) returns table (verifier_envelope jsonb)
language sql security invoker set search_path = ''
as $$
  update pilotoki_payment_private.helloasso_oauth_states s
    set consumed_at = clock_timestamp()
    where s.state_hash = target_state_hash
      and s.actor_id = target_actor_id
      and s.club_id = target_club_id
      and s.environment = target_environment
      and s.redirect_uri = target_redirect_uri
      and s.consumed_at is null
      and s.expires_at > clock_timestamp()
    returning s.verifier_envelope;
$$;
revoke all on function pilotoki_payment_private.consume_helloasso_oauth_state(text,uuid,uuid,text,text)
  from public, anon, authenticated;
grant execute on function pilotoki_payment_private.consume_helloasso_oauth_state(text,uuid,uuid,text,text)
  to service_role;
