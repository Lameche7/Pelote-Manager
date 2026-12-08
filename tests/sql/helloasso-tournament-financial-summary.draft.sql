-- Experimental common finance summary; preserve existing RPC contract and authorization.
create or replace function public.admin_get_tournament_financial_summary_for_club(
  target_club_id uuid, target_tournament_id uuid
) returns jsonb language plpgsql stable security definer set search_path = ''
as $$
declare
  tournament_row public.tournaments%rowtype;
  fee integer;
  result jsonb;
begin
  if auth.uid() is null or target_club_id is null or not coalesce(
    public.can_administer_club(target_club_id,'payments.manage')
    or public.can_administer_club(target_club_id,'tournaments.manage')
    or pilotoki_private.has_active_platform_lease(auth.uid(),target_club_id),false
  ) then raise exception 'Access denied' using errcode='42501'; end if;
  select * into tournament_row from public.tournaments
    where id=target_tournament_id and club_id=target_club_id;
  if not found then raise exception 'Tournament not found' using errcode='42501'; end if;
  fee := coalesce(tournament_row.registration_fee_cents,0);
  with receipt_lines as (
    select p.team_id,p.amount_cents
    from public.tournament_stripe_payment_attempts p
    where p.club_id=target_club_id and p.tournament_id=target_tournament_id
      and p.livemode and p.status='paid'
    union all
    select m.team_id,m.amount_cents from public.tournament_manual_receipts m
    where m.club_id=target_club_id and m.tournament_id=target_tournament_id
    union all
    select h.team_id,h.amount_cents
    from pilotoki_payment_private.helloasso_tournament_attempts h
    where h.club_id=target_club_id and h.tournament_id=target_tournament_id
      and h.environment='production' and h.status in ('paid','refunded')
      and h.payment_id is not null and h.paid_at is not null
  ), receipts as (
    select team_id,sum(amount_cents)::bigint as received from receipt_lines group by team_id
  ), refund_lines as (
    select team_id,amount_cents,status,false as helloasso
    from public.tournament_payment_refunds
    where club_id=target_club_id and tournament_id=target_tournament_id
    union all
    select h.team_id,r.amount_cents,
      case when r.status in ('submitting','uncertain') then 'pending' else r.status end,true
    from pilotoki_payment_private.helloasso_tournament_refunds r
    join pilotoki_payment_private.helloasso_tournament_attempts h on h.id=r.attempt_id
    where h.club_id=target_club_id and h.tournament_id=target_tournament_id
      and h.environment='production' and h.payment_id is not null
      and ((h.status='refunded' and r.status='succeeded' and r.confirmed_at is not null)
        or (h.status='paid' and r.status in ('requested','submitting','pending','uncertain')))
  ), refunds as (
    select team_id,
      coalesce(sum(amount_cents) filter(where status='succeeded'),0) as confirmed,
      coalesce(sum(amount_cents) filter(where status='succeeded' and helloasso),0) as helloasso_confirmed,
      coalesce(sum(amount_cents) filter(where status in ('requested','pending')),0) as pending
    from refund_lines
    group by team_id
  ), series_totals as (
    select s.id,s.name,
      case when s.enabled then s.capacity else 0 end as capacity,
      count(t.id) filter(where t.status in ('pending','accepted')) as registered,
      count(t.id) filter(where t.status in ('pending','accepted') and coalesce(r.received,0)-coalesce(f.helloasso_confirmed,0)>=t.registration_price_cents and t.registration_price_cents>0) as paid_teams,
      count(t.id) filter(where t.status in ('pending','accepted') and coalesce(f.confirmed,0)+coalesce(f.pending,0)=0 and t.registration_price_cents>coalesce(r.received,0)) as unpaid_teams,
      coalesce(sum(t.registration_price_cents) filter(where t.status in ('pending','accepted')),0)::bigint as expected,
      coalesce(sum(r.received),0)::bigint as received,
      coalesce(sum(f.confirmed),0)::bigint as refunded,
      coalesce(sum(f.pending),0)::bigint as refund_pending,
      coalesce(sum(r.received) filter(where t.status in ('pending','accepted')),0)::bigint as active_received,
      coalesce(sum(greatest(t.registration_price_cents-coalesce(r.received,0),0)) filter(where t.status in ('pending','accepted') and coalesce(f.confirmed,0)+coalesce(f.pending,0)=0),0)::bigint as outstanding
    from public.tournament_series s
    left join public.tournament_teams t on t.series_id=s.id and t.tournament_id=s.tournament_id
    left join receipts r on r.team_id=t.id
    left join refunds f on f.team_id=t.id
    where s.tournament_id=target_tournament_id
    group by s.id,s.name,s.enabled,s.capacity
  )
  select jsonb_build_object(
    'fee_cents',fee,
    'registered_teams',coalesce(sum(registered),0),
    'capacity',coalesce(sum(capacity),0),
    'paid_teams',coalesce(sum(paid_teams),0),
    'unpaid_teams',coalesce(sum(unpaid_teams),0),
    'received_cents',coalesce(sum(received),0),
    'refunded_cents',coalesce(sum(refunded),0),
    'refund_pending_cents',coalesce(sum(refund_pending),0),
    'net_received_cents',coalesce(sum(received-refunded),0),
    'active_received_cents',coalesce(sum(active_received),0),
    'expected_cents',coalesce(sum(expected),0),
    'maximum_cents',coalesce(sum(expected+greatest(capacity-registered,0)*fee),0),
    'outstanding_cents',coalesce(sum(outstanding),0),
    'series',coalesce(jsonb_agg(jsonb_build_object(
      'id',id,'name',name,'registered_teams',registered,'capacity',capacity,
      'received_cents',received,'expected_cents',expected,
      'refunded_cents',refunded,'refund_pending_cents',refund_pending,
      'net_received_cents',received-refunded,
      'maximum_cents',expected+greatest(capacity-registered,0)*fee,'outstanding_cents',outstanding
    ) order by name,id),'[]'::jsonb),
    'coverage','stripe_helloasso_and_manual_confirmed'
  ) into result from series_totals;
  return result;
end;
$$;
revoke all on function public.admin_get_tournament_financial_summary_for_club(uuid,uuid) from public,anon,authenticated;
grant execute on function public.admin_get_tournament_financial_summary_for_club(uuid,uuid) to authenticated;
