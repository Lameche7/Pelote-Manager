-- Serialize only operations that consume a new reserved place.
-- Keep the existing capacity predicate and payment state transitions intact.
create or replace function pilotoki_private.guard_tournament_series_capacity()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  series_capacity integer;
  series_enabled boolean;
begin
  if new.status not in ('pending','accepted') then
    return new;
  end if;
  if tg_op = 'UPDATE' then
    if old.series_id = new.series_id and old.status in ('pending','accepted') then
      return new;
    end if;
  end if;

  -- NO KEY UPDATE is compatible with foreign-key KEY SHARE locks.
  -- No source-series lock is acquired, so opposite moves do not lock two series.
  select s.capacity, s.enabled into series_capacity, series_enabled
  from public.tournament_series s
  where s.id = new.series_id and s.tournament_id = new.tournament_id
  for no key update;

  if not found or not coalesce(series_enabled,false) then
    raise exception 'Tournament series is invalid' using errcode = '22023';
  end if;

  -- A separate statement after the lock gets a fresh READ COMMITTED snapshot.
  -- Reject stronger isolation levels rather than using a stale count.
  if current_setting('transaction_isolation') <> 'read committed' then
    raise exception 'Tournament registration requires read committed isolation'
      using errcode = '40001';
  end if;

  if public.tournament_series_reserved_count(new.series_id,new.id) >= series_capacity then
    raise exception 'Tournament series is full' using errcode = 'P0001';
  end if;
  return new;
end;
$$;
revoke all on function pilotoki_private.guard_tournament_series_capacity() from public, anon, authenticated;

-- PostgreSQL runs same-kind triggers alphabetically. Run after auto-acceptance
-- so the guard checks the actual final status before writing the row.
create trigger z_tournament_teams_capacity_guard
before insert or update of series_id, tournament_id, status on public.tournament_teams
for each row execute function pilotoki_private.guard_tournament_series_capacity();
