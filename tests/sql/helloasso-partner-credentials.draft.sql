-- Experimental PostgreSQL schema. Not a production migration.
create table pilotoki_payment_private.helloasso_credentials (
  credential_ref uuid primary key references
    pilotoki_payment_private.helloasso_connections(credential_ref) on delete restrict,
  key_version text not null check (length(btrim(key_version)) between 1 and 100),
  nonce text not null check (nonce ~ '^[A-Za-z0-9+/]{16}$'),
  ciphertext text not null check (length(ciphertext) between 24 and 22000),
  access_expires_at timestamptz not null,
  refresh_expires_at timestamptz not null,
  revision bigint not null default 1 check (revision > 0),
  refresh_claim uuid,
  refresh_started_at timestamptz,
  reconnect_required boolean not null default false,
  updated_at timestamptz not null default now(),
  check (refresh_expires_at >= access_expires_at),
  check ((refresh_claim is null) = (refresh_started_at is null))
);
alter table pilotoki_payment_private.helloasso_credentials enable row level security;
revoke all on pilotoki_payment_private.helloasso_credentials from public, anon, authenticated;
grant select, insert, update on pilotoki_payment_private.helloasso_credentials to service_role;

-- A refresh claim does not expire into automatic reuse. If a worker crashes
-- after a provider-side token rotation, the old token may no longer be valid.
-- An ambiguous result must be reconciled or require a new authorization.
create function pilotoki_payment_private.claim_helloasso_refresh(
  target_ref uuid, expected_revision bigint, claim_id uuid
) returns boolean language plpgsql security invoker set search_path = ''
as $$
begin
  if claim_id is null then return false; end if;
  update pilotoki_payment_private.helloasso_credentials c
  set refresh_claim = claim_id, refresh_started_at = clock_timestamp()
  where c.credential_ref = target_ref and c.revision = expected_revision
    and c.refresh_claim is null and not c.reconnect_required
    and c.refresh_expires_at > clock_timestamp()
    and exists (
      select 1 from pilotoki_payment_private.helloasso_connections h
      where h.credential_ref = c.credential_ref and h.disconnected_at is null
    );
  return found;
end;
$$;

create function pilotoki_payment_private.complete_helloasso_refresh(
  target_ref uuid, expected_revision bigint, claim_id uuid,
  new_key_version text, new_nonce text, new_ciphertext text,
  new_access_expiry timestamptz, new_refresh_expiry timestamptz
) returns boolean language plpgsql security invoker set search_path = ''
as $$
begin
  if new_access_expiry is null or new_access_expiry <= clock_timestamp()
    or new_refresh_expiry is null or new_refresh_expiry < new_access_expiry
    or claim_id is null then return false; end if;
  update pilotoki_payment_private.helloasso_credentials c
  set key_version = new_key_version, nonce = new_nonce,
      ciphertext = new_ciphertext, access_expires_at = new_access_expiry,
      refresh_expires_at = new_refresh_expiry, revision = c.revision + 1,
      refresh_claim = null, refresh_started_at = null, updated_at = clock_timestamp()
  where c.credential_ref = target_ref and c.revision = expected_revision
    and c.refresh_claim = claim_id and not c.reconnect_required
    and exists (
      select 1 from pilotoki_payment_private.helloasso_connections h
      where h.credential_ref = c.credential_ref and h.disconnected_at is null
    );
  return found;
end;
$$;

create function pilotoki_payment_private.fail_helloasso_refresh(
  target_ref uuid, expected_revision bigint, claim_id uuid
) returns boolean language plpgsql security invoker set search_path = ''
as $$
begin
  update pilotoki_payment_private.helloasso_credentials c
  set reconnect_required = true, refresh_claim = null, refresh_started_at = null,
      revision = c.revision + 1, updated_at = clock_timestamp()
  where c.credential_ref = target_ref and c.revision = expected_revision
    and c.refresh_claim = claim_id;
  return found;
end;
$$;

revoke all on function pilotoki_payment_private.claim_helloasso_refresh(uuid,bigint,uuid) from public, anon, authenticated;
revoke all on function pilotoki_payment_private.complete_helloasso_refresh(uuid,bigint,uuid,text,text,text,timestamptz,timestamptz) from public, anon, authenticated;
revoke all on function pilotoki_payment_private.fail_helloasso_refresh(uuid,bigint,uuid) from public, anon, authenticated;
grant execute on function pilotoki_payment_private.claim_helloasso_refresh(uuid,bigint,uuid) to service_role;
grant execute on function pilotoki_payment_private.complete_helloasso_refresh(uuid,bigint,uuid,text,text,text,timestamptz,timestamptz) to service_role;
grant execute on function pilotoki_payment_private.fail_helloasso_refresh(uuid,bigint,uuid) to service_role;

-- Select only eligible encrypted credentials for a bounded server-side batch.
-- The atomic claim remains mandatory before contacting the provider.
create function pilotoki_payment_private.list_due_helloasso_refresh(
  target_environment text, due_before timestamptz, batch_limit integer
) returns table (
  credential_ref uuid, club_id uuid, environment text, organization_slug text,
  revision bigint, access_expires_at timestamptz, refresh_expires_at timestamptz,
  key_version text, nonce text, ciphertext text
) language plpgsql security invoker set search_path = ''
as $$
begin
  if target_environment is null or target_environment not in ('sandbox','production')
    or due_before is null or batch_limit is null or batch_limit not between 1 and 10
  then raise exception 'Invalid refresh selection parameters'; end if;
  return query
    select c.credential_ref,h.club_id,h.environment,h.organization_slug,
      c.revision,c.access_expires_at,c.refresh_expires_at,c.key_version,c.nonce,c.ciphertext
    from pilotoki_payment_private.helloasso_credentials c
    join pilotoki_payment_private.helloasso_connections h using (credential_ref)
    where h.environment=target_environment and h.disconnected_at is null
      and c.refresh_claim is null and not c.reconnect_required
      and c.refresh_expires_at>clock_timestamp()
      and c.access_expires_at<=least(due_before,clock_timestamp()+interval '5 minutes')
    order by c.access_expires_at,c.credential_ref
    limit batch_limit;
end;
$$;
revoke all on function pilotoki_payment_private.list_due_helloasso_refresh(text,timestamptz,integer) from public,anon,authenticated;
grant execute on function pilotoki_payment_private.list_due_helloasso_refresh(text,timestamptz,integer) to service_role;
