-- Synthetic checkout dependencies for the disposable HelloAsso database.
alter table public.tournaments add column registration_open boolean not null default true;
create function public.tournament_registration_is_open(target_id uuid)
returns boolean language sql stable security invoker set search_path = ''
as $$ select registration_open from public.tournaments where id=target_id $$;
create table public.tournament_payment_refunds (
  id uuid primary key default gen_random_uuid(),
  club_id uuid not null references public.clubs(id),
  tournament_id uuid not null references public.tournaments(id),
  team_id uuid not null references public.tournament_teams(id),
  status text not null
);
grant select,insert on public.tournament_payment_refunds to service_role;
