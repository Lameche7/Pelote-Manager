-- Ephemeral CI only: prove the 24h boundary and cross-tournament commitments.
begin;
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
 ids uuid[] := '{}';
 mids uuid[] := '{}';
 team uuid;
 teams uuid[];
 i int;
 j int;
 w jsonb;
begin
 for i in 1..2 loop
  t := public.platform_admin_create_tournament(c,jsonb_build_object(
    'season_id','70000000-0000-0000-0000-000000000002','name','CI rest '||i,
    'pool_starts_on','2027-02-01','pool_ends_on','2027-02-28',
    'finals_starts_on','2027-03-01','finals_ends_on','2027-03-07',
    'registration_opens_at',now()+interval '1 day','registration_closes_at',now()+interval '2 days',
    'registration_fee_cents',1500));
  perform public.platform_admin_save_tournament_configuration(c,t,jsonb_build_object(
    'resource_ids',jsonb_build_array(r),
    'series',jsonb_build_array(jsonb_build_object('name','CI series','capacity',8,'enabled',true)),
    'play_windows',jsonb_build_array(jsonb_build_object('weekday',1,'opens_at','18:00','closes_at','20:00'))));
  s := (public.platform_admin_get_tournament(c,t)->'series'->0->>'id')::uuid;
  ids:=array_append(ids,t);
  teams:='{}';
  for j in 1..2 loop
    insert into public.tournament_teams(tournament_id,series_id,status,contact_email)
      values(t,s,'accepted','rest-'||i||'-'||j||'@example.test') returning id into team;
    teams:=array_append(teams,team);
    insert into public.tournament_team_players(team_id,tournament_id,role,first_name,last_name,email,display_order,club_name)
      values(team,t,'front','Fixture',case when j=1 then 'Shared' else 'Other '||i end,'rest-'||i||'-'||j||'@example.test',0,'Club B');
  end loop;
  update public.tournaments set status='pools_validated' where id=t;
  insert into public.tournament_matches(tournament_id,series_id,team_a_id,team_b_id,phase,status)
    values(t,s,teams[1],teams[2],'pools','scheduled') returning id into team;
  mids:=array_append(mids,team);
 end loop;
 insert into public.tournament_match_planning(tournament_id,match_id,resource_id,play_date,starts_at,ends_at)
   values(ids[1],mids[1],r,'2027-02-01','18:00','19:00');
 set constraints tournament_operational_player_rest_guard immediate;
 begin
   insert into public.tournament_match_planning(tournament_id,match_id,resource_id,play_date,starts_at,ends_at)
     values(ids[2],mids[2],r,'2027-02-02','18:59','19:59');
   raise exception '23h59 rest accepted' using errcode='XX000';
 exception when check_violation then
   if sqlerrm<>'Tournament player needs 24 hours of rest' then raise; end if;
 end;
 insert into public.tournament_match_planning(tournament_id,match_id,resource_id,play_date,starts_at,ends_at)
   values(ids[2],mids[2],r,'2027-02-02','19:00','20:00');
 if pilotoki_private.operational_player_rest_conflict(mids[1]) or pilotoki_private.operational_player_rest_conflict(mids[2])
 then raise exception 'Exactly 24h should be allowed'; end if;
 w:=public.admin_get_tournament_planning_workspace_for_club(c,ids[2]);
 if (w->'tournament'->>'minimum_rest_minutes')::int<>1440
   or jsonb_array_length(w->'external_player_commitments')<>1
   or not exists (select 1 from jsonb_array_elements(w->'slots') v where v ? 'absolute_start_minute' and v ? 'absolute_end_minute')
 then raise exception 'Missing operational rest workspace data'; end if;
 -- A legacy invalid schedule cannot be published, even without editing its placement.
 set constraints tournament_operational_player_rest_guard deferred;
 update public.tournament_match_planning set starts_at='18:00',ends_at='19:00' where match_id=mids[2];
 begin
   update public.tournaments set status='planning_published' where id=ids[1];
   raise exception 'Publication accepted insufficient rest' using errcode='XX000';
 exception when check_violation then
   if sqlerrm<>'Tournament player needs 24 hours of rest' then raise; end if;
 end;
 update public.tournament_match_planning set starts_at='19:00',ends_at='20:00' where match_id=mids[2];
 set constraints tournament_operational_player_rest_guard immediate;
end $check$;
rollback;
