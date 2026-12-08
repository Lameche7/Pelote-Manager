-- Minimal finance schema for the isolated HelloAsso CI database only.
alter table public.tournaments add column registration_fee_cents integer default 3000;
create table public.tournament_series (
  id uuid primary key,
  tournament_id uuid not null references public.tournaments(id),
  name text not null,
  capacity integer not null,
  enabled boolean not null default true
);
alter table public.tournament_teams add column series_id uuid references public.tournament_series(id);
create or replace function public.can_administer_club(uuid,text)
returns boolean language sql stable set search_path='' as $$
  select public.has_club_permission($1,$2)
$$;
create or replace function pilotoki_private.has_active_platform_lease(uuid,uuid)
returns boolean language sql stable set search_path='' as $$
  select exists(select 1 from pilotoki_private.platform_admin_leases
    where business_user_id=$1 and club_id=$2 and revoked_at is null and expires_at>now())
$$;

-- Match manual-method policy columns consumed by the team overview.
alter table public.club_payment_policies
  add column if not exists cash_enabled boolean not null default false,
  add column if not exists cheque_enabled boolean not null default false,
  add column if not exists bank_transfer_enabled boolean not null default false;
