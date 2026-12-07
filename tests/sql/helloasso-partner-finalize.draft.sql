-- Experimental only. First connection only: reconnection requires a separate
-- reconciled transition preserving the original beneficiary and history.
alter table pilotoki_payment_private.helloasso_oauth_states
  add column completed_at timestamptz;
alter table pilotoki_payment_private.helloasso_connections
  add column cash_in_compliance text not null default 'unknown'
    check (cash_in_compliance in ('eligible','not_eligible','unknown'));

create function pilotoki_payment_private.finalize_helloasso_connection(
  target_state_hash text, target_actor_id uuid, target_club_id uuid,
  target_environment text, target_redirect_uri text,
  target_organization text, target_ref uuid, target_compliance text,
  target_key_version text, target_nonce text, target_ciphertext text,
  target_access_expiry timestamptz, target_refresh_expiry timestamptz
) returns boolean language plpgsql security invoker set search_path = ''
as $$
begin
  if target_organization is null or target_organization !~ '^[A-Za-z0-9][A-Za-z0-9_-]*$'
    or target_compliance is null or target_compliance not in ('eligible','not_eligible','unknown')
    or target_access_expiry is null or target_access_expiry <= clock_timestamp()
    or target_refresh_expiry is null or target_refresh_expiry < target_access_expiry
  then return false; end if;

  -- Direct local payment permission; platform leases are deliberately not
  -- supported by this first draft. Lock the authorization rows until commit.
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

  begin
    insert into pilotoki_payment_private.helloasso_connections
      (club_id,environment,organization_slug,credential_ref,verified_at,
       cash_in_compliance,charges_enabled,refunds_enabled)
    values (target_club_id,target_environment,target_organization,target_ref,
      case when target_compliance='eligible' then clock_timestamp() else null end,
      target_compliance,false,false);
    insert into pilotoki_payment_private.helloasso_credentials
      (credential_ref,key_version,nonce,ciphertext,access_expires_at,refresh_expires_at)
    values (target_ref,target_key_version,target_nonce,target_ciphertext,
      target_access_expiry,target_refresh_expiry);
    update pilotoki_payment_private.helloasso_oauth_states
      set completed_at=clock_timestamp() where state_hash=target_state_hash;
  exception when unique_violation or check_violation or not_null_violation or foreign_key_violation then
    -- The exception subtransaction rolls back both inserts and completion.
    return false;
  end;
  return true;
end;
$$;
revoke all on function pilotoki_payment_private.finalize_helloasso_connection(text,uuid,uuid,text,text,text,uuid,text,text,text,text,timestamptz,timestamptz) from public,anon,authenticated;
grant execute on function pilotoki_payment_private.finalize_helloasso_connection(text,uuid,uuid,text,text,text,uuid,text,text,text,text,timestamptz,timestamptz) to service_role;
