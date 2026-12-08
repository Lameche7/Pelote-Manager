-- Experimental payment confirmation, owner-only pending provider validation.
alter table pilotoki_payment_private.helloasso_tournament_attempts
  add column payment_id bigint check (payment_id>0),
  add constraint helloasso_unique_payment unique(environment,payment_id),
  add constraint helloasso_paid_payment_identity
    check (status not in ('paid','refunded') or payment_id is not null);

create function pilotoki_payment_private.guard_helloasso_payment_identity()
returns trigger language plpgsql security invoker set search_path = ''
as $$
begin
  if old.payment_id is not null and new.payment_id is distinct from old.payment_id
  then raise exception 'Immutable HelloAsso transaction identity' using errcode='23514'; end if;
  return new;
end;
$$;
create trigger guard_helloasso_payment_identity
before update on pilotoki_payment_private.helloasso_tournament_attempts
for each row execute function pilotoki_payment_private.guard_helloasso_payment_identity();

-- Accept only fresh, independently verified provider evidence, scoped to a
-- currently leased queue generation. No browser/webhook calls this function.
create function pilotoki_payment_private.record_helloasso_verified_payment(
  target_attempt uuid, target_team uuid, target_club uuid,
  target_environment text, target_organization text, target_intent bigint,
  target_order bigint, target_payment bigint, target_amount integer,
  target_generation bigint, target_claim uuid
) returns boolean language plpgsql security invoker set search_path = ''
as $$
declare
  a pilotoki_payment_private.helloasso_tournament_attempts%rowtype;
begin
  if target_order is null or target_order not between 1 and 2147483647
    or target_payment is null or target_payment not between 1 and 2147483647
    or target_amount is null or target_amount<=0
  then return false; end if;
  -- Serialize against checkout, abandonment and competing payment writers.
  perform 1 from public.tournament_teams t
    join public.tournaments r on r.id=t.tournament_id
    where t.id=target_team and r.club_id=target_club for update of t;
  if not found then return false; end if;
  select * into a from pilotoki_payment_private.helloasso_tournament_attempts p
    where p.id=target_attempt and p.team_id=target_team and p.club_id=target_club
      and p.environment=target_environment and p.organization_slug=target_organization
      and p.checkout_intent_id=target_intent and p.amount_cents=target_amount
    for update;
  if not found then return false; end if;
  perform 1 from pilotoki_payment_private.helloasso_tournament_verification_queue q
    where q.attempt_id=target_attempt and q.claim_id=target_claim
      and q.claimed_generation=target_generation and q.generation=target_generation
      and q.claim_until>clock_timestamp() for update;
  if not found then return false; end if;
  if a.status='paid' then
    return coalesce(a.order_id=target_order and a.payment_id=target_payment,false);
  end if;
  if a.status not in ('open','processing','uncertain')
    or a.paid_at is not null
    or (a.order_id is not null and a.order_id<>target_order)
    or (a.payment_id is not null and a.payment_id<>target_payment)
  then return false; end if;
  -- A late payment on an expired attempt requires separate reconciliation.
  -- Never override another active payment or silently reactivate the attempt.
  if exists(select 1 from public.tournament_stripe_payment_attempts s
    where s.team_id=target_team and s.livemode=(target_environment='production')
      and s.status in ('creating','open','processing','paid','disputed','refunded'))
  then return false; end if;
  update pilotoki_payment_private.helloasso_tournament_attempts
    set status='paid',order_id=target_order,payment_id=target_payment,
        paid_at=clock_timestamp()
    where id=target_attempt;
  return true;
exception when unique_violation then return false;
end;
$$;
revoke all on function pilotoki_payment_private.guard_helloasso_payment_identity() from public,anon,authenticated;
revoke all on function pilotoki_payment_private.record_helloasso_verified_payment(uuid,uuid,uuid,text,text,bigint,bigint,bigint,integer,bigint,uuid) from public,anon,authenticated,service_role;
-- Do not grant execution before financial provider contract and transition
-- tests are validated. Registration acceptance is deliberately separate.
