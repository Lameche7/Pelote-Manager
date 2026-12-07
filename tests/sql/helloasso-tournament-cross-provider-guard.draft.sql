-- Experimental cross-provider guard. Install only in isolated test databases.
-- All new payment writers serialize on the same team row before checking funds.
-- Existing checkout and receipt functions already acquire this lock.
create function pilotoki_payment_private.guard_tournament_payment_insert()
returns trigger language plpgsql security invoker set search_path = ''
as $$
declare
  target_live boolean;
  fee integer;
  received bigint;
  stripe_active boolean;
  helloasso_active boolean;
begin
  if tg_table_name='tournament_stripe_payment_attempts' then
    target_live:=new.livemode;
  elsif tg_table_name='helloasso_tournament_attempts' then
    target_live:=new.environment='production';
  elsif tg_table_name='tournament_manual_receipts' then
    target_live:=true;
  else
    raise exception 'Unsupported payment source';
  end if;
  select t.registration_price_cents into fee
    from public.tournament_teams t
    join public.tournaments r on r.id=t.tournament_id
    where t.id=new.team_id and r.id=new.tournament_id and r.club_id=new.club_id
      and t.status in ('pending','accepted')
    for update of t;
  if not found or fee is null or fee<=0 then
    raise exception 'Payment registration unavailable' using errcode='23514';
  end if;
  select exists(
    select 1 from public.tournament_stripe_payment_attempts p
    where p.team_id=new.team_id and p.livemode=target_live
      and p.status in ('creating','open','processing','paid','disputed','refunded')
  ) into stripe_active;
  select exists(
    select 1 from pilotoki_payment_private.helloasso_tournament_attempts p
    where p.team_id=new.team_id
      and p.environment=case when target_live then 'production' else 'sandbox' end
      and p.status in ('creating','open','processing','paid','uncertain','refunded')
  ) into helloasso_active;
  if (tg_table_name='helloasso_tournament_attempts' and stripe_active)
    or (tg_table_name='tournament_stripe_payment_attempts' and helloasso_active)
    or (tg_table_name='tournament_manual_receipts' and (stripe_active or helloasso_active))
  then raise exception 'Existing payment requires reconciliation' using errcode='23514'; end if;
  received:=0;
  if target_live then
    select coalesce(sum(r.amount_cents),0) into received
      from public.tournament_manual_receipts r where r.team_id=new.team_id;
  end if;
  if new.amount_cents is null or new.amount_cents<=0 or received+new.amount_cents>fee
    or (tg_table_name<>'tournament_manual_receipts' and received+new.amount_cents<>fee)
  then raise exception 'Invalid outstanding payment amount' using errcode='23514'; end if;
  return new;
end;
$$;
revoke all on function pilotoki_payment_private.guard_tournament_payment_insert() from public,anon,authenticated;
grant execute on function pilotoki_payment_private.guard_tournament_payment_insert() to service_role;
create trigger guard_helloasso_tournament_payment_insert
before insert on pilotoki_payment_private.helloasso_tournament_attempts
for each row execute function pilotoki_payment_private.guard_tournament_payment_insert();
create trigger guard_stripe_tournament_payment_insert
before insert on public.tournament_stripe_payment_attempts
for each row execute function pilotoki_payment_private.guard_tournament_payment_insert();
create trigger guard_manual_tournament_payment_insert
before insert on public.tournament_manual_receipts
for each row execute function pilotoki_payment_private.guard_tournament_payment_insert();

-- Conservative initial policy: a refunded or disputed online attempt requires
-- reconciliation rather than an automatic change of provider. Terminal state
-- transitions must themselves be verified before this draft can be activated.
