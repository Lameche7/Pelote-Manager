-- Sandbox routing only. No fallback to a live provider from this function.
create function pilotoki_payment_private.resolve_sandbox_tournament_payment_route(
  target_actor uuid,target_team uuid
) returns jsonb language plpgsql security invoker set search_path=''
as $$
declare
  t public.tournament_teams%rowtype;
  tour public.tournaments%rowtype;
  has_stripe boolean;
  has_helloasso boolean;
begin
  if target_actor is null or target_team is null then return null; end if;
  select * into t from public.tournament_teams
    where id=target_team and submitted_by=target_actor;
  if not found then return null; end if;
  select * into tour from public.tournaments where id=t.tournament_id;
  if not found then return null; end if;
  select exists(select 1 from public.tournament_stripe_payment_attempts a
    where a.team_id=t.id and a.club_id=tour.club_id and a.tournament_id=tour.id
      and not a.livemode and a.status in ('creating','open','processing','paid','disputed','refunded'))
    into has_stripe;
  select exists(select 1 from pilotoki_payment_private.helloasso_tournament_attempts a
    where a.team_id=t.id and a.club_id=tour.club_id and a.tournament_id=tour.id
      and a.environment='sandbox' and a.status in ('creating','open','processing','paid','uncertain','refunded'))
    into has_helloasso;
  if has_stripe and has_helloasso then
    return jsonb_build_object('route','blocked','reason','conflicting_attempts');
  elsif has_stripe then
    return jsonb_build_object('route','blocked','reason','existing_stripe');
  elsif has_helloasso then
    return jsonb_build_object('route','helloasso','action','review');
  end if;
  if t.status not in ('pending','accepted') or coalesce(t.registration_price_cents,0)<=0
    or not coalesce(public.tournament_registration_is_open(tour.id),false)
  then return jsonb_build_object('route','blocked','reason','registration_unavailable'); end if;
  if not exists(select 1 from pilotoki_payment_private.activity_preferences p
    where p.club_id=tour.club_id and p.environment='sandbox'
      and p.activity='tournament' and p.provider='helloasso')
  then return jsonb_build_object('route','blocked','reason','not_configured'); end if;
  if not exists(select 1 from pilotoki_payment_private.helloasso_connections h
    join pilotoki_payment_private.helloasso_credentials c using(credential_ref)
    where h.club_id=tour.club_id and h.environment='sandbox'
      and h.disconnected_at is null and h.verified_at is not null
      and h.charges_enabled and h.cash_in_compliance='eligible'
      and not c.reconnect_required and c.refresh_claim is null
      and c.access_expires_at>clock_timestamp()+interval '1 minute'
      and c.refresh_expires_at>clock_timestamp())
  then return jsonb_build_object('route','blocked','reason','connection_unavailable'); end if;
  return jsonb_build_object('route','helloasso','action','start');
end;
$$;
revoke all on function pilotoki_payment_private.resolve_sandbox_tournament_payment_route(uuid,uuid) from public,anon,authenticated,service_role;
-- Advisory read only. The checkout writer rechecks eligibility under lock.

-- Separate advisory dispatch for the mixed-provider UI. Existing real Stripe
-- payments retain their original route. Never infer Stripe from an API error.
create function pilotoki_payment_private.resolve_sandbox_tournament_payment_dispatch(
  target_actor uuid,target_team uuid
) returns jsonb language plpgsql security invoker set search_path=''
as $$
declare
  t public.tournament_teams%rowtype;
  tour public.tournaments%rowtype;
  stripe_active boolean;
  helloasso_active boolean;
  helloasso_selected boolean;
begin
  if target_actor is null or target_team is null then return null; end if;
  select * into t from public.tournament_teams
    where id=target_team and submitted_by=target_actor;
  if not found then return null; end if;
  select * into tour from public.tournaments where id=t.tournament_id;
  if not found then return null; end if;
  select exists(
    select 1 from public.tournament_stripe_payment_attempts a
    where a.team_id=t.id and a.club_id=tour.club_id and a.tournament_id=tour.id
      and a.status in ('creating','open','processing','paid','disputed','refunded')
  ) into stripe_active;
  select exists(
    select 1 from pilotoki_payment_private.helloasso_tournament_attempts a
    where a.team_id=t.id and a.club_id=tour.club_id and a.tournament_id=tour.id
      and a.status in ('creating','open','processing','paid','uncertain','refunded')
  ) into helloasso_active;
  if stripe_active and helloasso_active then
    return jsonb_build_object('route','blocked');
  elsif helloasso_active then
    -- Production HelloAsso is not supported by this experimental dispatch.
    if exists(select 1 from pilotoki_payment_private.helloasso_tournament_attempts a
      where a.team_id=t.id and a.environment='production'
        and a.status in ('creating','open','processing','paid','uncertain','refunded'))
    then return jsonb_build_object('route','blocked'); end if;
    return jsonb_build_object('route','helloasso','action','review');
  elsif stripe_active then
    return jsonb_build_object('route','stripe');
  end if;
  select exists(select 1 from pilotoki_payment_private.activity_preferences p
    where p.club_id=tour.club_id and p.environment='sandbox'
      and p.activity='tournament' and p.provider='helloasso')
    into helloasso_selected;
  if helloasso_selected then
    return pilotoki_payment_private.resolve_sandbox_tournament_payment_route(target_actor,target_team);
  end if;
  -- An unexpected production HelloAsso preference must never route to Stripe.
  if exists(select 1 from pilotoki_payment_private.activity_preferences p
    where p.club_id=tour.club_id and p.environment='production'
      and p.activity='tournament' and p.provider='helloasso')
  then return jsonb_build_object('route','blocked'); end if;
  return jsonb_build_object('route','stripe');
end;
$$;
revoke all on function pilotoki_payment_private.resolve_sandbox_tournament_payment_dispatch(uuid,uuid) from public,anon,authenticated,service_role;

-- Install only after synthetic legacy attempts have been created in CI.
-- The production variant is deliberately not enabled. The sandbox guard
-- prevents a stale Stripe screen from creating a new checkout after selection
-- of HelloAsso. Historical Stripe attempts are not modified.
create function pilotoki_payment_private.guard_sandbox_stripe_provider_selection()
returns trigger language plpgsql security invoker set search_path=''
as $$
begin
  if new.livemode then return new; end if;
  perform 1 from public.tournament_teams t
    where t.id=new.team_id for update;
  perform pg_catalog.pg_advisory_xact_lock_shared(pg_catalog.hashtextextended('pilotoki:sandbox:tournament:'||new.club_id::text,0));
  if exists(select 1 from pilotoki_payment_private.activity_preferences p
    where p.club_id=new.club_id and p.environment='sandbox'
      and p.activity='tournament' and p.provider='helloasso')
  then raise exception 'Selected provider is HelloAsso' using errcode='23514'; end if;
  return new;
end;
$$;
revoke all on function pilotoki_payment_private.guard_sandbox_stripe_provider_selection() from public,anon,authenticated;
grant execute on function pilotoki_payment_private.guard_sandbox_stripe_provider_selection() to service_role;
