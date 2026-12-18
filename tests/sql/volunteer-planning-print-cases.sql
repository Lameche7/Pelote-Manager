begin;
-- Two adjacent matches and a parallel match, then a later match, with a draft
-- and a foreign club's calendar projection that must not become sessions.
insert into public.reservable_resources(id,club_id) values ('90000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000001'),('90000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000002');
insert into public.tournament_matches(id,tournament_id,phase) select ('91000000-0000-0000-0000-00000000000'||i)::uuid, '50000000-0000-0000-0000-000000000001'::uuid,case when i=2 then 'finals' else 'pools' end from generate_series(1,6) i;
insert into public.events select ('92000000-0000-0000-0000-00000000000'||i)::uuid,('00000000-0000-0000-0000-00000000000'||case when i=6 then '2' else '1' end)::uuid,
  (((current_date+1)+time '10:00') at time zone 'Europe/Paris') + (case i when 1 then 0 when 2 then 1 when 3 then 0 when 4 then 3 else 5 end)*interval '1 hour',
  (((current_date+1)+time '11:00') at time zone 'Europe/Paris') + (case i when 1 then 0 when 2 then 1 when 3 then 0 when 4 then 3 else 5 end)*interval '1 hour',
  (case when i=5 then 'draft' else 'published' end)::public.event_publication_status,null from generate_series(1,6) i;
insert into public.tournament_match_events select ('91000000-0000-0000-0000-00000000000'||i)::uuid,('92000000-0000-0000-0000-00000000000'||i)::uuid from generate_series(1,6) i;
insert into public.calendar_occupations select ('93000000-0000-0000-0000-00000000000'||right(e.id::text,1))::uuid,('90000000-0000-0000-0000-00000000000'||right(e.club_id::text,1))::uuid,e.starts_at,e.ends_at,null from public.events e;
insert into public.event_resources select e.id,o.resource_id,o.id from public.events e join public.calendar_occupations o on right(o.id::text,1)=right(e.id::text,1);
update public.reservable_resources set name='Trinquet' where club_id='00000000-0000-0000-0000-000000000001';
insert into public.fixture_referee_slots select l.match_id,e.club_id,er.resource_id,e.starts_at,e.ends_at from public.events e join public.tournament_match_events l on l.event_id=e.id join public.event_resources er on er.event_id=e.id;
insert into public.referee_slot_assignments(club_id,resource_id,starts_at,ends_at,referee_profile_id)
select club_id,resource_id,starts_at,ends_at,'20000000-0000-0000-0000-000000000002' from public.fixture_referee_slots where match_id='91000000-0000-0000-0000-000000000004';
set local role authenticated;
do $$
declare a constant uuid:='00000000-0000-0000-0000-000000000001'; b constant uuid:='00000000-0000-0000-0000-000000000002';
  admin_a constant uuid:='20000000-0000-0000-0000-000000000001'; admin_b constant uuid:='20000000-0000-0000-0000-000000000002';
  one constant uuid:='20000000-0000-0000-0000-000000000003'; two constant uuid:='20000000-0000-0000-0000-000000000006';
  event_a uuid; data jsonb; answers jsonb; rotation jsonb; draft jsonb; revision uuid; source_id uuid; target_id uuid; request_id uuid; grant_one uuid;
begin
  perform set_config('request.jwt.claim.sub',admin_a::text,true);
  event_a:=public.admin_create_volunteer_event(a,'50000000-0000-0000-0000-000000000001','Tournament A',current_date,current_date+5);
  grant_one:=public.admin_set_volunteer_grant(a,one,null,event_a,array['Bar']);
  perform public.admin_set_volunteer_grant(a,null,'outside@test.local',event_a,array['Bar']);
  perform public.admin_set_volunteer_availability_campaign(a,event_a,72);
  data:=public.admin_volunteer_availability(a,event_a);
  answers:=jsonb_build_array((data->'sessions'->0)||jsonb_build_object('available',true),(data->'sessions'->1)||jsonb_build_object('available',true));
  rotation:=jsonb_build_array((data->'sessions'->0)||jsonb_build_object('team_id','manual-1'),(data->'sessions'->1)||jsonb_build_object('team_id','manual-2'));
  draft:=jsonb_build_object('targetCount',2,'needs',jsonb_build_array(jsonb_build_object('post','Bar','count',1)), 'teams',jsonb_build_array(
    jsonb_build_object('id','manual-1','name','Team 1','manual',true,'members',jsonb_build_array(jsonb_build_object('profileId',one,'post','Bar'))),
    jsonb_build_object('id','manual-2','name','Team 2','manual',true,'members',jsonb_build_array(jsonb_build_object('profileId',two,'post','Bar')))));
  revision:=public.admin_save_volunteer_team_draft(a,event_a,null,draft);
  data:=public.admin_volunteer_print_snapshot(a,event_a);
  if data->'published_at'<>'null'::jsonb or data->'shifts'<>'[]'::jsonb or jsonb_array_length(data->'gaps')<>2 or data->'official_referees'<>'null'::jsonb then raise exception 'Unpublished draft exposed %',data; end if;
  perform set_config('request.jwt.claim.sub',one::text,true);
  perform public.save_my_volunteer_availability(a,event_a,answers);
  begin perform public.admin_volunteer_print_snapshot(a,event_a); raise exception 'Ordinary volunteer exported full roster' using errcode='XX000'; exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub',two::text,true);
  perform public.save_my_volunteer_availability(a,event_a,answers);
  perform set_config('request.jwt.claim.sub',admin_a::text,true);
  perform public.admin_close_volunteer_availability_campaign(a,event_a);
  perform public.admin_publish_volunteer_team_plan(a,event_a,revision,rotation);
  data:=public.admin_volunteer_print_snapshot(a,event_a);
  if data->>'club_name'<>'Club 1' or data->>'event_title'<>'Tournament A' or jsonb_array_length(data->'shifts')<>2 or data->'gaps'<>'[]'::jsonb or data->'shifts'->0->>'required_count'<>'1' or data->'shifts'->0->>'needs_review'<>'false' or data->'shifts'->0->'members'->>0='External' or data::text like '%@test.local%' then raise exception 'Wrong exported roster or private data %',data; end if;
  perform set_config('request.jwt.claim.sub',admin_b::text,true);
  begin perform public.admin_volunteer_print_snapshot(b,event_a); raise exception 'Foreign admin exported roster' using errcode='XX000'; exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub',one::text,true);
  source_id:=(public.my_volunteer_missions()->0->>'id')::uuid;
  select (x->>'shift_id')::uuid into target_id from jsonb_array_elements(public.my_volunteer_exchange_options(source_id)) x where x->>'profile_id'=two::text and x->>'shift_id' is not null;
  request_id:=public.request_volunteer_exchange(source_id,two,target_id);
  perform set_config('request.jwt.claim.sub',two::text,true);
  perform public.reply_volunteer_exchange(request_id,true);
  perform set_config('request.jwt.claim.sub',admin_a::text,true);
  perform public.admin_decide_volunteer_exchange(a,request_id,true);
  data:=public.admin_volunteer_print_snapshot(a,event_a);
  if data->'shifts'->0->'members'->>0<>'External' or data->'shifts'->0->>'needs_review'<>'false' or data->'shifts'->0->>'team_name'<>'Team 1' then raise exception 'Export did not reflect approved exchange %',data; end if;
  perform public.admin_revoke_volunteer_grant(a,grant_one);
  data:=public.admin_volunteer_print_snapshot(a,event_a);
  if data->'shifts'->1->'members'<>'[]'::jsonb or data->'shifts'->1->>'needs_review'<>'true' then raise exception 'Vacant post silently disappeared %',data; end if;
  perform set_config('fixture.print_event',event_a::text,true);
end $$;
reset role;
-- Explicit extra permission for the optional official section.
insert into public.club_role_permissions values ('10000000-0000-0000-0000-000000000001','championships.manage');
set local role authenticated;
do $$ declare data jsonb; begin
  perform set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000001',true);
  data:=public.admin_volunteer_print_snapshot('00000000-0000-0000-0000-000000000001',current_setting('fixture.print_event')::uuid);
  if jsonb_array_length(data->'official_referees')<>4
    or (select count(*) from jsonb_array_elements(data->'official_referees') x where x->>'status'='covered')<>1
    or (select count(*) from jsonb_array_elements(data->'official_referees') x where x->>'status'='ambiguous')<>2
    or (select count(*) from jsonb_array_elements(data->'official_referees') x where x->>'status'='uncovered')<>1
    or exists(select 1 from jsonb_array_elements(data->'official_referees') x where x->>'status'<>'covered' and x->'referee_name'<>'null'::jsonb)
    then raise exception 'Official printed slots incorrect %',data; end if;
end $$;
reset role;
-- Calendar moves without republishing: old mission remains visible but
-- flagged; the new exact window has no published volunteer plan yet.
update public.events set starts_at=starts_at+interval '1 hour',ends_at=ends_at+interval '1 hour' where id='92000000-0000-0000-0000-000000000004';
update public.calendar_occupations set starts_at=starts_at+interval '1 hour',ends_at=ends_at+interval '1 hour' where id='93000000-0000-0000-0000-000000000004';
set local role authenticated;
do $$ declare data jsonb; begin
  perform set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000001',true);
  data:=public.admin_volunteer_print_snapshot('00000000-0000-0000-0000-000000000001',current_setting('fixture.print_event')::uuid);
  if jsonb_array_length(data->'gaps')<>1 or data->'shifts'->1->>'calendar_changed'<>'true'
    or exists(select 1 from jsonb_array_elements(data->'official_referees') x where x->>'match_id'='91000000-0000-0000-0000-000000000004' and (x->>'status'<>'ambiguous' or x->'referee_name'<>'null'::jsonb))
    then raise exception 'Calendar drift concealed on handout %',data; end if;
end $$;
reset role;
rollback;
