-- Experimental only. Private functions for a trusted database adapter.
-- Actor ID must be derived from a verified business session by the server.
create function pilotoki_payment_private.begin_helloasso_state(
  target_actor uuid, target_club uuid, target_environment text,
  target_redirect text, target_hash text, target_envelope jsonb
) returns boolean language plpgsql security invoker set search_path = ''
as $$
begin
  if not pilotoki_payment_private.lock_helloasso_payment_authorization(target_actor,target_club)
  then return false; end if;
  insert into pilotoki_payment_private.helloasso_oauth_states
    (actor_id,club_id,environment,redirect_uri,state_hash,verifier_envelope)
  values (target_actor,target_club,target_environment,target_redirect,target_hash,target_envelope);
  return true;
exception when unique_violation or check_violation or not_null_violation or foreign_key_violation then
  return false;
end;
$$;

create function pilotoki_payment_private.get_helloasso_connection_status(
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
    'connected',h.disconnected_at is null and not c.reconnect_required,
    'compliance',h.cash_in_compliance,
    'chargesEnabled',h.charges_enabled and h.disconnected_at is null
      and not c.reconnect_required and h.cash_in_compliance='eligible'
      and c.refresh_expires_at>clock_timestamp(),
    'refundsEnabled',h.refunds_enabled and h.disconnected_at is null
      and not c.reconnect_required and c.refresh_expires_at>clock_timestamp()
  ) into result
  from pilotoki_payment_private.helloasso_connections h
  join pilotoki_payment_private.helloasso_credentials c using (credential_ref)
  where h.club_id=target_club and h.environment=target_environment;
  return coalesce(result,jsonb_build_object(
    'connected',false,'compliance','unknown','chargesEnabled',false,'refundsEnabled',false
  ));
end;
$$;

create function pilotoki_payment_private.consume_authorized_helloasso_state(
  target_actor uuid, target_club uuid, target_environment text,
  target_redirect text, target_hash text
) returns jsonb language plpgsql security invoker set search_path = ''
as $$
declare
  result jsonb;
begin
  if not pilotoki_payment_private.lock_helloasso_payment_authorization(target_actor,target_club)
  then return null; end if;
  select s.verifier_envelope into result
    from pilotoki_payment_private.consume_helloasso_oauth_state(
      target_hash,target_actor,target_club,target_environment,target_redirect
    ) s;
  return result;
end;
$$;

revoke all on function pilotoki_payment_private.begin_helloasso_state(uuid,uuid,text,text,text,jsonb) from public,anon,authenticated;
revoke all on function pilotoki_payment_private.get_helloasso_connection_status(uuid,uuid,text) from public,anon,authenticated;
revoke all on function pilotoki_payment_private.consume_authorized_helloasso_state(uuid,uuid,text,text,text) from public,anon,authenticated;
grant execute on function pilotoki_payment_private.begin_helloasso_state(uuid,uuid,text,text,text,jsonb) to service_role;
grant execute on function pilotoki_payment_private.get_helloasso_connection_status(uuid,uuid,text) to service_role;
grant execute on function pilotoki_payment_private.consume_authorized_helloasso_state(uuid,uuid,text,text,text) to service_role;
