-- Experimental schema only; no production migration or live checkout.
create table pilotoki_payment_private.helloasso_tournament_attempts (
  id uuid primary key default gen_random_uuid(),
  club_id uuid not null references public.clubs(id) on delete restrict,
  tournament_id uuid not null references public.tournaments(id) on delete restrict,
  team_id uuid not null references public.tournament_teams(id) on delete restrict,
  environment text not null check (environment in ('sandbox','production')),
  organization_slug text not null check (organization_slug ~ '^[A-Za-z0-9][A-Za-z0-9_-]*$'),
  credential_ref uuid not null references pilotoki_payment_private.helloasso_connections(credential_ref) on delete restrict,
  amount_cents integer not null check (amount_cents>0),
  currency text not null default 'eur' check (currency='eur'),
  checkout_intent_id bigint check (checkout_intent_id>0),
  order_id bigint check (order_id>0),
  status text not null default 'creating'
    check (status in ('creating','open','processing','paid','expired','failed','refunded','uncertain')),
  created_at timestamptz not null default now(),
  paid_at timestamptz,
  unique (environment,checkout_intent_id),
  unique (environment,order_id),
  check (status not in ('open','processing','paid','refunded') or checkout_intent_id is not null),
  check (status not in ('paid','refunded') or (order_id is not null and paid_at is not null))
);
create unique index helloasso_tournament_one_active_attempt
  on pilotoki_payment_private.helloasso_tournament_attempts(team_id,environment)
  where status in ('creating','open','processing','paid','uncertain','refunded');

-- Historical attempts retain the original beneficiary and amount even after
-- disconnection. Provider identifiers, once known, must never be replaced.
create function pilotoki_payment_private.check_helloasso_tournament_attempt()
returns trigger language plpgsql security invoker set search_path = ''
as $$
begin
  if tg_op='UPDATE' then
    if row(new.id,new.club_id,new.tournament_id,new.team_id,new.environment,
      new.organization_slug,new.credential_ref,new.amount_cents,new.currency,new.created_at)
      is distinct from row(old.id,old.club_id,old.tournament_id,old.team_id,old.environment,
      old.organization_slug,old.credential_ref,old.amount_cents,old.currency,old.created_at)
      or (old.checkout_intent_id is not null and new.checkout_intent_id is distinct from old.checkout_intent_id)
      or (old.order_id is not null and new.order_id is distinct from old.order_id)
      or (old.paid_at is not null and new.paid_at is distinct from old.paid_at)
    then raise exception 'Immutable HelloAsso payment identity' using errcode='23514'; end if;
    return new;
  end if;
  if new.status<>'creating' or new.checkout_intent_id is not null
    or new.order_id is not null or new.paid_at is not null
  then raise exception 'Invalid initial payment state' using errcode='23514'; end if;
  if not exists (
    select 1 from public.tournament_teams t
    join public.tournaments r on r.id=t.tournament_id
    join pilotoki_payment_private.helloasso_connections h on h.club_id=r.club_id
    where t.id=new.team_id and r.id=new.tournament_id and r.club_id=new.club_id
      and h.environment=new.environment and h.organization_slug=new.organization_slug
      and h.credential_ref=new.credential_ref and h.disconnected_at is null
      and h.verified_at is not null and h.charges_enabled and h.cash_in_compliance='eligible'
  ) then raise exception 'HelloAsso payment scope mismatch' using errcode='23514'; end if;
  return new;
end;
$$;
create trigger helloasso_tournament_attempt_scope
before insert or update on pilotoki_payment_private.helloasso_tournament_attempts
for each row execute function pilotoki_payment_private.check_helloasso_tournament_attempt();

alter table pilotoki_payment_private.helloasso_tournament_attempts enable row level security;
revoke all on pilotoki_payment_private.helloasso_tournament_attempts from public,anon,authenticated;
grant select,insert,update on pilotoki_payment_private.helloasso_tournament_attempts to service_role;
revoke all on function pilotoki_payment_private.check_helloasso_tournament_attempt() from public,anon,authenticated;
grant execute on function pilotoki_payment_private.check_helloasso_tournament_attempt() to service_role;

-- Before any activation, preparation must lock the team and coordinate with
-- existing Stripe/manual payment writers. This table alone cannot prevent
-- cross-provider double payment. No provider request is made here.
