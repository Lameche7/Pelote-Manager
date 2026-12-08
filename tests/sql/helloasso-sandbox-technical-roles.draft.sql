-- Experimental role boundaries for disposable CI only.
-- No LOGIN, passwords, memberships, table grants or bypass of RLS.
-- Execution grants intentionally deferred: current functions are invoker
-- functions, some accept a production environment, and require a reviewed
-- sandbox-only entry boundary before they can be callable by these roles.
create role pilotoki_ha_sandbox_user nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
create role pilotoki_ha_sandbox_webhook nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
create role pilotoki_ha_sandbox_maintenance nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;

grant usage on schema pilotoki_payment_private to
  pilotoki_ha_sandbox_user,pilotoki_ha_sandbox_webhook,pilotoki_ha_sandbox_maintenance;

revoke all on all tables in schema pilotoki_payment_private from
  pilotoki_ha_sandbox_user,pilotoki_ha_sandbox_webhook,pilotoki_ha_sandbox_maintenance;
revoke all on all functions in schema pilotoki_payment_private from
  pilotoki_ha_sandbox_user,pilotoki_ha_sandbox_webhook,pilotoki_ha_sandbox_maintenance;
