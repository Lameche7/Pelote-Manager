-- Experimental only. No credential material is returned.
create function pilotoki_payment_private.resolve_helloasso_connection_target(
  target_actor uuid, target_club uuid, target_environment text
) returns jsonb language plpgsql security invoker set search_path = ''
as $$
declare
  result jsonb;
begin
  if target_environment is null or target_environment not in ('sandbox','production')
  then return null; end if;
  if not pilotoki_payment_private.lock_helloasso_payment_authorization(target_actor,target_club)
  then return null; end if;

  select jsonb_build_object(
    'kind','existing','organizationSlug',h.organization_slug,
    'credentialRef',h.credential_ref,'revision',c.revision
  ) into result
  from pilotoki_payment_private.helloasso_connections h
  left join pilotoki_payment_private.helloasso_credentials c using (credential_ref)
  where h.club_id=target_club and h.environment=target_environment;

  -- Missing credentials for an existing connection must not be interpreted
  -- as a first connection. The adapter rejects a null revision.
  return coalesce(result,jsonb_build_object('kind','first'));
end;
$$;
revoke all on function pilotoki_payment_private.resolve_helloasso_connection_target(uuid,uuid,text) from public,anon,authenticated;
grant execute on function pilotoki_payment_private.resolve_helloasso_connection_target(uuid,uuid,text) to service_role;
