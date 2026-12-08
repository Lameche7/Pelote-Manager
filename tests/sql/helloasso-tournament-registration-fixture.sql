-- Synthetic dependencies for the existing registration guard.
alter table public.tournament_teams add column validated_at timestamptz,
  add column validated_by uuid;
alter table public.tournament_payment_refunds add column amount_cents integer not null default 0;
create table if not exists public.club_payment_policies (
  club_id uuid primary key references public.clubs(id),
  tournament_confirmation text not null
);
