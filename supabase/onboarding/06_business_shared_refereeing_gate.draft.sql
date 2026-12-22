-- BUSINESS only, after 03/04/05. Preserve physical slot identity and history.
begin;
create or replace function pilotoki_private.shared_refereeing_enabled(
  target_club_id uuid, source_type text
) returns boolean language sql stable set search_path=''
as $gate$
  select case source_type
    when 'tournament' then
      pilotoki_private.shared_club_module_enabled(target_club_id,'tournaments')
      and pilotoki_private.shared_club_module_enabled(target_club_id,'tournamentRefereeing')
    when 'championship' then
      pilotoki_private.shared_club_module_enabled(target_club_id,'championships')
    else false
  end;
$gate$;
revoke all on function pilotoki_private.shared_refereeing_enabled(uuid,text)
  from public,anon,authenticated,service_role;

-- Patch only reviewed anchors, keep original bodies, privileges, and
-- authentication. A mismatched live version aborts the whole transaction.
do $patch$
declare
  item record;
  fn oid;
  definition text;
  source_body text;
begin
  for item in select * from (values
    ('public.admin_set_referee(text,uuid,uuid)','if not found or s.club_id <> current_club then','if not found or s.club_id <> current_club or not pilotoki_private.shared_refereeing_enabled(s.club_id,target_source_type) then'),
    ('public.admin_set_tournament_referee_for_club(uuid,uuid,uuid)','if not found or s.club_id is distinct from current_club or not exists','if not found or s.club_id is distinct from current_club or not pilotoki_private.shared_refereeing_enabled(s.club_id,''tournament'') or not exists'),
    ('public.volunteer_for_refereeing(text,uuid)','if not found or not (','if not found or not pilotoki_private.shared_refereeing_enabled(s.club_id,target_source_type) or not ('),
    ('public.withdraw_from_refereeing(text,uuid)','if not found then raise exception ''Créneau indisponible''; end if;','if not found then raise exception ''Créneau indisponible''; end if;
 if not pilotoki_private.shared_refereeing_enabled(s.club_id,target_source_type) then raise exception ''Arbitrage désactivé'' using errcode=''42501''; end if;'),
    ('public.referee_submit_championship_result(uuid,integer,integer)','where ra.referee_profile_id=v_actor;','where ra.referee_profile_id=v_actor and pilotoki_private.shared_refereeing_enabled(slot.club_id,''championship'');'),
    ('public.referee_submit_tournament_result(uuid,jsonb)','where ra.referee_profile_id=actor','where ra.referee_profile_id=actor and pilotoki_private.shared_refereeing_enabled(slot.club_id,''tournament'')'),
    ('public.get_referee_tournament_score_context(uuid)','where m.id=target_match_id and t.refereeing_enabled;','where m.id=target_match_id and t.refereeing_enabled and pilotoki_private.shared_refereeing_enabled(t.club_id,''tournament'');'),
    ('public.get_refereeing_workspace()','left join public.profiles pr on pr.id=ra.referee_profile_id;','left join public.profiles pr on pr.id=ra.referee_profile_id
where pilotoki_private.shared_refereeing_enabled(x.club_id,x.source_type);'),
    ('public.list_tournament_refereeing_matches()','where (mp.play_date+mp.starts_at)>=','where pilotoki_private.shared_refereeing_enabled(t.club_id,''tournament'') and (mp.play_date+mp.starts_at)>='),
    ('public.list_tournament_referee_candidates_for_club(uuid)','select case when (auth.uid()','select case when pilotoki_private.shared_refereeing_enabled(target_club_id,''tournament'') and (auth.uid()'),
    ('public.admin_set_tournament_refereeing(uuid,boolean)','  update public.tournaments','  if target_enabled and not pilotoki_private.shared_refereeing_enabled(target_club_id,''tournament'') then
    raise exception ''Arbitrage désactivé'' using errcode=''42501'';
  end if;
  update public.tournaments'),
    ('volunteer_private.require_referee_admin(uuid)','  perform volunteer_private.require_admin(target_club_id);','  perform volunteer_private.require_admin(target_club_id);
  if not pilotoki_private.shared_refereeing_enabled(target_club_id,''tournament'') then
    raise exception ''Arbitrage désactivé'' using errcode=''42501'';
  end if;')
  ) v(signature,anchor,replacement) loop
    fn:=to_regprocedure(item.signature);
    if fn is null then raise exception 'Missing RPC: %',item.signature; end if;
    select pg_get_functiondef(p.oid),replace(p.prosrc,chr(13),'')
      into definition,source_body from pg_proc p where p.oid=fn;
    if position(item.replacement in source_body)>0 then continue; end if;
    if cardinality(string_to_array(source_body,item.anchor))<>2 then
      raise exception 'Unexpected RPC anchor: %',item.signature;
    end if;
    execute replace(replace(definition,chr(13),''),item.anchor,item.replacement);
  end loop;
end
$patch$;
commit;
