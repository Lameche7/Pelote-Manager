-- Ephemeral CI only: two tournaments and two resources, all rolled back.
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
  r1 uuid := '71000000-0000-0000-0000-000000000002';
  r2 uuid := '71000000-0000-0000-0000-000000000003';
  t uuid;
  s uuid;
  t1 uuid;
  t2 uuid;
  team uuid;
  j integer;
  i integer;
  teams jsonb;
  p1 jsonb;
  p2 jsonb;
  w jsonb;
  shared_identity uuid;
  first_team uuid;
  event_id_value uuid;
  series_id_value uuid;
  reserved_slot jsonb;
  reservation_id_value uuid;
  unlock_expected jsonb;
  unlock_pool_ids uuid[];
  unlock_match_ids uuid[];
  unlock_slot_count integer;
  deadline_payload jsonb;
  extended_plan jsonb;
  t2_series uuid;
begin
  if pilotoki_private.planning_registration_player_key(c,'Jean','Dupont','06 12 34 56 78')
    is distinct from pilotoki_private.planning_registration_player_key(c,' JEAN ','DUPONT','+33 6 12 34 56 78')
    or pilotoki_private.planning_registration_player_key(c,'Jean','Dupont','0612345678') is null
    or pilotoki_private.planning_registration_player_key(c,'Jean','Dupont','0612345678')
      is not distinct from pilotoki_private.planning_registration_player_key(c,'Paul','Dupont','0612345678')
    or pilotoki_private.planning_registration_player_key(c,'Jean','Dupont','0612345678')
      is not distinct from pilotoki_private.planning_registration_player_key('00000000-0000-0000-0000-000000000001','Jean','Dupont','0612345678')
    or pilotoki_private.planning_registration_player_key(c,'Jean','Dupont','') is not null
  then raise exception 'Invalid planning-only registration identity'; end if;
  insert into public.reservable_resources(id,club_id,name) values(r2,c,'CI second court');
  for j in 1..2 loop
  t := public.platform_admin_create_tournament(c,jsonb_build_object(
    'season_id','70000000-0000-0000-0000-000000000002','name','CI planning '||j,
    'pool_starts_on','2027-02-01','pool_ends_on','2027-02-28',
    'finals_starts_on','2027-03-01','finals_ends_on','2027-03-07',
    'registration_opens_at',now()+interval '1 day','registration_closes_at',now()+interval '2 days',
    'registration_fee_cents',1500));
  perform public.platform_admin_save_tournament_configuration(c,t,jsonb_build_object(
    'resource_ids',jsonb_build_array(r1,r2),
    'series',jsonb_build_array(jsonb_build_object('name','CI series','capacity',8,'enabled',true)),
    'play_windows',jsonb_build_array(jsonb_build_object('weekday',1,'opens_at','18:00','closes_at','20:00'))));
  s := (public.platform_admin_get_tournament(c,t)->'series'->0->>'id')::uuid;

    if j=1 then t1:=t; else t2:=t; end if;
    update public.tournaments set status='registrations_closed' where id=t;
    teams:='[]'::jsonb;
    for i in 1..3 loop
      insert into public.tournament_teams(tournament_id,series_id,status,contact_email)
        values(t,s,'accepted','planning-'||j||'-'||i||'@example.test') returning id into team;
      insert into public.tournament_team_players(team_id,tournament_id,role,first_name,last_name,email,display_order,club_name)
        values(team,t,'front','Fixture','Player '||j||'-'||i,'planning-'||j||'-'||i||'@example.test',0,'Club B');
      insert into public.tournament_team_availability_slots(team_id,tournament_id,play_date,starts_at,ends_at)
        select team,t,play_date,starts_at,ends_at from public.tournament_generated_slots(t) where phase='pools';
      insert into public.tournament_team_availability_slots(team_id,tournament_id,play_date,starts_at,ends_at)
        select team,t,play_date,starts_at,ends_at from public.tournament_generated_slots(t) where phase='finals';
      teams:=teams||jsonb_build_array(jsonb_build_object('team_id',team,'display_order',i-1));
    end loop;
    update public.tournaments set status='registrations_open' where id=t;
    w:=public.super_admin_get_planning_lab_workspace(c,t);
    if w->'tournament'->>'status' is distinct from 'registrations_open'
      or jsonb_array_length(w->'teams')<>3
      or jsonb_array_length(w->'pool_workspace'->'teams')<>3
      or jsonb_array_length(w->'slots')=0
      or jsonb_array_length(w->'availability')<>3
      or jsonb_array_length(w->'player_identities')<>3
      or w->'matches' is distinct from '[]'::jsonb
      or w->'planning' is distinct from '[]'::jsonb
    then raise exception 'Invalid early laboratory snapshot'; end if;
    w:=public.super_admin_get_planning_lab_finals(c,t);
    if w->>'tournament_id' is distinct from t::text
      or jsonb_array_length(w->'slots')=0
      or jsonb_array_length(w->'availability')<>3
      or exists(select 1 from jsonb_array_elements(w->'slots') slot
        where (slot->>'date')::date not between date '2027-03-01' and date '2027-03-07')
      or exists(select 1 from jsonb_array_elements(w->'availability') entry
        where jsonb_array_length(entry->'slots')=0)
    then raise exception 'Invalid finals laboratory snapshot'; end if;
    begin
      perform public.super_admin_get_planning_lab_finals('00000000-0000-0000-0000-000000000001',t);
      raise exception 'Foreign club finals laboratory read' using errcode='XX000';
    exception when insufficient_privilege then null; end;
    reserved_slot:=w->'slots'->0;
    insert into public.reservations(resource_id,status,starts_at,ends_at)
      values((reserved_slot->>'resource_id')::uuid,'confirmed',
        timezone((select timezone from public.tournaments where id=t),(reserved_slot->>'date')::date + (reserved_slot->>'starts_at')::time),
        timezone((select timezone from public.tournaments where id=t),(reserved_slot->>'date')::date + (reserved_slot->>'ends_at')::time))
      returning id into reservation_id_value;
    w:=public.super_admin_get_planning_lab_finals(c,t);
    if exists(select 1 from jsonb_array_elements(w->'slots') slot
      where slot->>'id'=reserved_slot->>'id')
    then raise exception 'Reserved finals slot leaked into laboratory'; end if;
    delete from public.reservations where id=reservation_id_value;
    if (select status from public.tournaments where id=t) is distinct from 'registrations_open'
      or exists(select 1 from public.tournament_pools where tournament_id=t)
      or exists(select 1 from public.tournament_matches where tournament_id=t)
      or exists(select 1 from public.tournament_match_planning where tournament_id=t)
    then raise exception 'Laboratory snapshot modified official data'; end if;
    begin
      perform public.super_admin_get_planning_lab_workspace('00000000-0000-0000-0000-000000000001',t);
      raise exception 'Foreign club laboratory read' using errcode='XX000';
    exception when insufficient_privilege then null; end;
    update public.tournaments set status='registrations_closed' where id=t;
    perform public.admin_save_tournament_pools_for_club(c,t,jsonb_build_object('pools',jsonb_build_array(jsonb_build_object('series_id',s,'display_order',0,'target_size',3,'teams',teams))));
    perform public.admin_validate_tournament_pools_for_club(c,t);
    if public.admin_prepare_tournament_matches_for_club(c,t)<>3 then raise exception 'Expected three matches'; end if;
    if public.admin_prepare_tournament_matches_for_club(c,t)<>3 then raise exception 'Duplicate match preparation'; end if;
    select jsonb_build_object('planning',jsonb_agg(jsonb_build_object('match_id',m.id,'resource_id',r1,'play_date',g.play_date,'starts_at',g.starts_at,'ends_at',g.ends_at,'source','generated') order by m.n))
    into w
    from (select id,row_number() over(order by display_order) n from public.tournament_matches where tournament_id=t) m
    join (select play_date,starts_at,ends_at,row_number() over(order by play_date,starts_at) n from public.tournament_generated_slots(t) where phase='pools') g on g.n=m.n;
    if j=1 then p1:=w; else p2:=w; end if;
  end loop;
  select id into series_id_value from public.tournament_series where tournament_id=t1;
  insert into public.events(club_id,color) values(c,'#2563EB') returning id into event_id_value;
  insert into public.tournament_match_events(match_id,event_id)
    values((p1->'planning'->0->>'match_id')::uuid,event_id_value);
  perform public.admin_update_tournament_series_colors_for_club(c,t1,jsonb_build_array(jsonb_build_object('id',series_id_value,'color','#AABBCC')));
  if (select color from public.tournament_series where id=series_id_value) is distinct from '#AABBCC'
    or (select color from public.events where id=event_id_value) is distinct from '#AABBCC' then
    raise exception 'Series color not synchronized';
  end if;
  begin
    perform public.admin_update_tournament_series_colors_for_club(c,t2,jsonb_build_array(jsonb_build_object('id',series_id_value,'color','#112233')));
    raise exception 'Foreign series color accepted' using errcode='XX000';
  exception when invalid_parameter_value then null; end;
  perform set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000004',true);
  begin
    perform public.super_admin_get_planning_lab_workspace(c,t1);
    raise exception 'Unauthorized laboratory read' using errcode='XX000';
  exception when insufficient_privilege then null; end;
  begin
    perform public.super_admin_get_planning_lab_finals(c,t1);
    raise exception 'Unauthorized finals laboratory read' using errcode='XX000';
  exception when insufficient_privilege then null; end;
  begin
    perform public.admin_get_tournament_planning_workspace_for_club(c,t1);
    raise exception 'Unauthorized planning read' using errcode='XX000';
  exception when insufficient_privilege then null; end;
  begin
    perform public.admin_prepare_tournament_matches_for_club(c,t1);
    raise exception 'Unauthorized preparation' using errcode='XX000';
  exception when insufficient_privilege then null; end;
  begin
    perform public.admin_save_tournament_planning_for_club(c,t1,p1);
    raise exception 'Unauthorized save' using errcode='XX000';
  exception when insufficient_privilege then null; end;
  begin
    perform public.admin_update_tournament_series_colors_for_club(c,t1,'[]'::jsonb);
    raise exception 'Unauthorized color update' using errcode='XX000';
  exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000001',true);
  perform public.admin_save_tournament_planning_for_club(c,t1,p1);
  begin
    perform public.admin_save_tournament_planning_for_club(c,t2,p2);
    raise exception 'Overlapping court accepted' using errcode='XX000';
  exception when raise_exception then
    if sqlerrm<>'Tournament planning conflicts with another tournament' then raise; end if;
  end;
  select jsonb_build_object('planning',jsonb_agg(value||jsonb_build_object('resource_id',r2))) into p2 from jsonb_array_elements(p2->'planning');
  perform public.admin_save_tournament_planning_for_club(c,t2,p2);
  w:=public.admin_get_tournament_planning_workspace_for_club(c,t2);
  if exists(select 1 from jsonb_array_elements(w->'slots') x join jsonb_array_elements(p1->'planning') y on x->>'resource_id'=y->>'resource_id' and x->>'date'=y->>'play_date' and (x->>'starts_at')::time<(y->>'ends_at')::time and (x->>'ends_at')::time>(y->>'starts_at')::time) then raise exception 'Occupied court still offered'; end if;
  insert into public.tournament_external_player_identities(first_name,last_name,first_name_normalized,last_name_normalized) values('Fixture','Shared','fixture','shared') returning id into shared_identity;
  update public.tournament_team_players set external_identity_id=shared_identity where team_id in (
    (select team_a_id from public.tournament_matches where id=(p1->'planning'->0->>'match_id')::uuid),
    (select team_a_id from public.tournament_matches where id=(p2->'planning'->0->>'match_id')::uuid)
  );
  w:=public.admin_get_tournament_planning_workspace_for_club(c,t2);
  if not exists (
    select 1 from jsonb_array_elements(w->'player_identities') identity
    where identity->'keys' ? ('external:'||shared_identity::text)
  ) then raise exception 'Operational workspace is missing the shared player identity'; end if;
  begin
    perform public.admin_save_tournament_planning_for_club(c,t2,p2);
    raise exception 'Overlapping shared player accepted' using errcode='XX000';
  exception when raise_exception then
    if sqlerrm<>'Tournament planning conflicts with another tournament' then raise; end if;
  end;
  if (select count(*) from public.tournament_match_planning where tournament_id=t2)<>3 then raise exception 'Rejected save changed prior planning'; end if;

  select id into t2_series from public.tournament_series where tournament_id=t2;
  deadline_payload:=jsonb_build_array(jsonb_build_object('id',t2_series,'previous',null,'pool_ends_on_override','2027-02-01'));
  begin
    perform public.admin_update_tournament_series_pool_deadlines(t2,deadline_payload,c);
    raise exception 'Deadline invalidated saved planning' using errcode='XX000';
  exception when raise_exception then
    if sqlerrm<>'Tournament pool deadlines invalidate saved planning' then raise; end if;
  end;
  perform set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000004',true);
  begin
    perform public.admin_update_tournament_series_pool_deadlines(t2,deadline_payload,c);
    raise exception 'Player could edit deadlines' using errcode='XX000';
  exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000001',true);
  -- Unlock only the selected unpublished planning, with an exact confirmation.
  select jsonb_agg(jsonb_build_object('match_id',p.match_id,'slot_id',concat(p.resource_id,'|',p.play_date,'|',p.starts_at,'|',p.ends_at))) into unlock_expected
  from public.tournament_match_planning p where p.tournament_id=t2;
  select array_agg(id order by id) into unlock_pool_ids from public.tournament_pools where tournament_id=t2;
  select array_agg(id order by id) into unlock_match_ids from public.tournament_matches where tournament_id=t2;
  select count(*) into unlock_slot_count from public.tournament_team_availability_slots where tournament_id=t2;
  if has_function_privilege('anon','public.admin_unlock_tournament_planning(uuid,jsonb,uuid)','execute')
    or not has_function_privilege('authenticated','public.admin_unlock_tournament_planning(uuid,jsonb,uuid)','execute')
  then raise exception 'Unexpected unlock privileges'; end if;
  begin
    perform public.admin_unlock_tournament_planning(t2,'[]'::jsonb,c);
    raise exception 'Stale planning could be unlocked' using errcode='XX000';
  exception when raise_exception then
    if sqlerrm<>'Tournament planning changed before unlock' then raise; end if;
  end;
  begin
    perform public.admin_unlock_tournament_planning(t1,'[]'::jsonb,c);
    raise exception 'Planning with linked event could be unlocked' using errcode='XX000';
  exception when raise_exception then
    if sqlerrm<>'Tournament planning has published or played matches' then raise; end if;
  end;
  update public.tournaments set status='planning_published' where id=t2;
  begin
    perform public.admin_unlock_tournament_planning(t2,unlock_expected,c);
    raise exception 'Published planning could be unlocked' using errcode='XX000';
  exception when raise_exception then
    if sqlerrm<>'Tournament planning cannot be unlocked at this stage' then raise; end if;
  end;
  update public.tournaments set status='planning_generated' where id=t2;
  perform set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000004',true);
  begin
    perform public.admin_unlock_tournament_planning(t2,unlock_expected,c);
    raise exception 'Player could unlock planning' using errcode='XX000';
  exception when insufficient_privilege then null; end;
  insert into public.club_role_permissions(role_id,permission_key)
  values ('10000000-0000-0000-0000-000000000002','tournaments.manage') on conflict do nothing;
  perform set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000002',true);
  if public.admin_unlock_tournament_planning(t2,unlock_expected)<>3 then raise exception 'Local unlock returned an unexpected count'; end if;
  if (select status from public.tournaments where id=t2)<>'pools_validated'
    or exists(select 1 from public.tournament_match_planning where tournament_id=t2)
    or exists(select 1 from public.tournament_matches where tournament_id=t2 and status<>'to_schedule')
    or (select array_agg(id order by id) from public.tournament_pools where tournament_id=t2) is distinct from unlock_pool_ids
    or (select array_agg(id order by id) from public.tournament_matches where tournament_id=t2) is distinct from unlock_match_ids
    or (select count(*) from public.tournament_team_availability_slots where tournament_id=t2)<>unlock_slot_count
    or (select count(*) from public.tournament_match_planning where tournament_id=t1)<>3
  then raise exception 'Unlock did not preserve validated tournament data'; end if;
  if not exists(select 1 from public.tournament_audit_log where tournament_id=t2 and action='planning_unlocked' and jsonb_array_length(payload->'previous_planning')=3 and created_by=auth.uid())
  then raise exception 'Previous planning missing from audit'; end if;
  -- The local administrator can return to team editing, and re-generate with the same match IDs.
  perform set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000001',true);
  update public.tournament_team_players set external_identity_id=null where tournament_id=t2 and external_identity_id=shared_identity;
  if public.admin_prepare_tournament_matches_for_club(c,t2)<>3 then raise exception 'Match preparation changed after unlock'; end if;
  perform public.admin_save_tournament_planning_for_club(c,t2,p2);
  if public.admin_unlock_tournament_planning(t2,unlock_expected,c)<>3 then raise exception 'Scoped unlock failed'; end if;
  -- The local administrator can shorten a series without changing registration dates.
  perform set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000002',true);
  perform public.admin_update_tournament_series_pool_deadlines(t2,deadline_payload);
  w:=public.admin_get_tournament_planning_workspace(t2);
  if w->'series'->0->>'pool_ends_on_override' is distinct from '2027-02-01'
    or exists(select 1 from jsonb_array_elements(w->'slots') v where (v->>'date')::date>'2027-02-01')
    or (select pool_ends_on from public.tournaments where id=t2)<>'2027-02-28'
  then raise exception 'Shorter deadline not projected'; end if;
  begin
    perform public.admin_save_tournament_planning(t2,p2);
    raise exception 'Late pool placement accepted' using errcode='XX000';
  exception when invalid_parameter_value then
    if sqlerrm<>'Tournament planning exceeds series pool deadline' then raise; end if;
  end;
  perform set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000001',true);
  perform public.admin_update_tournament_series_pool_deadlines(t2,jsonb_build_array(jsonb_build_object(
    'id',t2_series,'previous','2027-02-01','pool_ends_on_override','2027-03-01')),c);
  w:=public.admin_get_tournament_planning_workspace_for_club(c,t2);
  if not exists(select 1 from jsonb_array_elements(w->'slots') v where v->>'date'='2027-03-01')
  then raise exception 'Extended declared slot missing'; end if;
  select jsonb_build_object('planning',jsonb_agg(case when ord=3 then value||jsonb_build_object(
    'play_date','2027-03-01','starts_at','18:00','ends_at','19:00') else value end order by ord))
    into extended_plan from jsonb_array_elements(p2->'planning') with ordinality as x(value,ord);
  perform public.admin_save_tournament_planning_for_club(c,t2,extended_plan);
  if not exists(select 1 from public.tournament_match_planning where tournament_id=t2 and play_date='2027-03-01')
  then raise exception 'Extended pool placement missing'; end if;
  begin
    insert into public.tournament_final_planning_nodes(tournament_id,series_id,resource_id,play_date,starts_at,ends_at)
      values(t2,t2_series,r2,'2027-03-01','18:00','19:00');
    raise exception 'Final before pool deadline accepted' using errcode='XX000';
  exception when invalid_parameter_value then
    if sqlerrm<>'Tournament planning exceeds series pool deadline' then raise; end if;
  end;
  if (select pool_ends_on from public.tournaments where id=t2)<>'2027-02-28'
    or (select count(*) from public.tournament_team_availability_slots where tournament_id=t2)<>unlock_slot_count
  then raise exception 'Registration data modified'; end if;
  if has_function_privilege('anon','public.admin_update_tournament_series_pool_deadlines(uuid,jsonb,uuid)','execute')
    or not has_function_privilege('authenticated','public.admin_update_tournament_series_pool_deadlines(uuid,jsonb,uuid)','execute')
  then raise exception 'Unexpected deadline privileges'; end if;

end $check$;
rollback;

