-- The draft and all fixtures are installed only inside this rollback.
begin;
\ir tournament-daily-team-limit.draft.sql
select set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000001',true);
select set_config('request.jwt.claim.role','service_role',true);
set local role service_role;
select public.issue_platform_admin_lease('20000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000002',300);
reset role;
select set_config('request.jwt.claim.role','authenticated',true);

do $check$
declare
  c uuid := '00000000-0000-0000-0000-000000000002';
  r uuid := '71000000-0000-0000-0000-000000000002';
  t uuid;
  s uuid;
  team uuid;
  teams jsonb := '[]'::jsonb;
  ids uuid[];
  day_one date := current_date + 30;
  i integer;
begin
  if has_function_privilege('authenticated',
    'pilotoki_private.tournament_daily_slot_conflict(uuid,date,uuid,date)', 'execute')
    or has_function_privilege('anon',
    'pilotoki_private.guard_tournament_daily_team_limit()', 'execute') then
    raise exception 'Private daily guard is exposed';
  end if;

  t := public.platform_admin_create_tournament(c,jsonb_build_object(
    'season_id','70000000-0000-0000-0000-000000000002','name','CI daily limit',
    'pool_starts_on','2027-02-01','pool_ends_on','2027-02-28',
    'finals_starts_on','2027-03-01','finals_ends_on','2027-03-07',
    'registration_opens_at',now()+interval '1 day',
    'registration_closes_at',now()+interval '2 days',
    'registration_fee_cents',1500));
  perform public.platform_admin_save_tournament_configuration(c,t,jsonb_build_object(
    'resource_ids',jsonb_build_array(r),
    'series',jsonb_build_array(jsonb_build_object('name','CI series','capacity',8,'enabled',true)),
    'play_windows',jsonb_build_array(jsonb_build_object('weekday',1,'opens_at','18:00','closes_at','20:00'))));
  s := (public.platform_admin_get_tournament(c,t)->'series'->0->>'id')::uuid;
  update public.tournaments set status='registrations_closed' where id=t;
  for i in 1..3 loop
    insert into public.tournament_teams(tournament_id,series_id,status,contact_email)
      values(t,s,'accepted','daily-'||i||'@example.test') returning id into team;
    insert into public.tournament_team_players(team_id,tournament_id,role,first_name,last_name,email,display_order,club_name)
      values(team,t,'front','Fixture','Daily '||i,'daily-'||i||'@example.test',0,'Club B');
    teams:=teams||jsonb_build_array(jsonb_build_object('team_id',team,'display_order',i-1));
  end loop;
  perform public.admin_save_tournament_pools_for_club(c,t,jsonb_build_object('pools',
    jsonb_build_array(jsonb_build_object('series_id',s,'display_order',0,'target_size',3,'teams',teams))));
  perform public.admin_validate_tournament_pools_for_club(c,t);
  perform public.admin_prepare_tournament_matches_for_club(c,t);
  select array_agg(id order by display_order) into ids
    from public.tournament_matches where tournament_id=t;
  if cardinality(ids)<>3 then raise exception 'Expected three matches'; end if;

  insert into public.tournament_match_planning(match_id,tournament_id,resource_id,play_date,starts_at,ends_at,source)
    values(ids[1],t,r,day_one,'18:00','19:00','generated');
  begin
    insert into public.tournament_match_planning(match_id,tournament_id,resource_id,play_date,starts_at,ends_at,source)
      values(ids[2],t,r,day_one,'21:00','22:00','generated');
    raise exception 'Second daily match accepted' using errcode='XX000';
  exception when check_violation then
    if sqlerrm <> 'Une équipe ne peut pas jouer deux parties le même jour' then raise; end if;
  end;
  insert into public.tournament_match_planning(match_id,tournament_id,resource_id,play_date,starts_at,ends_at,source)
    values(ids[2],t,r,day_one+1,'21:00','22:00','generated');

  -- Free-slot report must not create another match on the occupied day.
  begin
    update public.tournament_match_planning set play_date=day_one where match_id=ids[2];
    raise exception 'Daily conflict through report accepted' using errcode='XX000';
  exception when check_violation then
    if sqlerrm <> 'Une équipe ne peut pas jouer deux parties le même jour' then raise; end if;
  end;
  -- Same day, new time is permitted when no additional fixture is created.
  update public.tournament_match_planning set starts_at='19:00',ends_at='20:00' where match_id=ids[1];

  if pilotoki_private.tournament_daily_slot_conflict(ids[1],day_one+1,ids[2],day_one)
    or not pilotoki_private.tournament_daily_slot_conflict(ids[1],day_one+2,ids[2],day_one+2)
    or not pilotoki_private.tournament_daily_slot_conflict(ids[1],day_one+1) then
    raise exception 'Daily swap preflight mismatch';
  end if;
  -- Actual official swap sequence: both old placements disappear first.
  delete from public.tournament_match_planning where match_id in (ids[1],ids[2]);
  insert into public.tournament_match_planning(match_id,tournament_id,resource_id,play_date,starts_at,ends_at,source)
    values(ids[1],t,r,day_one+1,'21:00','22:00','manual'),
          (ids[2],t,r,day_one,'19:00','20:00','manual');
  if (select count(*) from public.tournament_match_planning where tournament_id=t)<>2 then
    raise exception 'Valid swap did not preserve both fixtures';
  end if;
end $check$;
rollback;
