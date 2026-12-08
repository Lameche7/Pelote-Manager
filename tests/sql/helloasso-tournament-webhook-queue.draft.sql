-- Experimental notification queue. No live endpoint or worker.
-- Notifications are hints, not financial evidence. Store no raw payload.
create table pilotoki_payment_private.helloasso_tournament_verification_queue (
  attempt_id uuid primary key references
    pilotoki_payment_private.helloasso_tournament_attempts(id) on delete restrict,
  requested_at timestamptz not null default clock_timestamp(),
  next_check_at timestamptz not null default clock_timestamp(),
  generation bigint not null default 1 check (generation>0),
  last_event_type text not null check (last_event_type in ('Order','Payment'))
);
alter table pilotoki_payment_private.helloasso_tournament_verification_queue enable row level security;
revoke all on pilotoki_payment_private.helloasso_tournament_verification_queue from public,anon,authenticated;
grant select,insert,update,delete on pilotoki_payment_private.helloasso_tournament_verification_queue to service_role;

-- The environment is derived from trusted endpoint configuration, not payload.
-- Only previously recorded provider intents may enter the queue.
-- Repeated hints coalesce and cannot postpone a pending verification.
create function pilotoki_payment_private.enqueue_helloasso_tournament_verification(
  target_attempt uuid, target_environment text, event_type text
) returns boolean language plpgsql security invoker set search_path = ''
as $$
begin
  if target_attempt is null or target_environment is null
    or target_environment not in ('production','sandbox')
    or event_type is null or event_type not in ('Order','Payment')
  then return false; end if;
  insert into pilotoki_payment_private.helloasso_tournament_verification_queue as q
    (attempt_id,last_event_type)
  select a.id,event_type
  from pilotoki_payment_private.helloasso_tournament_attempts a
  where a.id=target_attempt and a.environment=target_environment
    and a.checkout_intent_id is not null
  on conflict (attempt_id) do update
    set requested_at=clock_timestamp(),
        generation=q.generation+1,
        last_event_type=excluded.last_event_type;
  return found;
end;
$$;
revoke all on function pilotoki_payment_private.enqueue_helloasso_tournament_verification(uuid,text,text) from public,anon,authenticated;
grant execute on function pilotoki_payment_private.enqueue_helloasso_tournament_verification(uuid,text,text) to service_role;

-- Generation tracking allows a future worker to avoid acknowledging a newer
-- notification with an older verification result. Worker claiming, backoff,
-- rate limiting and periodic reconciliation are separate activation gates.
