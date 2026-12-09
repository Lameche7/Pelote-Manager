-- CI/review draft only. Do not apply to a live project.
-- Existing planning rows remain untouched. Official swaps remove both original
-- rows before inserting replacements. Preserve legacy historical imports.
create or replace function pilotoki_private.tournament_daily_slot_conflict(
  target_match_id uuid,
  target_play_date date,
  counterpart_match_id uuid default null,
  counterpart_play_date date default null
)
returns boolean
language sql
stable
set search_path = ''
as $function$
  with proposed as (
    select target_match_id as match_id, target_play_date as play_date
    union all
    select counterpart_match_id, counterpart_play_date
    where counterpart_match_id is not null
      and counterpart_play_date is not null
  ), participants as (
    select p.match_id, p.play_date, m.tournament_id,
           unnest(array[m.team_a_id, m.team_b_id]) as team_id
    from proposed p
    join public.tournament_matches m on m.id = p.match_id
  )
  select exists (
    select 1
    from participants candidate
    join public.tournament_match_planning plan
      on plan.tournament_id = candidate.tournament_id
      and plan.play_date = candidate.play_date
    join public.tournament_matches other on other.id = plan.match_id
    where candidate.team_id in (other.team_a_id, other.team_b_id)
      and not exists (
        select 1 from proposed p where p.match_id = plan.match_id
      )
  ) or exists (
    select 1
    from participants a
    join participants b on a.match_id <> b.match_id
      and a.tournament_id = b.tournament_id
      and a.play_date = b.play_date
      and a.team_id = b.team_id
  );
$function$;

revoke all on function pilotoki_private.tournament_daily_slot_conflict(uuid,date,uuid,date)
  from public, anon, authenticated;

create or replace function pilotoki_private.guard_tournament_daily_team_limit()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  tournament_timezone text;
begin
  if tg_op = 'UPDATE' then
    if new.match_id = old.match_id
      and new.tournament_id = old.tournament_id
      and new.play_date = old.play_date then
      return new;
    end if;
  end if;

  -- Existing official save/apply RPCs already lock this tournament row.
  -- Serialize future planning writes in the same scope as those RPCs.
  select t.timezone into tournament_timezone
  from public.tournaments t
  where t.id = new.tournament_id
  for update;

  if new.play_date < (statement_timestamp() at time zone
    coalesce(tournament_timezone, 'Europe/Paris'))::date then
    return new;
  end if;

  if pilotoki_private.tournament_daily_slot_conflict(
    new.match_id, new.play_date
  ) then
    raise exception 'Une équipe ne peut pas jouer deux parties le même jour'
      using errcode = '23514';
  end if;
  return new;
end;
$function$;

revoke all on function pilotoki_private.guard_tournament_daily_team_limit()
  from public, anon, authenticated;

create trigger guard_tournament_daily_team_limit
before insert or update of match_id, tournament_id, play_date
on public.tournament_match_planning
for each row execute function pilotoki_private.guard_tournament_daily_team_limit();
