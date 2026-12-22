-- BUSINESS only; install after 03_business_shared_permission_gate.
-- New shared clubs only. Do not remove historical teams, calendars, or results.
-- This covers online registration and the principal planning RPCs, not every
-- calendar action, payment or public read endpoint.
begin;
create or replace function pilotoki_private.shared_tournament_module_enabled(
  target_tournament_id uuid, module_key text
) returns boolean language sql stable set search_path=''
as $$
  select coalesce((
    select pilotoki_private.shared_club_module_enabled(t.club_id,'tournaments')
      and pilotoki_private.shared_club_module_enabled(t.club_id,module_key)
    from public.tournaments t where t.id=target_tournament_id
  ),false);
$$;
revoke all on function pilotoki_private.shared_tournament_module_enabled(uuid,text)
  from public,anon,authenticated,service_role;

create or replace function pilotoki_private.require_shared_tournament_module(
  target_tournament_id uuid, module_key text
) returns void language plpgsql stable set search_path=''
as $$
begin
  if not pilotoki_private.shared_tournament_module_enabled(target_tournament_id,module_key) then
    raise exception 'Tournament module disabled or unavailable' using errcode='42501';
  end if;
end;
$$;
revoke all on function pilotoki_private.require_shared_tournament_module(uuid,text)
  from public,anon,authenticated,service_role;

-- Preserve signatures, SECURITY DEFINER and existing ACLs of these two functions.
create or replace function public.tournament_registration_is_open(target_tournament_id uuid)
returns boolean language sql stable security definer set search_path=''
as $$
  select coalesce((
    select tournament.status='registrations_open'
      and tournament.registration_opens_at<=now()
      and tournament.registration_closes_at>now()
      and pilotoki_private.shared_tournament_module_enabled(tournament.id,'registrations')
    from public.tournaments as tournament where tournament.id=target_tournament_id
  ),false);
$$;

create or replace function public.can_manage_tournament_planning_for_club(target_club_id uuid)
returns boolean language sql stable security definer set search_path=''
as $$
  select auth.uid() is not null and target_club_id is not null
    and pilotoki_private.shared_club_module_enabled(target_club_id,'tournaments')
    and pilotoki_private.shared_club_module_enabled(target_club_id,'tournamentPlanning')
    and (coalesce(public.can_administer_club(target_club_id,'tournaments.manage'),false)
      or coalesce(pilotoki_private.has_active_platform_lease(auth.uid(),target_club_id),false));
$$;

-- Patch the current installed bodies rather than replacing them with older copies.
-- All 18 signatures and one top-level BEGIN were checked against the hosted
-- catalogue. Keep original authentication, club ownership and business logic.
-- Abort the transaction if a signature or expected anchor has changed.
do $patch$
declare
  item record;
  fn oid;
  definition text;
  source_body text;
  guard text;
  anchor constant text := E'\nbegin\n';
  anchor_count integer;
begin
  for item in select * from (values
    ('public.admin_get_tournament_planning_workspace(uuid)','tournamentPlanning'),
    ('public.admin_get_tournament_planning_workspace_for_club(uuid,uuid)','tournamentPlanning'),
    ('public.admin_save_tournament_planning(uuid,jsonb)','tournamentPlanning'),
    ('public.admin_save_tournament_planning_for_club(uuid,uuid,jsonb)','tournamentPlanning'),
    ('public.admin_publish_tournament_planning(uuid)','tournamentPlanning'),
    ('public.admin_publish_tournament_planning_priority(uuid)','tournamentPlanning'),
    ('public.admin_unpublish_tournament_planning(uuid)','tournamentPlanning'),
    ('public.admin_get_tournament_final_full_planning_workspace(uuid)','tournamentPlanning'),
    ('public.admin_get_tournament_final_planning_workspace(uuid)','tournamentPlanning'),
    ('public.admin_prepare_tournament_final_planning_grid(uuid)','tournamentPlanning'),
    ('public.admin_save_tournament_final_full_planning(uuid,jsonb)','tournamentPlanning'),
    ('public.admin_save_tournament_final_planning(uuid,jsonb)','tournamentPlanning'),
    ('public.save_my_tournament_registration(uuid,jsonb)','registrations'),
    ('public.save_my_tournament_registration_v2(uuid,jsonb)','registrations'),
    ('public.save_my_tournament_registration_v3(uuid,jsonb)','registrations'),
    ('public.save_my_tournament_registration_v4(uuid,jsonb)','registrations'),
    ('public.save_my_tournament_registration_v5(uuid,jsonb)','registrations'),
    ('public.admin_set_tournament_registration_access(uuid,text,text,timestamptz)','registrations')
  ) as v(signature,module_key) loop
    fn:=to_regprocedure(item.signature);
    if fn is null then raise exception 'Missing RPC: %',item.signature; end if;
    select pg_get_functiondef(p.oid),replace(p.prosrc,chr(13),'')
      into definition,source_body from pg_proc p join pg_language l on l.oid=p.prolang
      where p.oid=fn and p.prosecdef and l.lanname='plpgsql'
        and p.proargnames[1:array_length(p.proargnames,1)] @> array['target_tournament_id'];
    if not found then raise exception 'Unexpected RPC shape: %',item.signature; end if;
    guard:=format('  perform pilotoki_private.require_shared_tournament_module(target_tournament_id, %L);',item.module_key);
    if position(guard in source_body)>0 then continue; end if;
    select count(*) into anchor_count from regexp_matches(source_body,anchor,'g');
    if anchor_count<>1 then raise exception 'Unexpected BEGIN anchor: %',item.signature; end if;
    definition:=replace(definition,chr(13),'');
    execute replace(definition,anchor,anchor||guard||E'\n');
  end loop;
end
$patch$;
-- Player-side mutations and reschedule options must also obey module
-- state; linked team membership is not sufficient. Preserve cancellation
-- and all history reads. Original auth and sporting checks stay intact.
do $player_patch$
declare
  item record; fn oid; definition text; body text;
begin
  for item in select * from (values
    ('public.submit_my_tournament_match_result(uuid,jsonb)','  if target_tournament.status not in (''planning_published'', ''in_progress'') then','  perform pilotoki_private.require_shared_tournament_module(target_match.tournament_id,''tournaments'');
  if target_tournament.status not in (''planning_published'', ''in_progress'') then'),
    ('public.create_my_tournament_reschedule_request(uuid,uuid,jsonb)','  options := public.get_my_tournament_reschedule_options(','  perform pilotoki_private.require_shared_tournament_module((select m.tournament_id from public.tournament_matches m where m.id=target_match_id),''tournamentPlanning'');
  options := public.get_my_tournament_reschedule_options('),
    ('public.decide_my_tournament_reschedule_request(uuid,uuid,text)','  if request.status <> ''pending'' then','  perform pilotoki_private.require_shared_tournament_module(request.tournament_id,''tournamentPlanning'');
  if request.status <> ''pending'' then'),
    ('public.get_my_tournament_reschedule_options(uuid,uuid)','  latest_play_date := public.tournament_match_reschedule_latest_play_date(target_match_id);','  perform pilotoki_private.require_shared_tournament_module(selected_match.tournament_id,''tournamentPlanning'');
  latest_play_date := public.tournament_match_reschedule_latest_play_date(target_match_id);'),
    ('public.update_my_tournament_finals_availability(uuid,jsonb)','  select team.id into linked_team_id','  perform pilotoki_private.require_shared_tournament_module(target_tournament_id,''tournamentPlanning'');
  select team.id into linked_team_id'),
    ('public.update_my_tournament_team_finals_availability(uuid,uuid,jsonb)','  select team.id into linked_team_id','  perform pilotoki_private.require_shared_tournament_module(target_tournament_id,''tournamentPlanning'');
  select team.id into linked_team_id')
  ) v(signature,anchor,replacement) loop
    fn:=to_regprocedure(item.signature);
    if fn is null then raise exception 'Missing player RPC: %',item.signature; end if;
    select replace(pg_get_functiondef(p.oid),chr(13),''),replace(p.prosrc,chr(13),'')
      into definition,body from pg_proc p join pg_language l on l.oid=p.prolang
      where p.oid=fn and p.prosecdef and l.lanname='plpgsql';
    if not found then raise exception 'Unexpected player RPC security: %',item.signature; end if;
    if position(item.replacement in body)>0 then continue; end if;
    if cardinality(string_to_array(body,item.anchor))<>2 then
      raise exception 'Unexpected player RPC anchor: %',item.signature;
    end if;
    execute replace(definition,item.anchor,item.replacement);
  end loop;
end
$player_patch$;
-- Preserve published history and the sporting status. Return the actual
-- registration permission separately; home discovery inherits this payload.
do $catalog_patch$
declare
  signature text; fn oid; definition text; body text;
  anchor constant text := '''status'', tournament.status,';
  replacement constant text := '''status'', tournament.status,
          ''can_register'', public.tournament_registration_is_open(tournament.id),';
begin
  foreach signature in array array['public.list_public_tournaments()','public.list_public_tournaments_for_club(text)'] loop
    fn:=to_regprocedure(signature);
    if fn is null then raise exception 'Missing catalog RPC: %',signature; end if;
    select replace(pg_get_functiondef(p.oid),chr(13),''),replace(p.prosrc,chr(13),'')
      into definition,body from pg_proc p where p.oid=fn and p.prosecdef;
    if not found then raise exception 'Unexpected catalog RPC: %',signature; end if;
    if position(replacement in body)>0 then continue; end if;
    if cardinality(string_to_array(body,anchor))<>2 then
      raise exception 'Unexpected catalog anchor: %',signature;
    end if;
    execute replace(definition,anchor,replacement);
  end loop;
end
$catalog_patch$;
commit;
