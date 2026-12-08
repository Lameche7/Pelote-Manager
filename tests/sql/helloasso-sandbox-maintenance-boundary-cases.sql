-- Verify exact maintenance grants and reject unknown or cross-environment work.
begin;
do $$
declare
  fn record;
  role_name text;
begin
  if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='pilotoki_payment_private'
      and has_function_privilege('pilotoki_ha_sandbox_maintenance',p.oid,'EXECUTE'))<>9
  then raise exception 'Unexpected maintenance grant count'; end if;
  for fn in select p.oid,p.prosecdef,p.proconfig from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='pilotoki_payment_private'
      and has_function_privilege('pilotoki_ha_sandbox_maintenance',p.oid,'EXECUTE')
  loop
    if not fn.prosecdef or not ('search_path=""'=any(fn.proconfig))
    then raise exception 'Unsafe entry configuration: %',fn.oid::regprocedure; end if;
    foreach role_name in array array['anon','authenticated','service_role','pilotoki_ha_sandbox_user','pilotoki_ha_sandbox_webhook'] loop
      if has_function_privilege(role_name,fn.oid,'EXECUTE')
      then raise exception 'Maintenance privilege leaked: %',role_name; end if;
    end loop;
  end loop;
end;
$$;
set local role pilotoki_ha_sandbox_maintenance;
do $$
declare
  missing uuid := gen_random_uuid();
begin
  if pilotoki_payment_private.finish_sandbox_ha_payment_check(missing,1,missing,true)
    or pilotoki_payment_private.confirm_sandbox_ha_payment(missing,missing,missing,'fixture',1,1,1,3000,1,missing)
    or pilotoki_payment_private.confirm_sandbox_ha_refund(missing,missing,missing,'fixture',1,1,3000,clock_timestamp())
  then raise exception 'Unknown transaction accepted'; end if;
  if pilotoki_payment_private.read_sandbox_ha_payment_check(missing,1,missing) is not null
    or pilotoki_payment_private.read_sandbox_ha_payment_key(missing,1,missing) is not null
    or pilotoki_payment_private.read_sandbox_ha_refund_check(missing,missing) is not null
    or pilotoki_payment_private.read_sandbox_ha_refund_key(missing,missing,missing,'fixture',missing,1,1,3000) is not null
  then raise exception 'Unknown transaction exposed'; end if;
  if has_table_privilege(current_user,'pilotoki_payment_private.helloasso_credentials','SELECT')
    or has_function_privilege(current_user,'pilotoki_payment_private.claim_helloasso_tournament_verification(text,integer)','EXECUTE')
    or has_function_privilege(current_user,'pilotoki_payment_private.enqueue_sandbox_helloasso_webhook(uuid,text)','EXECUTE')
  then raise exception 'Underlying privilege exposed'; end if;
  perform * from pilotoki_payment_private.claim_sandbox_ha_payment_checks(1);
  perform pilotoki_payment_private.claim_sandbox_ha_refund_checks(1);
end;
$$;
rollback;
