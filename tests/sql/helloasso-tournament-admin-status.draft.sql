-- Experimental combined team payment overview. Keep legacy RPC unchanged.
create or replace function public.admin_list_tournament_payments_for_club(
  target_club_id uuid, target_tournament_id uuid
) returns jsonb language plpgsql stable security definer set search_path = ''
as $$
declare
  tournament_row public.tournaments%rowtype;
begin
  if auth.uid() is null or target_club_id is null or not coalesce(
    public.can_administer_club(target_club_id,'payments.manage')
    or public.can_administer_club(target_club_id,'tournaments.manage')
    or pilotoki_private.has_active_platform_lease(auth.uid(),target_club_id),false
  ) then raise exception 'Access denied' using errcode='42501'; end if;
  select * into tournament_row from public.tournaments
    where id=target_tournament_id and club_id=target_club_id;
  if not found then raise exception 'Tournament not found' using errcode='42501'; end if;
  return coalesce((
    with sources as materialized (
      select value as row from jsonb_array_elements(public.admin_list_tournament_payment_sources_for_club(target_club_id,target_tournament_id))
    )
    select jsonb_agg(jsonb_build_object(
      'team_id',t.id,
      'sources',coalesce(src.row->'sources','[]'::jsonb),
      'helloasso_status',h.status,
      'status',case
        when p.status='disputed' then 'disputed'
        when h.status='uncertain' then 'uncertain'
        when refunds.pending>0 then 'refund_pending'
        when refunds.confirmed>0 and refunds.confirmed>=balances.received then 'refunded'
        when refunds.confirmed>0 then 'partially_refunded'
        when t.registration_price_cents=0 then 'free'
        when balances.received>=t.registration_price_cents then 'paid'
        when p.status in ('creating','open','processing') or h.status in ('creating','open','processing') then 'processing'
        when balances.received>0 then 'partial'
        else coalesce(h.status,p.status,'unpaid') end,
      'amount_cents',t.registration_price_cents,
      'received_cents',balances.received,
      'refunded_cents',refunds.confirmed,
      'refund_pending_cents',refunds.pending,
      'net_received_cents',balances.received-refunds.confirmed,
      'remaining_cents',case when refunds.confirmed+refunds.pending>0 then 0 else greatest(t.registration_price_cents-balances.received,0) end,
      'paid_at',greatest(p.paid_at,h.paid_at),
      'can_record_manual',t.status in ('pending','accepted')
        and refunds.confirmed+refunds.pending=0
        and balances.received<t.registration_price_cents
        and coalesce(h.status,'unpaid') not in ('creating','open','processing','uncertain','paid','refunded')
        and coalesce(p.status,'unpaid') not in ('creating','open','processing','disputed')
        and coalesce(public.can_administer_club(target_club_id,'payments.manage')
          or pilotoki_private.has_active_platform_lease(auth.uid(),target_club_id),false),
      'can_refund',h.status is null and balances.received>refunds.confirmed
        and coalesce(public.can_administer_club(target_club_id,'payments.manage')
          or pilotoki_private.has_active_platform_lease(auth.uid(),target_club_id),false),
      'manual_methods',to_jsonb(array_remove(array[
        case when policy.cash_enabled then 'cash' end,
        case when policy.cheque_enabled then 'cheque' end,
        case when policy.bank_transfer_enabled then 'bank_transfer' end
      ]::text[],null))
    ) order by t.id)
    from public.tournament_teams t
    left join public.club_payment_policies policy on policy.club_id=target_club_id
    left join lateral (
      select a.status,a.amount_cents,a.paid_at
      from public.tournament_stripe_payment_attempts a
      where a.team_id=t.id and a.club_id=target_club_id
        and a.tournament_id=target_tournament_id and a.livemode
      order by case when a.status in ('paid','disputed','processing','open','creating') then 0 else 1 end,
        a.created_at desc,a.id desc limit 1
    ) p on true
    left join lateral (
      select a.status,a.paid_at
      from pilotoki_payment_private.helloasso_tournament_attempts a
      where a.team_id=t.id and a.club_id=target_club_id
        and a.tournament_id=target_tournament_id and a.environment='production'
      order by case when a.status in ('paid','refunded','uncertain','processing','open','creating') then 0 else 1 end,
        a.created_at desc,a.id desc limit 1
    ) h on true
    left join sources src on src.row->>'team_id'=t.id::text
    cross join lateral (
      select coalesce((select sum(m.amount_cents) from public.tournament_manual_receipts m
        where m.team_id=t.id and m.club_id=target_club_id and m.tournament_id=target_tournament_id),0)
        +coalesce((select sum(a.amount_cents) from public.tournament_stripe_payment_attempts a
        where a.team_id=t.id and a.club_id=target_club_id and a.tournament_id=target_tournament_id
          and a.livemode and a.status='paid'),0)
        +coalesce((select sum(a.amount_cents) from pilotoki_payment_private.helloasso_tournament_attempts a
          where a.team_id=t.id and a.club_id=target_club_id and a.tournament_id=target_tournament_id
            and a.environment='production' and a.status in ('paid','refunded')
            and a.payment_id is not null and a.paid_at is not null),0) as received
    ) balances
    cross join lateral (
      select coalesce(sum(amount_cents) filter(where status='succeeded'),0) as confirmed,
        coalesce(sum(amount_cents) filter(where status in ('requested','pending')),0) as pending
      from (
        select f.amount_cents,f.status from public.tournament_payment_refunds f
        where f.club_id=target_club_id and f.tournament_id=target_tournament_id and f.team_id=t.id
        union all
        select r.amount_cents,case when r.status in ('submitting','uncertain') then 'pending' else r.status end
        from pilotoki_payment_private.helloasso_tournament_refunds r
        join pilotoki_payment_private.helloasso_tournament_attempts a on a.id=r.attempt_id
        where a.club_id=target_club_id and a.tournament_id=target_tournament_id and a.team_id=t.id
          and a.environment='production' and a.payment_id is not null
          and ((a.status='refunded' and r.status='succeeded' and r.confirmed_at is not null)
            or (a.status='paid' and r.status in ('requested','submitting','pending','uncertain')))
      ) f
    ) refunds
    where t.tournament_id=target_tournament_id
  ),'[]'::jsonb);
end;
$$;
revoke all on function public.admin_list_tournament_payments_for_club(uuid,uuid) from public,anon,authenticated;
grant execute on function public.admin_list_tournament_payments_for_club(uuid,uuid) to authenticated;

