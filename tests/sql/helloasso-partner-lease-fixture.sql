-- CI-only approximation of the existing private platform lease schema.
create schema pilotoki_private;
revoke all on schema pilotoki_private from public,anon,authenticated;
create table pilotoki_private.platform_admin_leases (
  business_user_id uuid primary key,
  club_id uuid not null references public.clubs(id) on delete cascade,
  expires_at timestamptz not null,
  created_at timestamptz not null default now(),
  revoked_at timestamptz,
  constraint platform_admin_lease_expiry check (expires_at <= created_at + interval '5 minutes')
);
alter table pilotoki_private.platform_admin_leases enable row level security;
revoke all on pilotoki_private.platform_admin_leases from public,anon,authenticated;
grant usage on schema pilotoki_private to service_role;
grant select,update on pilotoki_private.platform_admin_leases to service_role;
