-- Experimental only. Preserve the existing credential reference and beneficiary.
-- Refuse an in-flight refresh rather than overwriting uncertain rotated tokens.
create function pilotoki_payment_private.reconnect_helloasso_connection(
  target_state_hash text, target_actor_id uuid, target_club_id uuid,
  target_environment text, target_redirect_uri text,
  target_organization text, target_ref uuid, expected_revision bigint,
  target_compliance text, target_key_version text, target_nonce text,
  target_ciphertext text, target_access_expiry timestamptz,
  target_refresh_expiry timestamptz
) returns boolean language plpgsql security invoker set search_path = ''
as $$
begin
  if target_organization is null or target_organization !~ '^[A-Za-z0-9][A-Za-z0-9_-]*$'
    or target_compliance is null or target_compliance not in ('eligible','not_eligible','unknown')
    or target_access_expiry is null or target_access_expiry <= clock_timestamp()
    or target_refresh_expiry is null or target_refresh_expiry < target_access_expiry
  then return false; end if;

  perform 1 from public.club_memberships m
    join public.club_role_permissions p on p.role_id=m.role_id
    where m.club_id=target_club_id and m.profile_id=target_actor_id
      and p.permission_key='payments.manage'
    for share of m,p;
  if not found then return false; end if;

  perform 1 from pilotoki_payment_private.helloasso_oauth_states s
    where s.state_hash=target_state_hash and s.actor_id=target_actor_id
      and s.club_id=target_club_id and s.environment=target_environment
      and s.redirect_uri=target_redirect_uri and s.consumed_at is not null
      and s.completed_at is null and s.expires_at>clock_timestamp()
    for update;
  if not found then return false; end if;

  perform 1 from pilotoki_payment_private.helloasso_connections h
    where h.club_id=target_club_id and h.environment=target_environment
      and h.organization_slug=target_organization and h.credential_ref=target_ref
    for update;
  if not found then return false; end if;

  begin
    update pilotoki_payment_private.helloasso_credentials c
      set key_version=target_key_version, nonce=target_nonce,
        ciphertext=target_ciphertext, access_expires_at=target_access_expiry,
        refresh_expires_at=target_refresh_expiry, revision=c.revision+1,
        reconnect_required=false, updated_at=clock_timestamp()
      where c.credential_ref=target_ref and c.revision=expected_revision
        and c.refresh_claim is null;
    if not found then return false; end if;

    update pilotoki_payment_private.helloasso_connections
      set disconnected_at=null, charges_enabled=false, refunds_enabled=false,
        verified_at=case when target_compliance='eligible' then clock_timestamp() else null end,
        cash_in_compliance=target_compliance
      where credential_ref=target_ref;
    update pilotoki_payment_private.helloasso_oauth_states
      set completed_at=clock_timestamp() where state_hash=target_state_hash;
  exception when unique_violation or check_violation or not_null_violation or foreign_key_violation then
    return false;
  end;
  return true;
end;
$$;
revoke all on function pilotoki_payment_private.reconnect_helloasso_connection(text,uuid,uuid,text,text,text,uuid,bigint,text,text,text,text,timestamptz,timestamptz) from public,anon,authenticated;
grant execute on function pilotoki_payment_private.reconnect_helloasso_connection(text,uuid,uuid,text,text,text,uuid,bigint,text,text,text,text,timestamptz,timestamptz) to service_role;
