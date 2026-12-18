begin;
-- Two adjacent matches and a parallel match, then a later match, with a draft
-- and a foreign club's calendar projection that must not become sessions.
insert into public.reservable_resources values ('90000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000001'),('90000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000002');
insert into public.tournament_matches(id,tournament_id,phase) select ('91000000-0000-0000-0000-00000000000'||i)::uuid, '50000000-0000-0000-0000-000000000001'::uuid,case when i=2 then 'finals' else 'pools' end from generate_series(1,6) i;
insert into public.events select ('92000000-0000-0000-0000-00000000000'||i)::uuid,('00000000-0000-0000-0000-00000000000'||case when i=6 then '2' else '1' end)::uuid,
  (((current_date+1)+time '10:00') at time zone 'Europe/Paris') + (case i when 1 then 0 when 2 then 1 when 3 then 0 when 4 then 3 else 5 end)*interval '1 hour',
  (((current_date+1)+time '11:00') at time zone 'Europe/Paris') + (case i when 1 then 0 when 2 then 1 when 3 then 0 when 4 then 3 else 5 end)*interval '1 hour',
  (case when i=5 then 'draft' else 'published' end)::public.event_publication_status,null from generate_series(1,6) i;
insert into public.tournament_match_events select ('91000000-0000-0000-0000-00000000000'||i)::uuid,('92000000-0000-0000-0000-00000000000'||i)::uuid from generate_series(1,6) i;
insert into public.calendar_occupations select ('93000000-0000-0000-0000-00000000000'||right(e.id::text,1))::uuid,('90000000-0000-0000-0000-00000000000'||right(e.club_id::text,1))::uuid,e.starts_at,e.ends_at,null from public.events e;
insert into public.event_resources select e.id,o.resource_id,o.id from public.events e join public.calendar_occupations o on right(o.id::text,1)=right(e.id::text,1);
-- A player in a published match (external verified identity), a player in a
-- date-only championship, and a referee in the later match.
insert into public.tournament_teams values ('94000000-0000-0000-0000-000000000001','50000000-0000-0000-0000-000000000001','accepted');
update public.tournament_matches set team_a_id='94000000-0000-0000-0000-000000000001' where id in ('91000000-0000-0000-0000-000000000001','91000000-0000-0000-0000-000000000005');
insert into public.tournament_external_player_identities values ('95000000-0000-0000-0000-000000000001','20000000-0000-0000-0000-000000000003','verified');
insert into public.tournament_team_players(team_id,external_identity_id) values ('94000000-0000-0000-0000-000000000001','95000000-0000-0000-0000-000000000001');
insert into public.championships values ('96000000-0000-0000-0000-000000000001','active');
insert into public.championship_divisions values ('96000000-0000-0000-0000-000000000002','96000000-0000-0000-0000-000000000001');
insert into public.championship_teams values ('96000000-0000-0000-0000-000000000003');
insert into public.championship_players values ('96000000-0000-0000-0000-000000000004','20000000-0000-0000-0000-000000000006',null,'verified');
insert into public.championship_team_players values ('96000000-0000-0000-0000-000000000003','96000000-0000-0000-0000-000000000004');
insert into public.championship_matches values ('96000000-0000-0000-0000-000000000005','96000000-0000-0000-0000-000000000002','96000000-0000-0000-0000-000000000003',null,'scheduled',null,null,null);
insert into public.fixture_championship_schedule values ('96000000-0000-0000-0000-000000000005',((current_date+1)+time '10:00') at time zone 'Europe/Paris',((current_date+1)+time '20:00') at time zone 'Europe/Paris','import_date_only');
insert into public.referee_slot_assignments(club_id,resource_id,starts_at,ends_at,referee_profile_id) select e.club_id,er.resource_id,e.starts_at,e.ends_at,'20000000-0000-0000-0000-000000000003' from public.events e join public.event_resources er on er.event_id=e.id where e.id='92000000-0000-0000-0000-000000000004';
-- Unattached referee row must not block a volunteer.
insert into public.referee_slot_assignments(club_id,resource_id,starts_at,ends_at,referee_profile_id) values ('00000000-0000-0000-0000-000000000002','90000000-0000-0000-0000-000000000002',((current_date+1)+time '10:00') at time zone 'Europe/Paris',((current_date+1)+time '11:00') at time zone 'Europe/Paris','20000000-0000-0000-0000-000000000003');
set local role authenticated;
do $$
declare a constant uuid := '00000000-0000-0000-0000-000000000001'; b constant uuid := '00000000-0000-0000-0000-000000000002';
  admin_a constant uuid := '20000000-0000-0000-0000-000000000001'; admin_b constant uuid := '20000000-0000-0000-0000-000000000002';
  one constant uuid := '20000000-0000-0000-0000-000000000003'; outside constant uuid := '20000000-0000-0000-0000-000000000006'; event_a uuid; data jsonb; answers jsonb; response jsonb;
begin
  perform set_config('request.jwt.claim.sub',admin_a::text,true);
  event_a:=public.admin_create_volunteer_event(a,'50000000-0000-0000-0000-000000000001','Tournament A',current_date,current_date+5);
  perform public.admin_set_volunteer_grant(a,one,null,event_a,array['Bar']);
  perform public.admin_set_volunteer_grant(a,null,'outside@test.local',event_a,array['Bar']);
  perform public.admin_set_volunteer_availability_campaign(a,event_a,72);
  data:=public.admin_volunteer_availability(a,event_a);
  answers:=jsonb_build_array((data->'sessions'->0)||jsonb_build_object('available',true),(data->'sessions'->1)||jsonb_build_object('available',true));
  perform set_config('request.jwt.claim.sub',one::text,true);
  perform public.save_my_volunteer_availability(a,event_a,answers);
  begin perform volunteer_private.busy_sources(outside,now(),now()+interval '1 hour',event_a); raise exception 'Direct busy leakage' using errcode='XX000'; exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub',outside::text,true);
  perform public.save_my_volunteer_availability(a,event_a,answers);
  perform set_config('request.jwt.claim.sub',admin_a::text,true);
  data:=public.admin_volunteer_availability(a,event_a);
  select r into response from jsonb_array_elements(data->'responses') r where r->>'profile_id'=one::text and r->>'starts_at'=data->'sessions'->0->>'starts_at';
  if response->'conflicts'<>'["tournament"]'::jsonb then raise exception 'Incorrect tournament collision: %',response; end if;
  select r into response from jsonb_array_elements(data->'responses') r where r->>'profile_id'=one::text and r->>'starts_at'=data->'sessions'->1->>'starts_at';
  if response->'conflicts'<>'["refereeing"]'::jsonb then raise exception 'Incorrect referee collision: %',response; end if;
  select r into response from jsonb_array_elements(data->'responses') r where r->>'profile_id'=outside::text and r->>'starts_at'=data->'sessions'->0->>'starts_at';
  if response->'conflicts'<>'["championship"]'::jsonb then raise exception 'Incorrect championship collision: %',response; end if;
  perform set_config('request.jwt.claim.sub',admin_b::text,true);
  begin perform public.admin_volunteer_availability(b,event_a); raise exception 'Foreign conflicts visible' using errcode='XX000'; exception when insufficient_privilege then null; end;
end $$;
reset role;
rollback;
