-- Experimental leased verification queue; read-only provider work only.
alter table pilotoki_payment_private.helloasso_tournament_verification_queue
  add column claim_id uuid,
  add column claim_until timestamptz,
  add column claimed_generation bigint,
  add constraint helloasso_verification_claim_pair
    check ((claim_id is null and claim_until is null and claimed_generation is null)
      or (claim_id is not null and claim_until is not null
        and claimed_generation is not null and claimed_generation between 1 and generation));

create function pilotoki_payment_private.claim_helloasso_tournament_verification(
  target_environment text, batch_limit integer
) returns table(attempt_id uuid,generation bigint,claim_id uuid)
language plpgsql security invoker set search_path = ''
as $$
begin
  if target_environment is null or target_environment not in ('production','sandbox')
    or batch_limit is null or batch_limit not between 1 and 10
  then raise exception 'Invalid verification batch'; end if;
  return query
    with candidates as (
      select q.attempt_id
      from pilotoki_payment_private.helloasso_tournament_verification_queue q
      join pilotoki_payment_private.helloasso_tournament_attempts a on a.id=q.attempt_id
      where a.environment=target_environment and q.next_check_at<=clock_timestamp()
        and (q.claim_until is null or q.claim_until<=clock_timestamp())
      order by q.next_check_at,q.attempt_id
      limit batch_limit for update of q skip locked
    )
    update pilotoki_payment_private.helloasso_tournament_verification_queue q
    set claim_id=gen_random_uuid(),claim_until=clock_timestamp()+interval '2 minutes',
        claimed_generation=q.generation
    from candidates c where q.attempt_id=c.attempt_id
    returning q.attempt_id,q.generation,q.claim_id;
end;
$$;

-- An acknowledgement only removes the generation that was actually checked.
-- Old workers cannot acknowledge a replacement claim. Failed or superseded
-- checks retain the row and use a bounded delay rather than a tight loop.
create function pilotoki_payment_private.finish_helloasso_tournament_verification(
  target_attempt uuid, target_generation bigint, target_claim uuid,
  verification_complete boolean
) returns boolean language plpgsql security invoker set search_path = ''
as $$
declare
  current_generation bigint;
begin
  select q.generation into current_generation
    from pilotoki_payment_private.helloasso_tournament_verification_queue q
    where q.attempt_id=target_attempt and q.claim_id=target_claim
      and q.claim_until>clock_timestamp()
      and q.claimed_generation=target_generation for update;
  if not found or verification_complete is null or target_generation is null or target_generation<=0
    or target_generation>current_generation
  then return false; end if;
  if verification_complete is true and current_generation=target_generation then
    delete from pilotoki_payment_private.helloasso_tournament_verification_queue
      where attempt_id=target_attempt;
  else
    update pilotoki_payment_private.helloasso_tournament_verification_queue
      set claim_id=null,claim_until=null,claimed_generation=null,
        next_check_at=clock_timestamp()+interval '30 seconds'
      where attempt_id=target_attempt;
  end if;
  return true;
end;
$$;
revoke all on function pilotoki_payment_private.claim_helloasso_tournament_verification(text,integer) from public,anon,authenticated;
grant execute on function pilotoki_payment_private.claim_helloasso_tournament_verification(text,integer) to service_role;
revoke all on function pilotoki_payment_private.finish_helloasso_tournament_verification(uuid,bigint,uuid,boolean) from public,anon,authenticated;
grant execute on function pilotoki_payment_private.finish_helloasso_tournament_verification(uuid,bigint,uuid,boolean) to service_role;
