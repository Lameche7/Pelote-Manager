-- Verify the initial deny-by-default role boundaries.
do $$
declare
  role_name text;
  relation_row record;
  function_row record;
begin
  foreach role_name in array array['pilotoki_ha_sandbox_user','pilotoki_ha_sandbox_webhook','pilotoki_ha_sandbox_maintenance'] loop
    if not exists(
      select 1 from pg_roles where rolname=role_name
        and not rolcanlogin and not rolinherit and not rolsuper
        and not rolcreatedb and not rolcreaterole and not rolreplication and not rolbypassrls
    ) then raise exception 'Unsafe technical role: %',role_name; end if;
    if not has_schema_privilege(role_name,'pilotoki_payment_private','USAGE')
      or has_schema_privilege(role_name,'pilotoki_payment_private','CREATE')
    then raise exception 'Unexpected schema privileges: %',role_name; end if;
    if exists(select 1 from pg_auth_members m join pg_roles r on r.oid=m.member where r.rolname=role_name)
    then raise exception 'Unexpected role membership: %',role_name; end if;
    for relation_row in
      select c.oid from pg_class c join pg_namespace n on n.oid=c.relnamespace
        where n.nspname='pilotoki_payment_private' and c.relkind in ('r','p','v','m','f')
    loop
      if has_table_privilege(role_name,relation_row.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
      then raise exception 'Unexpected direct table privilege: %',role_name; end if;
    end loop;
    for function_row in
      select p.oid from pg_proc p join pg_namespace n on n.oid=p.pronamespace
        where n.nspname='pilotoki_payment_private'
    loop
      if has_function_privilege(role_name,function_row.oid,'EXECUTE')
      then raise exception 'Unexpected function privilege: %, %',role_name,function_row.oid::regprocedure; end if;
    end loop;
  end loop;
end;
$$;
