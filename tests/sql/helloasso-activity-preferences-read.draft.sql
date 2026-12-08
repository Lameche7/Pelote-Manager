-- Experimental read-only preferences. No routing changes, no browser RPC.
-- The server supplies a verified actor and trusted environment.
create function pilotoki_payment_private.get_activity_payment_preferences(
  target_actor uuid, target_club uuid, target_environment text
) returns jsonb language plpgsql security invoker set search_path = ''
as $$
declare
  result jsonb;
begin
  if target_environment is null or target_environment not in ('production','sandbox')
  then return null; end if;
  if not pilotoki_payment_private.lock_helloasso_payment_authorization(target_actor,target_club)
  then return null; end if;
  select coalesce(jsonb_object_agg(p.activity,p.provider),'{}'::jsonb)
    into result
    from pilotoki_payment_private.activity_preferences p
    where p.club_id=target_club and p.environment=target_environment;
  return result;
end;
$$;
revoke all on function pilotoki_payment_private.get_activity_payment_preferences(uuid,uuid,text) from public,anon,authenticated;
grant execute on function pilotoki_payment_private.get_activity_payment_preferences(uuid,uuid,text) to service_role;
