-- Experimental full-refund request storage. No live refund calls.
-- One request per original payment; ambiguous outcomes require reconciliation.
create table pilotoki_payment_private.helloasso_tournament_refunds (
  id uuid primary key default gen_random_uuid(),
  attempt_id uuid not null unique references
    pilotoki_payment_private.helloasso_tournament_attempts(id) on delete restrict,
  requested_by uuid not null,
  amount_cents integer not null check (amount_cents>0),
  status text not null default 'requested'
    check (status in ('requested','submitting','pending','uncertain','succeeded','failed')),
  requested_at timestamptz not null default clock_timestamp()
);
alter table pilotoki_payment_private.helloasso_tournament_refunds enable row level security;
revoke all on pilotoki_payment_private.helloasso_tournament_refunds from public,anon,authenticated,service_role;

create function pilotoki_payment_private.guard_helloasso_refund_identity()
returns trigger language plpgsql security invoker set search_path = ''
as $$
begin
  if tg_op='UPDATE' then
    if row(new.id,new.attempt_id,new.requested_by,new.amount_cents,new.requested_at)
      is distinct from row(old.id,old.attempt_id,old.requested_by,old.amount_cents,old.requested_at)
    then raise exception 'Immutable HelloAsso refund identity' using errcode='23514'; end if;
    if new.status is distinct from old.status and not (
      (old.status='requested' and new.status='submitting') or
      (old.status='submitting' and new.status in ('pending','uncertain','succeeded','failed')) or
      (old.status in ('pending','uncertain') and new.status in ('succeeded','failed'))
    ) then raise exception 'Invalid HelloAsso refund transition' using errcode='23514'; end if;
  else
    if new.status<>'requested' or not exists(
      select 1 from pilotoki_payment_private.helloasso_tournament_attempts a
      where a.id=new.attempt_id and a.status='paid'
        and a.payment_id is not null and a.amount_cents=new.amount_cents
    ) then raise exception 'Invalid initial refund request' using errcode='23514'; end if;
  end if;
  return new;
end;
$$;
create trigger guard_helloasso_refund_identity
before insert or update on pilotoki_payment_private.helloasso_tournament_refunds
for each row execute function pilotoki_payment_private.guard_helloasso_refund_identity();

create function pilotoki_payment_private.prepare_helloasso_tournament_refund(
  target_actor uuid, target_attempt uuid, target_club uuid, target_environment text
) returns jsonb language plpgsql security invoker set search_path = ''
as $$
declare
  a pilotoki_payment_private.helloasso_tournament_attempts%rowtype;
  r pilotoki_payment_private.helloasso_tournament_refunds%rowtype;
begin
  if target_actor is null or target_attempt is null or target_club is null
    or target_environment is null or target_environment not in ('production','sandbox')
  then return null; end if;
  if not pilotoki_payment_private.lock_helloasso_payment_authorization(target_actor,target_club)
  then return null; end if;
  -- Same team lock as checkout and payment confirmation.
  perform 1 from public.tournament_teams t
    join pilotoki_payment_private.helloasso_tournament_attempts p on p.team_id=t.id
    where p.id=target_attempt and p.club_id=target_club
      and p.environment=target_environment for update of t;
  if not found then return null; end if;
  select * into a from pilotoki_payment_private.helloasso_tournament_attempts
    where id=target_attempt and club_id=target_club and environment=target_environment for update;
  if not found then return null; end if;
  select * into r from pilotoki_payment_private.helloasso_tournament_refunds
    where attempt_id=a.id for update;
  if found then
    return jsonb_build_object('action','reconcile','refund_id',r.id,'status',r.status);
  end if;
  if a.status<>'paid' or a.payment_id is null or a.order_id is null then return null; end if;
  perform 1 from pilotoki_payment_private.helloasso_connections h
    join pilotoki_payment_private.helloasso_credentials c using(credential_ref)
    where h.club_id=a.club_id and h.environment=a.environment
      and h.organization_slug=a.organization_slug and h.credential_ref=a.credential_ref
      and h.refunds_enabled and h.verified_at is not null and h.disconnected_at is null
      and not c.reconnect_required and c.refresh_claim is null
      and c.access_expires_at>clock_timestamp()+interval '1 minute'
      and c.refresh_expires_at>clock_timestamp()
    for share of h,c;
  if not found then return null; end if;
  insert into pilotoki_payment_private.helloasso_tournament_refunds
    (attempt_id,requested_by,amount_cents)
  values(a.id,target_actor,a.amount_cents) returning * into r;
  return jsonb_build_object('action','prepared','refund_id',r.id,'status',r.status,
    'amount_cents',r.amount_cents,'attempt_id',a.id);
end;
$$;
revoke all on function pilotoki_payment_private.guard_helloasso_refund_identity() from public,anon,authenticated,service_role;
revoke all on function pilotoki_payment_private.prepare_helloasso_tournament_refund(uuid,uuid,uuid,text) from public,anon,authenticated,service_role;
-- Owner-only until provider permissions, reconciliation and accounting tests pass.
-- A request is not a completed refund; never change the team or payment here.
