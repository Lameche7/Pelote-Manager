-- Preparatory SQL only. Never apply to production before partner validation.
-- Credentials are NOT stored here: an opaque reference points to a future
-- server-only encrypted secret store. No access or refresh token columns.
create schema if not exists pilotoki_payment_private;
revoke all on schema pilotoki_payment_private from public, anon, authenticated;
grant usage on schema pilotoki_payment_private to service_role;

create table pilotoki_payment_private.helloasso_connections (
  club_id uuid not null references public.clubs(id) on delete restrict,
  environment text not null check (environment in ('sandbox', 'production')),
  organization_slug text not null check (length(btrim(organization_slug)) > 0),
  credential_ref uuid not null unique,
  verified_at timestamptz,
  charges_enabled boolean not null default false,
  refunds_enabled boolean not null default false,
  disconnected_at timestamptz,
  created_at timestamptz not null default now(),
  primary key (club_id, environment),
  unique (environment, organization_slug),
  check (not charges_enabled or (verified_at is not null and disconnected_at is null)),
  check (not refunds_enabled or (verified_at is not null and disconnected_at is null))
);

create table pilotoki_payment_private.activity_preferences (
  club_id uuid not null references public.clubs(id) on delete restrict,
  environment text not null check (environment in ('sandbox', 'production')),
  activity text not null check (activity in ('tournament', 'licence', 'reservation')),
  provider text not null check (provider in ('stripe', 'helloasso')),
  updated_at timestamptz not null default now(),
  primary key (club_id, environment, activity)
);

alter table pilotoki_payment_private.helloasso_connections enable row level security;
alter table pilotoki_payment_private.activity_preferences enable row level security;
revoke all on all tables in schema pilotoki_payment_private from public, anon, authenticated;
grant select, insert, update on pilotoki_payment_private.helloasso_connections to service_role;
grant select, insert, update on pilotoki_payment_private.activity_preferences to service_role;

-- An absent preference means no new routing is enabled; never interpret it
-- as permission to use global legacy credentials or a different club.
-- A preference is not a verified connection. The future checkout must
-- resolve both under a server-side lock before creating a payment.
-- No seed, public RPC, live checkout changes or production migration.
