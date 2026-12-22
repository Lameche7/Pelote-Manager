\set ON_ERROR_STOP on
begin;
set local role authenticated;
set local request.jwt.claim.sub='10000000-0000-0000-0000-000000000001';
do $test$
declare
 a constant uuid:='00000000-0000-0000-0000-000000000001';
 b constant uuid:='00000000-0000-0000-0000-000000000002';
 c constant uuid:='00000000-0000-0000-0000-000000000003';
 result jsonb;
 season_a uuid;
 season_b uuid;
 court_b uuid;
 payload jsonb;
 imported uuid;
begin
 result:=public.admin_club_sport_setup(a,'create_season','{"name":"2026–2027","startsOn":"2026-09-01","endsOn":"2027-08-31","isActive":true}',false);
 season_a:=(result->'seasons'->0->>'id')::uuid;
 result:=public.admin_club_sport_setup(b,'create_season','{"name":"2026–2027","startsOn":"2026-09-01","endsOn":"2027-08-31","isActive":true}',true);
 season_b:=(result->'seasons'->0->>'id')::uuid;
 result:=public.admin_club_sport_setup(b,'create_season','{"name":"2027–2028","startsOn":"2027-09-01","endsOn":"2028-08-31","isActive":true}',true);
 if jsonb_array_length(jsonb_path_query_array(result,'$.seasons[*] ? (@.isActive == true)'))<>1 then raise exception 'multiple active seasons'; end if;
 result:=public.admin_club_sport_setup(b,'activate_season',jsonb_build_object('id',season_b),true);
 if not result->'seasons' @> jsonb_build_array(jsonb_build_object('id',season_b,'isActive',true)) then raise exception 'wrong active season'; end if;
 begin
  perform public.admin_club_sport_setup(b,'delete_season',jsonb_build_object('id',season_a),true);
  raise exception 'foreign season deleted';
 exception when insufficient_privilege then null;end;
 begin
  perform public.admin_club_sport_setup(c,'list','{}',true);
  raise exception 'foreign setup exposed';
 exception when insufficient_privilege then null;end;
 begin
  perform public.admin_club_sport_setup(b,'list','{}',false);
  raise exception 'lease bypassed with local path';
 exception when insufficient_privilege then null;end;
 result:=public.admin_club_sport_setup(b,'create_resource','{"name":"Trinquet de Ger fictif"}',true);
 court_b:=(result->'resources'->0->>'id')::uuid;
 if result->>'clubId'<>b::text then raise exception 'wrong club in result'; end if;
 payload:=jsonb_build_object(
  'file',jsonb_build_object('name','fixture.pdf','size',100,'hash',repeat('a',64),'parserVersion','errebot-pdf-v1'),
  'tournament',jsonb_build_object('name','Tournoi fictif','seasonId',season_b,'resourceIds',jsonb_build_array(court_b),'primaryResourceId',court_b,'slotDurationMinutes',60),
  'sportingRules','{"matchFormat":"single_game","singleGamePoints":40,"mainSetPoints":20,"decidingSetPoints":10,"baseWinPoints":3,"baseLossPoints":1,"offensiveBonusPoints":1,"defensiveBonusPoints":1,"offensiveBonusMargin":10,"defensiveBonusMargin":5,"rankingMode":"points_per_match","goalAverageMode":"point_difference_per_match"}'::jsonb,
  'series','[{"name":"Série 1","color":"#2563EB"}]'::jsonb,
  'teams',(select jsonb_agg(jsonb_build_object('externalId',i::text,'series','Série 1','players',jsonb_build_array(
    jsonb_build_object('firstName','Test','lastName','A'||i,'phone','060000000'||i),
    jsonb_build_object('firstName','Test','lastName','B'||i,'phone','070000000'||i)))) from generate_series(1,3) i),
  'pools','[{"series":"Série 1","name":"A","teamExternalIds":["1","2","3"]}]'::jsonb,
  'fixtures','[{"series":"Série 1","pool":"A","date":"2027-01-03","time":"17:00","team1ExternalId":"1","team2ExternalId":"2"},{"series":"Série 1","pool":"A","date":"2027-01-03","time":"18:00","team1ExternalId":"1","team2ExternalId":"3"},{"series":"Série 1","pool":"A","date":"2027-01-03","time":"19:00","team1ExternalId":"2","team2ExternalId":"3"}]'::jsonb
 );
 begin
  perform public.platform_admin_import_errebot_tournament_configured(c,payload);
  raise exception 'foreign tournament accepted';
 exception when insufficient_privilege then null;end;
 begin
  perform public.platform_admin_import_errebot_tournament_configured(b,jsonb_set(payload,'{tournament,seasonId}',to_jsonb(season_a)));
  raise exception 'foreign season accepted for import';
 exception when invalid_parameter_value then null;end;
 result:=public.platform_admin_import_errebot_tournament_configured(b,payload);
 imported:=(result->>'tournamentId')::uuid;
 if imported is null or (result->'summary'->>'matchCount')::int<>3 then raise exception 'native import failed';end if;
 result:=public.platform_admin_import_errebot_tournament_configured(b,payload);
 if (result->>'tournamentId')::uuid<>imported or result->>'alreadyImported'<>'true' then raise exception 'duplicate import';end if;
 perform set_config('fixture.imported_id',imported::text,true);
end;
$test$;
reset role;
do $verify$
declare b constant uuid:='00000000-0000-0000-0000-000000000002';
begin
 if (select count(*) from public.tournaments)<>1 or not exists(select 1 from public.tournaments where id=current_setting('fixture.imported_id')::uuid and club_id=b) then raise exception 'foreign club modified';end if;
 if (select count(*) from public.tournament_matches)<>3 or (select count(*) from public.tournament_teams)<>3 then raise exception 'native fixtures missing';end if;
 if not exists(select 1 from public.club_seasons where club_id='00000000-0000-0000-0000-000000000001' and is_active) then raise exception 'local season modified';end if;
 if has_function_privilege('authenticated','pilotoki_private.platform_admin_import_errebot_tournament(uuid,jsonb)','execute') or has_function_privilege('anon','public.platform_admin_import_errebot_tournament_configured(uuid,jsonb)','execute') then raise exception 'import core exposed';end if;
end;
$verify$;
update pilotoki_private.platform_admin_leases set expires_at=now()-interval '1 second';
set local role authenticated;
do $expired$
begin
 begin
  perform public.admin_club_sport_setup('00000000-0000-0000-0000-000000000002','list','{}',true);
  raise exception 'expired lease accepted';
 exception when insufficient_privilege then null;end;
 begin
  perform public.platform_admin_import_external_errebot('00000000-0000-0000-0000-000000000002','{}');
  raise exception 'expired import lease accepted';
 exception when insufficient_privilege then null;end;
end;
$expired$;
reset role;
rollback;
