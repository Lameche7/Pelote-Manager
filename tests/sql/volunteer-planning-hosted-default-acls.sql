-- CI only: reproduce public-schema default grants observed in production.
-- Never change the hosted project's defaults. Test that the module revokes them.
alter default privileges for role postgres in schema public
  grant execute on functions to anon,authenticated,service_role;
alter default privileges for role postgres in schema public
  grant all on tables to anon,authenticated,service_role;
