begin;
do $$
declare
  fn record;
  role_name text;
begin
  if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='pilotoki_payment_private'
      and has_function_privilege('pilotoki_ha_sandbox_user',p.oid,'EXECUTE'))<>18
  then raise exception 'Unexpected user grant count'; end if;
  for fn in select p.oid,p.prosecdef,p.proconfig from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='pilotoki_payment_private'
      and has_function_privilege('pilotoki_ha_sandbox_user',p.oid,'EXECUTE')
  loop
    if not fn.prosecdef or not ('search_path=""'=any(fn.proconfig))
    then raise exception 'Unsafe entry configuration: %',fn.oid::regprocedure; end if;
    foreach role_name in array array['anon','authenticated','service_role','pilotoki_ha_sandbox_webhook','pilotoki_ha_sandbox_maintenance'] loop
      if has_function_privilege(role_name,fn.oid,'EXECUTE')
      then raise exception 'User service privilege leaked: %',role_name; end if;
    end loop;
  end loop;
end;
$$;
set local role pilotoki_ha_sandbox_user;
do $$
declare
  missing uuid := gen_random_uuid();
begin
  if pilotoki_payment_private.user_sandbox_ha_route(missing,missing) is not null
    or pilotoki_payment_private.user_sandbox_ha_dispatch(missing,missing) is not null
    or pilotoki_payment_private.user_sandbox_ha_return(missing,missing) is not null
    or pilotoki_payment_private.user_sandbox_ha_preferences(missing,missing) is not null
    or pilotoki_payment_private.user_sandbox_ha_recovery(missing,missing) is not null
    or pilotoki_payment_private.user_sandbox_ha_refund_sources(missing,missing,missing,missing) is not null
    or pilotoki_payment_private.user_sandbox_ha_refund_history(missing,missing,missing,missing) is not null
  then raise exception 'Unknown actor or transaction exposed'; end if;
  if pilotoki_payment_private.user_sandbox_ha_select(missing,missing)
    or pilotoki_payment_private.user_sandbox_ha_clear(missing,missing)
    or pilotoki_payment_private.user_sandbox_ha_save(missing,'fixture',1,'https://www.helloasso-sandbox.com/checkout/1')
    or pilotoki_payment_private.user_sandbox_ha_uncertain(missing,'fixture')
    or pilotoki_payment_private.user_sandbox_ha_refund_outcome(missing,missing,missing,'pending')
  then raise exception 'Unknown transaction accepted'; end if;
  -- A technical user must not be able to assume either background role.
  if pg_has_role(current_user,'pilotoki_ha_sandbox_webhook','MEMBER')
    or pg_has_role(current_user,'pilotoki_ha_sandbox_maintenance','MEMBER')
  then raise exception 'Background role membership exposed'; end if;
  -- No direct write or read of the payment ledger, even in sandbox.
  if has_table_privilege(current_user,'pilotoki_payment_private.helloasso_tournament_attempts','SELECT,INSERT,UPDATE,DELETE')
    or has_table_privilege(current_user,'pilotoki_payment_private.helloasso_tournament_refunds','SELECT,INSERT,UPDATE,DELETE')
    or has_table_privilege(current_user,'pilotoki_payment_private.helloasso_tournament_verification_queue','SELECT,INSERT,UPDATE,DELETE')
  then raise exception 'Direct payment ledger privilege exposed'; end if;
  if has_table_privilege(current_user,'pilotoki_payment_private.helloasso_credentials','SELECT')
    or has_function_privilege(current_user,'pilotoki_payment_private.prepare_helloasso_tournament_checkout(uuid,uuid,text)','EXECUTE')
    or has_function_privilege(current_user,'pilotoki_payment_private.confirm_sandbox_ha_payment(uuid,uuid,uuid,text,bigint,bigint,bigint,integer,bigint,uuid)','EXECUTE')
  then raise exception 'Underlying privilege exposed'; end if;
end;
$$;
rollback;
