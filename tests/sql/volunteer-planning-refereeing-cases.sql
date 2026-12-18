begin;
insert into public.reservable_resources(id,club_id,name) values
 ('90000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000001','Trinquet'),
 ('90000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000001','Mur à gauche'),
 ('90000000-0000-0000-0000-000000000003','00000000-0000-0000-0000-000000000002','Autre club');
insert into public.tournament_matches(id,tournament_id,phase) select ('91000000-0000-0000-0000-00000000000'||i)::uuid, '50000000-0000-0000-0000-000000000001'::uuid,'pools' from generate_series(1,5) i;
insert into public.events select ('92000000-0000-0000-0000-00000000000'||i)::uuid,'00000000-0000-0000-0000-000000000001',
  (((current_date+1)+time '10:00') at time zone 'Europe/Paris') + (case i when 1 then 0 when 2 then 0 when 3 then 1 when 4 then 2 else 3 end)*interval '1 hour',
  (((current_date+1)+time '11:00') at time zone 'Europe/Paris') + (case i when 1 then 0 when 2 then 0 when 3 then 1 when 4 then 2 else 3 end)*interval '1 hour',
  (case when i=5 then 'draft' else 'published' end)::public.event_publication_status,null from generate_series(1,5) i;
insert into public.tournament_match_events select ('91000000-0000-0000-0000-00000000000'||i)::uuid,('92000000-0000-0000-0000-00000000000'||i)::uuid from generate_series(1,5) i;
insert into public.calendar_occupations select ('93000000-0000-0000-0000-00000000000'||right(e.id::text,1))::uuid,case when right(e.id::text,1)='2' then '90000000-0000-0000-0000-000000000002'::uuid else '90000000-0000-0000-0000-000000000001'::uuid end,e.starts_at,e.ends_at,null from public.events e;
insert into public.event_resources select e.id,o.resource_id,o.id from public.events e join public.calendar_occupations o on right(o.id::text,1)=right(e.id::text,1);
insert into public.fixture_referee_slots select l.match_id,e.club_id,er.resource_id,e.starts_at,e.ends_at from public.events e join public.tournament_match_events l on l.event_id=e.id join public.event_resources er on er.event_id=e.id;
-- Calendar mismatch for match 4, must not be assigned; private draft match 5 excluded.
update public.fixture_referee_slots set ends_at=ends_at+interval '5 minutes' where match_id='91000000-0000-0000-0000-000000000004';
-- Existing independently selected referee, preserved.
insert into public.referee_slot_assignments(club_id,resource_id,starts_at,ends_at,referee_profile_id)
select club_id,resource_id,starts_at,ends_at,'20000000-0000-0000-0000-000000000002' from public.fixture_referee_slots where match_id='91000000-0000-0000-0000-000000000003';
set local role authenticated;
do $$
declare a constant uuid:='00000000-0000-0000-0000-000000000001'; b constant uuid:='00000000-0000-0000-0000-000000000002';
 admin_a constant uuid:='20000000-0000-0000-0000-000000000001'; admin_b constant uuid:='20000000-0000-0000-0000-000000000002';
 one constant uuid:='20000000-0000-0000-0000-000000000003'; outside constant uuid:='20000000-0000-0000-0000-000000000006';
 event_a uuid; data jsonb; answers jsonb; rotation jsonb; draft jsonb; revision uuid; grant_one uuid;
begin
 perform set_config('request.jwt.claim.sub',admin_a::text,true);
 event_a:=public.admin_create_volunteer_event(a,'50000000-0000-0000-0000-000000000001','Tournament A',current_date,current_date+5);
 grant_one:=public.admin_set_volunteer_grant(a,one,null,event_a,array['Arbitrage']);
 perform public.admin_set_volunteer_grant(a,null,'outside@test.local',event_a,array['Arbitrage']);
 perform public.admin_set_volunteer_availability_campaign(a,event_a,72);
 data:=public.admin_volunteer_availability(a,event_a);
 answers:=jsonb_build_array((data->'sessions'->0)||jsonb_build_object('available',true));
 rotation:=jsonb_build_array((data->'sessions'->0)||jsonb_build_object('team_id','team'));
 draft:=jsonb_build_object('targetCount',1,'needs',jsonb_build_array(jsonb_build_object('post','Arbitrage','count',2)),'teams',jsonb_build_array(jsonb_build_object('id','team','name','Team','manual',true,'members',jsonb_build_array(jsonb_build_object('profileId',one,'post','Arbitrage'),jsonb_build_object('profileId',outside,'post','Arbitrage')))));
 revision:=public.admin_save_volunteer_team_draft(a,event_a,null,draft);
 perform set_config('request.jwt.claim.sub',one::text,true);
 perform public.save_my_volunteer_availability(a,event_a,answers);
 begin perform public.admin_volunteer_referee_plan(a,event_a,false); raise exception 'Volunteer read admin plan' using errcode='XX000'; exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub',outside::text,true);
 perform public.save_my_volunteer_availability(a,event_a,answers);
 perform set_config('request.jwt.claim.sub',admin_a::text,true);
 perform public.admin_close_volunteer_availability_campaign(a,event_a);
 perform public.admin_publish_volunteer_team_plan(a,event_a,revision,rotation);
 begin perform public.admin_volunteer_referee_plan(a,event_a,true); raise exception 'Settings only assigned official referee' using errcode='XX000'; exception when insufficient_privilege then null; end;
 perform set_config('fixture.ref_event',event_a::text,true);
 perform set_config('fixture.ref_revision',revision::text,true);
 perform set_config('fixture.ref_rotation',rotation::text,true);
 perform set_config('fixture.ref_grant',grant_one::text,true);
end $$;
reset role;
insert into public.club_role_permissions values ('10000000-0000-0000-0000-000000000001','championships.manage'),('10000000-0000-0000-0000-000000000002','championships.manage');
set local role authenticated;
do $$
declare a constant uuid:='00000000-0000-0000-0000-000000000001'; b constant uuid:='00000000-0000-0000-0000-000000000002';
  event_a uuid:=current_setting('fixture.ref_event')::uuid; data jsonb; mission jsonb;
begin
 perform set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000002',true);
 begin perform public.admin_volunteer_referee_plan(b,event_a,true); raise exception 'Foreign club wrote official referrals' using errcode='XX000'; exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000001',true);
 data:=public.admin_volunteer_referee_plan(a,event_a,false);
 if jsonb_array_length(data->'rows')<>4 or (select count(*) from jsonb_array_elements(data->'rows') x where x->>'status'='proposed')<>1 or (select count(*) from jsonb_array_elements(data->'rows') x where x->>'status'='uncovered')<>1 or (select count(*) from jsonb_array_elements(data->'rows') x where x->>'status'='existing')<>1 or (select count(*) from jsonb_array_elements(data->'rows') x where x->>'status'='ambiguous')<>1 then raise exception 'Preview not conservative %',data; end if;
 if (data->>'linked')::integer<>0 then raise exception 'Preview wrote assignments'; end if;
 data:=public.admin_volunteer_referee_plan(a,event_a,true);
 if (data->>'created')::integer<>1 or (data->>'linked')::integer<>1 then raise exception 'Wrong official creation %',data; end if;
 data:=public.admin_volunteer_referee_plan(a,event_a,true);
 if (data->>'created')::integer<>0 then raise exception 'Duplicate creation %',data; end if;
 if public.admin_release_volunteer_referees(a,event_a)<>1 then raise exception 'Release did not remove generated row'; end if;
 data:=public.admin_volunteer_referee_plan(a,event_a,true);
 if (data->>'created')::integer<>1 then raise exception 'Refill after release failed %',data; end if;
 begin perform public.admin_publish_volunteer_team_plan(a,event_a,current_setting('fixture.ref_revision')::uuid,current_setting('fixture.ref_rotation')::jsonb,true); raise exception 'Republished linked refs' using errcode='XX000'; exception when invalid_parameter_value then null; end;
 perform set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000003',true);
 mission:=public.my_volunteer_missions()->0;
 if mission->>'official_referee_count'<>'1' or mission->>'needs_review'<>'false' or mission->>'can_exchange'<>'false' then raise exception 'Linked mission wrong %',mission; end if;
 begin perform public.my_volunteer_exchange_options((mission->>'id')::uuid); raise exception 'Linked referee offered exchange' using errcode='XX000'; exception when insufficient_privilege then null; end;
end $$;
reset role;
do $$ begin
 if (select count(*) from public.referee_slot_assignments)<>2 then raise exception 'Unexpected official row count'; end if;
 if not exists(select 1 from public.referee_slot_assignments where referee_profile_id='20000000-0000-0000-0000-000000000002') then raise exception 'Manual row overwritten'; end if;
end $$;
-- Manual intervention transfers ownership: release must not delete that row.
update public.referee_slot_assignments set referee_profile_id='20000000-0000-0000-0000-000000000001',updated_at=now()+interval '1 second' where referee_profile_id='20000000-0000-0000-0000-000000000003';
set local role authenticated;
do $$ begin
 perform set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000001',true);
 if public.admin_release_volunteer_referees('00000000-0000-0000-0000-000000000001',current_setting('fixture.ref_event')::uuid)<>0 then raise exception 'Manually changed row removed'; end if;
end $$;
reset role;
do $$ begin if (select count(*) from public.referee_slot_assignments)<>2 then raise exception 'Manual rows not preserved'; end if; end $$;
-- A new bridge assignment to the remaining parallel match must disappear
-- on grant withdrawal; other manual official assignments remain untouched.
set local role authenticated;
do $$ declare data jsonb; begin
 perform set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000001',true);
 data:=public.admin_volunteer_referee_plan('00000000-0000-0000-0000-000000000001',current_setting('fixture.ref_event')::uuid,true);
 if (data->>'created')::integer<>1 then raise exception 'Expected uncovered parallel match filled %',data; end if;
 perform public.admin_revoke_volunteer_grant('00000000-0000-0000-0000-000000000001',current_setting('fixture.ref_grant')::uuid);
end $$;
reset role;
do $$ begin if (select count(*) from public.referee_slot_assignments)<>2 then raise exception 'Revocation did not release exact generated row'; end if; end $$;
-- The designated external account gains no sport rights from the volunteer
-- grant alone, but becomes eligible when the official verified-player rule
-- is satisfied. Its accepted team is not playing during the session.
insert into public.tournament_teams values ('94000000-0000-0000-0000-000000000001','50000000-0000-0000-0000-000000000001','accepted');
insert into public.tournament_external_player_identities values ('95000000-0000-0000-0000-000000000001','20000000-0000-0000-0000-000000000006','verified');
insert into public.tournament_team_players(team_id,external_identity_id) values ('94000000-0000-0000-0000-000000000001','95000000-0000-0000-0000-000000000001');
set local role authenticated;
do $$ declare data jsonb; begin
 perform set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000001',true);
 data:=public.admin_volunteer_referee_plan('00000000-0000-0000-0000-000000000001',current_setting('fixture.ref_event')::uuid,true);
 if (data->>'created')::integer<>1 then raise exception 'Verified external player not assigned %',data; end if;
end $$;
reset role;
do $$ begin
 if not exists(select 1 from public.referee_slot_assignments where referee_profile_id='20000000-0000-0000-0000-000000000006') then raise exception 'Missing official verified-player assignment'; end if;
end $$;
rollback;
