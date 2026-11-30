-- Ephemeral PostgreSQL only. All fictitious records are rolled back.
begin;
select set_config('request.jwt.claim.sub', '20000000-0000-0000-0000-000000000001', true);
select set_config('request.jwt.claim.role', 'service_role', true);
set local role service_role;
select public.issue_platform_admin_lease('20000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000002', 300);
reset role;
select set_config('request.jwt.claim.role', 'authenticated', true);
set local role authenticated;
do $check$
declare
  c uuid := '00000000-0000-0000-0000-000000000002';
  s uuid := '70000000-0000-0000-0000-000000000002';
  r uuid := '71000000-0000-0000-0000-000000000002';
  t uuid;
  opts jsonb;
  draft jsonb;
  cfg jsonb;
  detail jsonb;
begin
  opts := public.platform_admin_get_tournament_options(c);
  if jsonb_array_length(opts->'seasons') <> 1 or opts->'seasons'->0->>'id' is distinct from s::text
    or jsonb_array_length(opts->'resources') <> 1 or opts->'resources'->0->>'id' is distinct from r::text then
    raise exception 'Incorrect club options';
  end if;
  draft := jsonb_build_object('season_id',s,'name','CI dated slots tournament',
    'pool_starts_on','2027-02-01','pool_ends_on','2027-02-28',
    'finals_starts_on','2027-03-01','finals_ends_on','2027-03-07',
    'registration_opens_at',now()+interval '1 day',
    'registration_closes_at',now()+interval '2 days','registration_fee_cents',1500);
  begin
    perform public.platform_admin_create_tournament(c,draft || '{"season_id":"70000000-0000-0000-0000-000000000001"}'::jsonb);
    raise exception 'Foreign season accepted';
  exception when invalid_parameter_value then null;
  end;
  t := public.platform_admin_create_tournament(c,draft);
  detail := public.platform_admin_get_tournament(c,t);
  if detail->>'id' is distinct from t::text or detail->>'registration_fee_cents' is distinct from '1500' then
    raise exception 'Created tournament details incorrect';
  end if;
  if jsonb_array_length(public.platform_admin_list_tournaments(c)) <> 1 then
    raise exception 'Unexpected tournament list';
  end if;
  perform public.platform_admin_update_tournament(c,t,draft || '{"name":"CI renamed tournament"}'::jsonb);
  cfg := jsonb_build_object('resource_ids',jsonb_build_array(r),
    'series',jsonb_build_array(jsonb_build_object('name','CI series','capacity',8,'enabled',true)),
    'play_windows',jsonb_build_array(jsonb_build_object('weekday',1,'opens_at','18:00','closes_at','20:00')));
  begin
    perform public.platform_admin_save_tournament_configuration(c,t,cfg || '{"resource_ids":["71000000-0000-0000-0000-000000000001"]}'::jsonb);
    raise exception 'Foreign resource accepted';
  exception when invalid_parameter_value then null;
  end;
  perform public.platform_admin_save_tournament_configuration(c,t,cfg);
  -- Lower the fictitious minima to fit the narrow test calendar.
  perform public.platform_admin_update_tournament(c,t,draft ||
    '{"minimum_availability_slots":1,"minimum_weekend_availability_slots":0,"minimum_finals_availability_slots":1}'::jsonb);
  detail := public.platform_admin_get_tournament(c,t);
  cfg := jsonb_set(cfg,'{series,0,id}',detail->'series'->0->'id');
  if detail->>'slot_mode' is distinct from 'type' then
    raise exception 'Legacy mode changed';
  end if;
  perform public.platform_admin_save_tournament_configuration(c,t,cfg ||
    '{"slot_mode":"global","slot_exclusions":[{"phase":"pools","play_date":"2027-02-01","starts_at":"18:00"}]}'::jsonb);
  detail := public.platform_admin_get_tournament(c,t);
  if detail->>'slot_mode' is distinct from 'global' or jsonb_array_length(detail->'slot_exclusions') <> 1 then
    raise exception 'Global settings not persisted';
  end if;
  if exists (select 1 from public.tournament_generated_slots(t) g where g.play_date='2027-02-01' and g.starts_at='18:00') then
    raise exception 'Excluded slot still generated';
  end if;
  if not exists (select 1 from public.tournament_generated_slots(t) g where g.play_date='2027-02-08' and g.starts_at='18:00') then
    raise exception 'Other week accidentally excluded';
  end if;
  begin
    perform public.platform_admin_save_tournament_configuration(c,t,cfg ||
      '{"slot_mode":"global","slot_exclusions":[{"phase":"pools","play_date":"2027-02-02","starts_at":"18:00"}]}'::jsonb);
    raise exception 'Invalid exclusion accepted' using errcode='XX000';
  exception when invalid_parameter_value then null;
  end;
  if public.platform_admin_get_tournament(c,t)->>'slot_mode' is distinct from 'global' then
    raise exception 'Failed update changed the configuration';
  end if;
  perform public.platform_admin_save_tournament_configuration(c,t,cfg ||
    '{"slot_mode":"type","slot_exclusions":[]}'::jsonb);
  if not exists (select 1 from public.tournament_generated_slots(t) g where g.play_date='2027-02-01' and g.starts_at='18:00') then
    raise exception 'Returning to weekly mode did not restore slot';
  end if;
  -- A team cannot register on an excluded date, and an existing selection
  -- cannot be removed by editing the calendar.
  perform public.platform_admin_save_tournament_configuration(c,t,cfg ||
    '{"slot_mode":"global","slot_exclusions":[{"phase":"pools","play_date":"2027-02-01","starts_at":"18:00"}]}'::jsonb);
  declare
    team_payload jsonb := jsonb_build_object(
      'series_id',cfg->'series'->0->>'id','status','accepted',
      'players','[{"role":"front","first_name":"CI","last_name":"Avant","club_name":"External A","email":"dated-front@example.test","phone":"0600000001"},{"role":"back","first_name":"CI","last_name":"Arriere","club_name":"External B","email":"dated-back@example.test","phone":"0600000002"}]'::jsonb,
      'availability_slots','[{"date":"2027-02-01","starts_at":"18:00","ends_at":"19:00"},{"date":"2027-03-01","starts_at":"18:00","ends_at":"19:00"}]'::jsonb);
    saved_team jsonb;
  begin
    begin
      perform public.admin_save_tournament_team_v5_for_club(c,t,null,team_payload);
      raise exception 'Excluded slot accepted for registration' using errcode='XX000';
    exception when invalid_parameter_value then null;
    end;
    team_payload := jsonb_set(team_payload,'{availability_slots,0,date}','"2027-02-08"'::jsonb);
    saved_team := public.admin_save_tournament_team_v5_for_club(c,t,null,team_payload);
    if saved_team->>'team_id' is null then raise exception 'Valid team not saved'; end if;
    begin
      perform public.platform_admin_save_tournament_configuration(c,t,cfg ||
        '{"slot_mode":"global","slot_exclusions":[{"phase":"pools","play_date":"2027-02-08","starts_at":"18:00"}]}'::jsonb);
      raise exception 'Existing team availability lost' using errcode='XX000';
    exception when raise_exception then null;
    end;
    if not exists (select 1 from public.tournament_generated_slots(t) g where g.play_date='2027-02-08' and g.starts_at='18:00') then
      raise exception 'Rejected update failed to restore availability';
    end if;
  end;
  perform set_config('ci.dated_tournament',t::text,true);
  perform set_config('ci.dated_configuration',cfg::text,true);
end $check$;
reset role;
-- Simulate a scheduled match whose start is not identical to the excluded slot.
insert into public.tournament_matches(id,tournament_id,phase)
values('99000000-0000-0000-0000-000000000001',current_setting('ci.dated_tournament')::uuid,'pools');
insert into public.tournament_match_planning(match_id,tournament_id,resource_id,play_date,starts_at,ends_at)
values('99000000-0000-0000-0000-000000000001',current_setting('ci.dated_tournament')::uuid,
'71000000-0000-0000-0000-000000000002','2027-02-15','18:30','19:30');
set local role authenticated;
do $check$
declare
  c uuid := '00000000-0000-0000-0000-000000000002';
  t uuid := current_setting('ci.dated_tournament')::uuid;
  cfg jsonb := current_setting('ci.dated_configuration')::jsonb;
begin
  begin
    perform public.platform_admin_save_tournament_configuration(c,t,cfg ||
      '{"slot_mode":"global","slot_exclusions":[{"phase":"pools","play_date":"2027-02-15","starts_at":"18:00"}]}'::jsonb);
    raise exception 'Overlapping scheduled match not protected' using errcode='XX000';
  exception when raise_exception then
    if sqlerrm not like '%partie programmée%' then raise; end if;
  end;
  begin
    perform pilotoki_private.save_tournament_slot_exclusions(t,'{"slot_mode":"type"}');
    raise exception 'Private writer accessible to authenticated user' using errcode='XX000';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.platform_admin_save_tournament_configuration('00000000-0000-0000-0000-000000000001',t,cfg ||
      '{"slot_mode":"type"}'::jsonb);
    raise exception 'Cross-club configuration accepted' using errcode='XX000';
  exception when insufficient_privilege or no_data_found then null;
  end;
end $check$;
rollback;
