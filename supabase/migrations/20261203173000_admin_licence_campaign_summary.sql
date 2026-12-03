-- Licence campaign reporting, restricted to the requested club.
create or replace function public.admin_get_licence_campaign_summary(target_club_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null or not public.has_club_permission(target_club_id, 'members.manage') then
    raise exception 'Forbidden' using errcode = '42501';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'seasonId', s.id,
      'previousSeasonName', prev.name,
      'previousLicensed', case when prev.id is null then null else cohort.total end,
      'previousStarted', cohort.started,
      'previousRenewed', cohort.renewed,
      'previousNotStarted', cohort.not_started,
      'currentLicensed', current_members.total,
      'receivedCents', finance.received,
      'simulatedCents', finance.simulated,
      'cancelledReceivedCents', finance.cancelled_received,
      'remainingCents', finance.remaining
    ) order by s.starts_on desc)
    from public.club_seasons s
    left join lateral (
      select ps.id, ps.name from public.club_seasons ps
      where ps.club_id = s.club_id and ps.starts_on < s.starts_on
      order by ps.starts_on desc, ps.id limit 1
    ) prev on true
    cross join lateral (
      select count(*) as total,
        count(*) filter (where flags.started) as started,
        count(*) filter (where flags.renewed) as renewed,
        count(*) filter (where not flags.started and not flags.renewed) as not_started
      from (
        select distinct ms.club_member_id from public.club_member_seasons ms
        where ms.club_id = s.club_id and ms.club_season_id = prev.id and ms.is_licensed
      ) old
      cross join lateral (
        select exists(select 1 from public.licence_requests r
          where r.club_id = s.club_id and r.club_season_id = s.id
            and r.club_member_id = old.club_member_id and r.status <> 'cancelled') as started,
          exists(select 1 from public.club_member_seasons ms
            where ms.club_id = s.club_id and ms.club_season_id = s.id
              and ms.club_member_id = old.club_member_id and ms.is_licensed) as renewed
      ) flags
    ) cohort
    cross join lateral (
      select count(distinct ms.club_member_id) as total
      from public.club_member_seasons ms
      where ms.club_id = s.club_id and ms.club_season_id = s.id and ms.is_licensed
    ) current_members
    cross join lateral (
      select
        coalesce(sum(p.real_paid) filter (where r.status <> 'cancelled'),0) as received,
        coalesce(sum(p.test_paid) filter (where r.status <> 'cancelled'),0) as simulated,
        coalesce(sum(p.real_paid) filter (where r.status = 'cancelled'),0) as cancelled_received,
        coalesce(sum(greatest(r.amount_cents - p.real_paid,0)) filter (where r.status <> 'cancelled'),0) as remaining
      from public.licence_requests r
      cross join lateral (
        select coalesce(sum(x.amount_cents) filter (where x.metadata->>'simulated' is distinct from 'true'
          and x.provider_checkout_intent_id is not null),0) as real_paid,
          coalesce(sum(x.amount_cents) filter (where x.metadata->>'simulated' = 'true'),0) as test_paid
        from public.payments x
        where x.licence_request_id = r.id and x.payment_context = 'licence' and x.status = 'paid'
      ) p
      where r.club_id = s.club_id and r.club_season_id = s.id
    ) finance
    where s.club_id = target_club_id
  ), '[]'::jsonb);
end;
$$;
revoke all on function public.admin_get_licence_campaign_summary(uuid) from public, anon, authenticated;
grant execute on function public.admin_get_licence_campaign_summary(uuid) to authenticated;
