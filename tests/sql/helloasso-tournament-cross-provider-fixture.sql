-- Synthetic manual receipts only; Stripe uses its existing draft schema.
create table public.tournament_manual_receipts (
  id uuid primary key default gen_random_uuid(),
  club_id uuid not null references public.clubs(id),
  tournament_id uuid not null references public.tournaments(id),
  team_id uuid not null references public.tournament_teams(id),
  amount_cents integer not null check (amount_cents>0)
);
alter table public.tournament_manual_receipts enable row level security;
revoke all on public.tournament_manual_receipts from public,anon,authenticated;
grant select,insert on public.tournament_manual_receipts to service_role;
