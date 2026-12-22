\set ON_ERROR_STOP on
-- Runs after shared-onboarding-permission-gate.sql, in the disposable database.
-- The two boolean RPCs below are exercised with real data; the larger RPCs
-- are minimal contract doubles to exercise the exact signature/body patch.
-- They do NOT simulate the full planning or registration engines.
create table public.tournaments(
 id uuid primary key, club_id uuid not null references public.clubs(id),
 status text not null, registration_opens_at timestamptz, registration_closes_at timestamptz
);
create function public.can_administer_club(target_club_id uuid, required_permission text)
returns boolean language sql stable as $$
 select public.has_club_permission(target_club_id,required_permission)
$$;
create function pilotoki_private.has_active_platform_lease(actor uuid,target_club_id uuid)
returns boolean language sql stable as $$
 select false
$$;
create function public.admin_get_tournament_planning_workspace(target_tournament_id uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
begin
  if auth.uid() is null then raise exception 'Original authorization' using errcode='42501'; end if;
  return '{"original":true}'::jsonb;
end;
$$;
revoke all on function public.admin_get_tournament_planning_workspace(uuid) from public,anon;
grant execute on function public.admin_get_tournament_planning_workspace(uuid) to authenticated;
create function public.admin_get_tournament_planning_workspace_for_club(target_club_id uuid,target_tournament_id uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
begin
  if auth.uid() is null then raise exception 'Original authorization' using errcode='42501'; end if;
  return '{"original":true}'::jsonb;
end;
$$;
revoke all on function public.admin_get_tournament_planning_workspace_for_club(uuid,uuid) from public,anon;
grant execute on function public.admin_get_tournament_planning_workspace_for_club(uuid,uuid) to authenticated;
create function public.admin_save_tournament_planning(target_tournament_id uuid,payload jsonb) returns void
language plpgsql security definer set search_path='' as $$
begin
  if auth.uid() is null then raise exception 'Original authorization' using errcode='42501'; end if;
  return;
end;
$$;
revoke all on function public.admin_save_tournament_planning(uuid,jsonb) from public,anon;
grant execute on function public.admin_save_tournament_planning(uuid,jsonb) to authenticated;
create function public.admin_save_tournament_planning_for_club(target_club_id uuid,target_tournament_id uuid,payload jsonb) returns void
language plpgsql security definer set search_path='' as $$
begin
  if auth.uid() is null then raise exception 'Original authorization' using errcode='42501'; end if;
  return;
end;
$$;
revoke all on function public.admin_save_tournament_planning_for_club(uuid,uuid,jsonb) from public,anon;
grant execute on function public.admin_save_tournament_planning_for_club(uuid,uuid,jsonb) to authenticated;
create function public.admin_publish_tournament_planning(target_tournament_id uuid) returns integer
language plpgsql security definer set search_path='' as $$
begin
  if auth.uid() is null then raise exception 'Original authorization' using errcode='42501'; end if;
  return 7;
end;
$$;
revoke all on function public.admin_publish_tournament_planning(uuid) from public,anon;
grant execute on function public.admin_publish_tournament_planning(uuid) to authenticated;
create function public.admin_publish_tournament_planning_priority(target_tournament_id uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
begin
  if auth.uid() is null then raise exception 'Original authorization' using errcode='42501'; end if;
  return '{"original":true}'::jsonb;
end;
$$;
revoke all on function public.admin_publish_tournament_planning_priority(uuid) from public,anon;
grant execute on function public.admin_publish_tournament_planning_priority(uuid) to authenticated;
create function public.admin_unpublish_tournament_planning(target_tournament_id uuid) returns integer
language plpgsql security definer set search_path='' as $$
begin
  if auth.uid() is null then raise exception 'Original authorization' using errcode='42501'; end if;
  return 7;
end;
$$;
revoke all on function public.admin_unpublish_tournament_planning(uuid) from public,anon;
grant execute on function public.admin_unpublish_tournament_planning(uuid) to authenticated;
create function public.admin_get_tournament_final_full_planning_workspace(target_tournament_id uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
begin
  if auth.uid() is null then raise exception 'Original authorization' using errcode='42501'; end if;
  return '{"original":true}'::jsonb;
end;
$$;
revoke all on function public.admin_get_tournament_final_full_planning_workspace(uuid) from public,anon;
grant execute on function public.admin_get_tournament_final_full_planning_workspace(uuid) to authenticated;
create function public.admin_get_tournament_final_planning_workspace(target_tournament_id uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
begin
  if auth.uid() is null then raise exception 'Original authorization' using errcode='42501'; end if;
  return '{"original":true}'::jsonb;
end;
$$;
revoke all on function public.admin_get_tournament_final_planning_workspace(uuid) from public,anon;
grant execute on function public.admin_get_tournament_final_planning_workspace(uuid) to authenticated;
create function public.admin_prepare_tournament_final_planning_grid(target_tournament_id uuid) returns integer
language plpgsql security definer set search_path='' as $$
begin
  if auth.uid() is null then raise exception 'Original authorization' using errcode='42501'; end if;
  return 7;
end;
$$;
revoke all on function public.admin_prepare_tournament_final_planning_grid(uuid) from public,anon;
grant execute on function public.admin_prepare_tournament_final_planning_grid(uuid) to authenticated;
create function public.admin_save_tournament_final_full_planning(target_tournament_id uuid,payload jsonb) returns integer
language plpgsql security definer set search_path='' as $$
begin
  if auth.uid() is null then raise exception 'Original authorization' using errcode='42501'; end if;
  return 7;
end;
$$;
revoke all on function public.admin_save_tournament_final_full_planning(uuid,jsonb) from public,anon;
grant execute on function public.admin_save_tournament_final_full_planning(uuid,jsonb) to authenticated;
create function public.admin_save_tournament_final_planning(target_tournament_id uuid,payload jsonb) returns integer
language plpgsql security definer set search_path='' as $$
begin
  if auth.uid() is null then raise exception 'Original authorization' using errcode='42501'; end if;
  return 7;
end;
$$;
revoke all on function public.admin_save_tournament_final_planning(uuid,jsonb) from public,anon;
grant execute on function public.admin_save_tournament_final_planning(uuid,jsonb) to authenticated;
create function public.save_my_tournament_registration(target_tournament_id uuid,payload jsonb) returns uuid
language plpgsql security definer set search_path='' as $$
begin
  if auth.uid() is null then raise exception 'Original authorization' using errcode='42501'; end if;
  return target_tournament_id;
end;
$$;
revoke all on function public.save_my_tournament_registration(uuid,jsonb) from public,anon;
grant execute on function public.save_my_tournament_registration(uuid,jsonb) to authenticated;
create function public.save_my_tournament_registration_v2(target_tournament_id uuid,payload jsonb) returns uuid
language plpgsql security definer set search_path='' as $$
begin
  if auth.uid() is null then raise exception 'Original authorization' using errcode='42501'; end if;
  return target_tournament_id;
end;
$$;
revoke all on function public.save_my_tournament_registration_v2(uuid,jsonb) from public,anon;
grant execute on function public.save_my_tournament_registration_v2(uuid,jsonb) to authenticated;
create function public.save_my_tournament_registration_v3(target_tournament_id uuid,payload jsonb) returns uuid
language plpgsql security definer set search_path='' as $$
begin
  if auth.uid() is null then raise exception 'Original authorization' using errcode='42501'; end if;
  return target_tournament_id;
end;
$$;
revoke all on function public.save_my_tournament_registration_v3(uuid,jsonb) from public,anon;
grant execute on function public.save_my_tournament_registration_v3(uuid,jsonb) to authenticated;
create function public.save_my_tournament_registration_v4(target_tournament_id uuid,payload jsonb) returns uuid
language plpgsql security definer set search_path='' as $$
begin
  if auth.uid() is null then raise exception 'Original authorization' using errcode='42501'; end if;
  return target_tournament_id;
end;
$$;
revoke all on function public.save_my_tournament_registration_v4(uuid,jsonb) from public,anon;
grant execute on function public.save_my_tournament_registration_v4(uuid,jsonb) to authenticated;
create function public.save_my_tournament_registration_v5(target_tournament_id uuid,payload jsonb) returns uuid
language plpgsql security definer set search_path='' as $$
begin
  if auth.uid() is null then raise exception 'Original authorization' using errcode='42501'; end if;
  return target_tournament_id;
end;
$$;
revoke all on function public.save_my_tournament_registration_v5(uuid,jsonb) from public,anon;
grant execute on function public.save_my_tournament_registration_v5(uuid,jsonb) to authenticated;
create function public.admin_set_tournament_registration_access(target_tournament_id uuid,access_mode text,access_code text,public_at timestamptz) returns void
language plpgsql security definer set search_path='' as $$
begin
  if auth.uid() is null then raise exception 'Original authorization' using errcode='42501'; end if;
  return;
end;
$$;
revoke all on function public.admin_set_tournament_registration_access(uuid,text,text,timestamptz) from public,anon;
grant execute on function public.admin_set_tournament_registration_access(uuid,text,text,timestamptz) to authenticated;
-- Match the existing ACLs for the two central predicates.
create function public.tournament_registration_is_open(target_tournament_id uuid)
returns boolean language sql stable security definer as $$select false$$;
revoke all on function public.tournament_registration_is_open(uuid) from public,anon,authenticated;
grant execute on function public.tournament_registration_is_open(uuid) to service_role;
create function public.can_manage_tournament_planning_for_club(target_club_id uuid)
returns boolean language sql stable security definer as $$select false$$;
revoke all on function public.can_manage_tournament_planning_for_club(uuid) from public,anon;
grant execute on function public.can_manage_tournament_planning_for_club(uuid) to authenticated;
create table public.tournament_matches(id uuid primary key, tournament_id uuid references public.tournaments(id));
create table public.fixture_player_reports(id uuid primary key,tournament_id uuid references public.tournaments(id),status text);
create function public.tournament_match_reschedule_latest_play_date(uuid) returns date
language sql stable as $stub$select current_date$stub$;
create function public.submit_my_tournament_match_result(target_match_id uuid, score_payload jsonb) returns jsonb
language plpgsql security definer set search_path='' as $double$
declare
  target_match record;
  target_tournament record;
begin
  if auth.uid() is null then raise exception 'Original authorization' using errcode='42501'; end if;
  select m.* into target_match from public.tournament_matches m where m.id=target_match_id;
  select t.* into target_tournament from public.tournaments t where t.id=target_match.tournament_id;
  if target_tournament.status not in ('planning_published', 'in_progress') then
    raise exception 'Original sporting validation' using errcode='22023';
  end if;
  return '{"original":true}'::jsonb;
end
$double$;
revoke all on function public.submit_my_tournament_match_result(uuid,jsonb) from public,anon;
grant execute on function public.submit_my_tournament_match_result(uuid,jsonb) to authenticated;
create function public.create_my_tournament_reschedule_request(target_match_id uuid, requester_team_id uuid, proposal jsonb) returns jsonb
language plpgsql security definer set search_path='' as $double$
declare
  options jsonb;
begin
  if auth.uid() is null then raise exception 'Original authorization' using errcode='42501'; end if;

  options := public.get_my_tournament_reschedule_options(
    target_match_id, requester_team_id);
  return '{"original":true}'::jsonb;
end
$double$;
revoke all on function public.create_my_tournament_reschedule_request(uuid,uuid,jsonb) from public,anon;
grant execute on function public.create_my_tournament_reschedule_request(uuid,uuid,jsonb) to authenticated;
create function public.decide_my_tournament_reschedule_request(target_request_id uuid, acting_team_id uuid, target_decision text) returns jsonb
language plpgsql security definer set search_path='' as $double$
declare
  request record;
begin
  if auth.uid() is null then raise exception 'Original authorization' using errcode='42501'; end if;
  select r.* into request from public.fixture_player_reports r where r.id=target_request_id;
  if request.status <> 'pending' then
    raise exception 'Original sporting validation' using errcode='22023';
  end if;
  return '{"original":true}'::jsonb;
end
$double$;
revoke all on function public.decide_my_tournament_reschedule_request(uuid,uuid,text) from public,anon;
grant execute on function public.decide_my_tournament_reschedule_request(uuid,uuid,text) to authenticated;
create function public.get_my_tournament_reschedule_options(target_match_id uuid, requester_team_id uuid) returns jsonb
language plpgsql security definer set search_path='' as $double$
declare
  selected_match record;
  latest_play_date date;
begin
  if auth.uid() is null then raise exception 'Original authorization' using errcode='42501'; end if;
  select m.* into selected_match from public.tournament_matches m where m.id=target_match_id;
  latest_play_date := public.tournament_match_reschedule_latest_play_date(target_match_id);
  return '{"original":true}'::jsonb;
end
$double$;
revoke all on function public.get_my_tournament_reschedule_options(uuid,uuid) from public,anon;
grant execute on function public.get_my_tournament_reschedule_options(uuid,uuid) to authenticated;
create function public.update_my_tournament_finals_availability(target_tournament_id uuid, selected_slots jsonb) returns jsonb
language plpgsql security definer set search_path='' as $double$
declare
  linked_team_id uuid;
begin
  if auth.uid() is null then raise exception 'Original authorization' using errcode='42501'; end if;

  select team.id into linked_team_id
  from (select gen_random_uuid() id) team;
  return '{"original":true}'::jsonb;
end
$double$;
revoke all on function public.update_my_tournament_finals_availability(uuid,jsonb) from public,anon;
grant execute on function public.update_my_tournament_finals_availability(uuid,jsonb) to authenticated;
create function public.update_my_tournament_team_finals_availability(target_tournament_id uuid, target_team_id uuid, selected_slots jsonb) returns jsonb
language plpgsql security definer set search_path='' as $double$
declare
  linked_team_id uuid;
begin
  if auth.uid() is null then raise exception 'Original authorization' using errcode='42501'; end if;

  select team.id into linked_team_id
  from (select gen_random_uuid() id) team;
  return '{"original":true}'::jsonb;
end
$double$;
revoke all on function public.update_my_tournament_team_finals_availability(uuid,uuid,jsonb) from public,anon;
grant execute on function public.update_my_tournament_team_finals_availability(uuid,uuid,jsonb) to authenticated;
-- Reduced catalog fixtures; preserve status and row visibility, and
-- execute the exact production JSON anchor with the real gate.
create function public.list_public_tournaments() returns jsonb
language sql security definer set search_path='' as $catalog$
  select coalesce(jsonb_agg(jsonb_build_object('id',tournament.id,
          'status', tournament.status,
          'name','Fixture')),'[]'::jsonb)
  from public.tournaments tournament
$catalog$;
create function public.list_public_tournaments_for_club(target_slug text) returns jsonb
language sql security definer set search_path='' as $catalog$
  select coalesce(jsonb_agg(jsonb_build_object('id',tournament.id,
          'status', tournament.status,
          'name','Fixture')),'[]'::jsonb)
  from public.tournaments tournament join public.clubs c on c.id=tournament.club_id
  where c.slug=target_slug
$catalog$;
grant execute on function public.list_public_tournaments(),public.list_public_tournaments_for_club(text) to anon,authenticated;
\ir ../../supabase/onboarding/05_business_shared_tournament_gate.draft.sql
-- Idempotence: applying it again must not duplicate guards.
\ir ../../supabase/onboarding/05_business_shared_tournament_gate.draft.sql
do $$
declare
  cid uuid := (select id from public.clubs where slug='new-club');
  tid uuid := gen_random_uuid();
  legacy_tid uuid := gen_random_uuid();
  legacy uuid := '00000000-0000-0000-0000-000000000001';
  original jsonb := (select modules from pilotoki_private.club_module_profiles where club_id=cid);
  item record;
  statement text;
begin
  insert into public.tournaments values
    (tid,cid,'registrations_open',now()-interval '1 hour',now()+interval '1 hour'),
    (legacy_tid,legacy,'registrations_open',now()-interval '1 hour',now()+interval '1 hour');
  perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000012',true);
  if has_function_privilege('authenticated','public.tournament_registration_is_open(uuid)','execute')
    or has_function_privilege('anon','public.can_manage_tournament_planning_for_club(uuid)','execute') then
    raise exception 'Central predicate ACL changed';
  end if;
  update pilotoki_private.club_module_profiles set modules=original||'{"tournaments":true,"registrations":false,"tournamentPlanning":false}' where club_id=cid;
  if public.tournament_registration_is_open(tid) or public.can_manage_tournament_planning_for_club(cid) then
    raise exception 'Disabled central predicate allowed'; end if;
  if not public.tournament_registration_is_open(legacy_tid) or not public.has_club_permission(cid,'tournaments.manage') then
    raise exception 'Legacy registration or parent tournament capability broken'; end if;
  for item in select * from (values
    ('admin_get_tournament_planning_workspace','uuid','tournamentPlanning'),
    ('admin_get_tournament_planning_workspace_for_club','uuid,uuid','tournamentPlanning'),
    ('admin_save_tournament_planning','uuid,jsonb','tournamentPlanning'),
    ('admin_save_tournament_planning_for_club','uuid,uuid,jsonb','tournamentPlanning'),
    ('admin_publish_tournament_planning','uuid','tournamentPlanning'),
    ('admin_publish_tournament_planning_priority','uuid','tournamentPlanning'),
    ('admin_unpublish_tournament_planning','uuid','tournamentPlanning'),
    ('admin_get_tournament_final_full_planning_workspace','uuid','tournamentPlanning'),
    ('admin_get_tournament_final_planning_workspace','uuid','tournamentPlanning'),
    ('admin_prepare_tournament_final_planning_grid','uuid','tournamentPlanning'),
    ('admin_save_tournament_final_full_planning','uuid,jsonb','tournamentPlanning'),
    ('admin_save_tournament_final_planning','uuid,jsonb','tournamentPlanning'),
    ('save_my_tournament_registration','uuid,jsonb','registrations'),
    ('save_my_tournament_registration_v2','uuid,jsonb','registrations'),
    ('save_my_tournament_registration_v3','uuid,jsonb','registrations'),
    ('save_my_tournament_registration_v4','uuid,jsonb','registrations'),
    ('save_my_tournament_registration_v5','uuid,jsonb','registrations'),
    ('admin_set_tournament_registration_access','uuid,text,text,timestamptz','registrations')
  ) v(name,args,module_key) loop
    statement:=case item.args
      when 'uuid,uuid' then format('select public.%I(%L::uuid,%L::uuid)',item.name,cid,tid)
      when 'uuid,uuid,jsonb' then format('select public.%I(%L::uuid,%L::uuid, %L::jsonb)',item.name,cid,tid,'{}')
      when 'uuid,jsonb' then format('select public.%I(%L::uuid,%L::jsonb)',item.name,tid,'{}')
      when 'uuid,text,text,timestamptz' then format('select public.%I(%L::uuid,%L,null,null)',item.name,tid,'free')
      else format('select public.%I(%L::uuid)',item.name,tid) end;
    begin
      execute statement;
      raise exception 'Disabled RPC allowed: %',item.name;
    exception when insufficient_privilege then null; end;
  end loop;
  update pilotoki_private.club_module_profiles set modules=original||'{"tournaments":true,"registrations":true,"tournamentPlanning":false}' where club_id=cid;
  if not public.tournament_registration_is_open(tid) or public.can_manage_tournament_planning_for_club(cid)
    or public.save_my_tournament_registration_v5(tid,'{}')<>tid then raise exception 'Independent registrations failed'; end if;
  update pilotoki_private.club_module_profiles set modules=original||'{"tournaments":true,"registrations":false,"tournamentPlanning":true}' where club_id=cid;
  if public.tournament_registration_is_open(tid) or not public.can_manage_tournament_planning_for_club(cid)
    or public.admin_publish_tournament_planning(tid)<>7 then raise exception 'Independent planning failed'; end if;
  update pilotoki_private.club_module_profiles set modules=original||'{"tournaments":false,"registrations":true,"tournamentPlanning":true}' where club_id=cid;
  if public.tournament_registration_is_open(tid) or public.can_manage_tournament_planning_for_club(cid) then
    raise exception 'Child modules bypassed disabled parent'; end if;
  update pilotoki_private.club_module_profiles set modules=original where club_id=cid;
  perform set_config('request.jwt.claim.sub','',true);
  if public.can_manage_tournament_planning_for_club(cid) then raise exception 'Unauthenticated planning allowed'; end if;
  begin
    perform public.admin_publish_tournament_planning(legacy_tid);
    raise exception 'Original authentication was bypassed';
  exception when insufficient_privilege then null; end;
end $$;

-- Exercise all six executable player guards, including historical-club
-- compatibility. The original sporting engines are not simulated here.
begin;
do $player_test$
declare
  cid uuid:=(select id from public.clubs where slug='new-club');
  tid uuid:=gen_random_uuid(); mid uuid:=gen_random_uuid(); rid uuid:=gen_random_uuid();
  legacy_tid uuid:=gen_random_uuid(); legacy_mid uuid:=gen_random_uuid();
  legacy_rid uuid:=gen_random_uuid();
  statement text;
  original jsonb:=(select modules from pilotoki_private.club_module_profiles where club_id=cid);
begin
  insert into public.tournaments values
    (tid,cid,'in_progress',now()-interval '2 days',now()-interval '1 day'),
    (legacy_tid,'00000000-0000-0000-0000-000000000001','in_progress',now()-interval '2 days',now()-interval '1 day');
  insert into public.tournament_matches values(mid,tid),(legacy_mid,legacy_tid);
  insert into public.fixture_player_reports values(rid,tid,'pending'),(legacy_rid,legacy_tid,'pending');
  perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000012',true);
  update pilotoki_private.club_module_profiles set modules=original||'{"tournaments":true,"tournamentPlanning":false}' where club_id=cid;
  if public.submit_my_tournament_match_result(mid,'{}')<>'{"original":true}'::jsonb then raise exception 'Score incorrectly depends on planning module'; end if;
  foreach statement in array array[
    format('select public.create_my_tournament_reschedule_request(%L,%L,%L)',mid,mid,'{}'),
    format('select public.decide_my_tournament_reschedule_request(%L,%L,%L)',rid,mid,'approved'),
    format('select public.get_my_tournament_reschedule_options(%L,%L)',mid,mid),
    format('select public.update_my_tournament_finals_availability(%L,%L)',tid,'[]'),
    format('select public.update_my_tournament_team_finals_availability(%L,%L,%L)',tid,mid,'[]')
  ] loop
    begin execute statement; raise exception 'Disabled planning allowed: %',statement;
    exception when insufficient_privilege then null; end;
  end loop;
  update pilotoki_private.club_module_profiles set modules=original||'{"tournaments":true,"tournamentPlanning":true}' where club_id=cid;
  if public.create_my_tournament_reschedule_request(mid,mid,'{}')<>'{"original":true}'::jsonb
    or public.decide_my_tournament_reschedule_request(rid,mid,'approved')<>'{"original":true}'::jsonb
    or public.update_my_tournament_finals_availability(tid,'[]')<>'{"original":true}'::jsonb
    or public.update_my_tournament_team_finals_availability(tid,mid,'[]')<>'{"original":true}'::jsonb then raise exception 'Enabled player paths refused'; end if;
  update pilotoki_private.shared_club_onboardings set access_paused=true where club_id=cid;
  begin perform public.submit_my_tournament_match_result(mid,'{}'); raise exception 'Paused score allowed';
  exception when insufficient_privilege then null; end;
  begin perform public.create_my_tournament_reschedule_request(mid,mid,'{}'); raise exception 'Paused report allowed';
  exception when insufficient_privilege then null; end;
  begin perform public.decide_my_tournament_reschedule_request(rid,mid,'approved'); raise exception 'Paused approval allowed';
  exception when insufficient_privilege then null; end;
  if public.submit_my_tournament_match_result(legacy_mid,'{}')<>'{"original":true}'::jsonb
    or public.create_my_tournament_reschedule_request(legacy_mid,legacy_mid,'{}')<>'{"original":true}'::jsonb
    or public.decide_my_tournament_reschedule_request(legacy_rid,legacy_mid,'approved')<>'{"original":true}'::jsonb then raise exception 'Legacy player actions affected'; end if;
  perform set_config('request.jwt.claim.sub','',true);
  begin perform public.create_my_tournament_reschedule_request(legacy_mid,legacy_mid,'{}'); raise exception 'Original auth bypassed';
  exception when insufficient_privilege then null; end;
end
$player_test$;
rollback;

begin;
do $catalog_test$
declare
 cid uuid:=(select id from public.clubs where slug='new-club');
 tid uuid:=gen_random_uuid(); legacy_tid uuid:=gen_random_uuid();
 item jsonb; slug text:=(select slug from public.clubs where id='00000000-0000-0000-0000-000000000001');
begin
 insert into public.tournaments values
 (tid,cid,'registrations_open',now()-interval '1 hour',now()+interval '1 hour'),
 (legacy_tid,'00000000-0000-0000-0000-000000000001','registrations_open',now()-interval '1 hour',now()+interval '1 hour');
 update pilotoki_private.club_module_profiles set modules=modules||'{"tournaments":true,"registrations":true}' where club_id=cid;
 if not exists(select 1 from jsonb_array_elements(public.list_public_tournaments_for_club('new-club')) e where e->>'id'=tid::text and e->'can_register'='true'::jsonb) then raise exception 'Active registration missing'; end if;
 update pilotoki_private.shared_club_onboardings set access_paused=true where club_id=cid;
 select e into item from jsonb_array_elements(public.list_public_tournaments()) e where e->>'id'=tid::text;
 if item is null or item->>'status'<>'registrations_open' or item->'can_register' is distinct from 'false'::jsonb then raise exception 'Paused catalog must keep status but refuse registration'; end if;
 if not exists(select 1 from jsonb_array_elements(public.list_public_tournaments_for_club('new-club')) e where e->>'id'=tid::text and e->'can_register'='false'::jsonb) then raise exception 'Paused club catalog incorrect'; end if;
 if not exists(select 1 from jsonb_array_elements(public.list_public_tournaments_for_club(slug)) e where e->>'id'=legacy_tid::text and e->'can_register'='true'::jsonb) then raise exception 'Legacy catalog affected'; end if;
end
$catalog_test$;
rollback;
