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
set local role authenticated;
do $$
declare a constant uuid := '00000000-0000-0000-0000-000000000001'; b constant uuid := '00000000-0000-0000-0000-000000000002';
  admin_a constant uuid := '20000000-0000-0000-0000-000000000001'; admin_b constant uuid := '20000000-0000-0000-0000-000000000002';
  one constant uuid := '20000000-0000-0000-0000-000000000003'; event_a uuid; data jsonb; answers jsonb; rotation jsonb; draft jsonb; revision uuid; mission_id uuid;
begin
  perform set_config('request.jwt.claim.sub',admin_a::text,true);
  event_a:=public.admin_create_volunteer_event(a,'50000000-0000-0000-0000-000000000001','Tournament A',current_date,current_date+5);
  perform public.admin_set_volunteer_grant(a,one,null,event_a,array['Bar']);
  perform public.admin_set_volunteer_availability_campaign(a,event_a,72);
  data:=public.admin_volunteer_availability(a,event_a);
  answers:=jsonb_build_array((data->'sessions'->0)||jsonb_build_object('available',true),(data->'sessions'->1)||jsonb_build_object('available',true));
  rotation:=jsonb_build_array((data->'sessions'->0)||jsonb_build_object('team_id','manual-1'),(data->'sessions'->1)||jsonb_build_object('team_id','manual-1'));
  draft:=jsonb_build_object('targetCount',1,'needs',jsonb_build_array(jsonb_build_object('post','Bar','count',1)), 'teams',jsonb_build_array(jsonb_build_object('id','manual-1','name','Team 1','manual',true,'members',jsonb_build_array(jsonb_build_object('profileId',one,'post','Bar')))));
  revision:=public.admin_save_volunteer_team_draft(a,event_a,null,draft);
  begin perform public.admin_publish_volunteer_team_plan(a,event_a,revision,rotation); raise exception 'Open campaign published' using errcode='XX000'; exception when invalid_parameter_value then null; end;
  perform set_config('request.jwt.claim.sub',one::text,true);
  perform public.save_my_volunteer_availability(a,event_a,answers);
  if public.my_volunteer_missions()<>'[]'::jsonb then raise exception 'Draft exposed before publication'; end if;
  begin perform public.admin_publish_volunteer_team_plan(a,event_a,revision,rotation); raise exception 'Volunteer published' using errcode='XX000'; exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub',admin_a::text,true);
  perform public.admin_close_volunteer_availability_campaign(a,event_a);
  begin perform public.admin_publish_volunteer_team_plan(a,event_a,revision,jsonb_build_array(rotation->0)); raise exception 'Partial coverage published' using errcode='XX000'; exception when invalid_parameter_value then null; end;
  if public.admin_publish_volunteer_team_plan(a,event_a,revision,rotation)<>2 then raise exception 'Wrong published count'; end if;
  if jsonb_array_length(public.admin_published_volunteer_team_status(a,event_a)->'sessions')<>2 then raise exception 'Published status missing'; end if;
  perform set_config('request.jwt.claim.sub',one::text,true);
  data:=public.my_volunteer_missions();
  if jsonb_array_length(data)<>2 or data->0->>'team_name'<>'Team 1' or data->0->>'needs_review'<>'false' then raise exception 'Personal missions incorrect %',data; end if;
  mission_id:=(data->0->>'id')::uuid;
  perform set_config('request.jwt.claim.sub',admin_a::text,true);
  begin perform public.admin_assign_volunteer_shift(a,mission_id,one); raise exception 'Manual tournament assignment accepted' using errcode='XX000'; exception when invalid_parameter_value then null; end;
  begin perform public.admin_cancel_volunteer_shift(a,mission_id); raise exception 'Manual tournament cancellation accepted' using errcode='XX000'; exception when invalid_parameter_value then null; end;
  perform public.admin_publish_volunteer_team_plan(a,event_a,revision,rotation);
  perform set_config('request.jwt.claim.sub',one::text,true);
  if jsonb_array_length(public.my_volunteer_missions())<>2 then raise exception 'Duplicate missions after republish'; end if;
  perform set_config('request.jwt.claim.sub',admin_b::text,true);
  begin perform public.admin_publish_volunteer_team_plan(b,event_a,revision,rotation); raise exception 'Other club published' using errcode='XX000'; exception when insufficient_privilege then null; end;
  perform set_config('fixture.event_id',event_a::text,true);
  perform set_config('fixture.revision',revision::text,true);
  perform set_config('fixture.rotation',rotation::text,true);
end $$;
reset role;
-- A new official refereeing commitment after publication must be detected,
-- including when the draft/availability revision itself has not changed.
insert into public.referee_slot_assignments(club_id,resource_id,starts_at,ends_at,referee_profile_id) select e.club_id,er.resource_id,e.starts_at,e.ends_at,'20000000-0000-0000-0000-000000000003' from public.events e join public.event_resources er on er.event_id=e.id where e.id='92000000-0000-0000-0000-000000000004';
set local role authenticated;
do $$ begin
  perform set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000001',true);
  begin perform public.admin_publish_volunteer_team_plan('00000000-0000-0000-0000-000000000001',current_setting('fixture.event_id')::uuid,current_setting('fixture.revision')::uuid,current_setting('fixture.rotation')::jsonb); raise exception 'New sporting conflict published' using errcode='XX000'; exception when check_violation then null; end;
  perform set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000003',true);
  if (select count(*) from jsonb_array_elements(public.my_volunteer_missions()) m where (m->>'needs_review')::boolean)<>1 then raise exception 'New refereeing conflict not flagged'; end if;
end $$;
reset role;
delete from public.referee_slot_assignments;
-- New published match date must flag the previously committed mission rather
-- than silently move it or allow a stale rotation to replace the valid plan.
update public.events set starts_at=starts_at+interval '1 hour',ends_at=ends_at+interval '1 hour' where id='92000000-0000-0000-0000-000000000004';
update public.calendar_occupations set starts_at=starts_at+interval '1 hour',ends_at=ends_at+interval '1 hour' where id='93000000-0000-0000-0000-000000000004';
set local role authenticated;
do $$ begin
  perform set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000003',true);
  if (select count(*) from jsonb_array_elements(public.my_volunteer_missions()) m where (m->>'needs_review')::boolean)<>1 then raise exception 'Calendar change not flagged'; end if;
  perform set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000001',true);
  begin perform public.admin_publish_volunteer_team_plan('00000000-0000-0000-0000-000000000001',current_setting('fixture.event_id')::uuid,current_setting('fixture.revision')::uuid,current_setting('fixture.rotation')::jsonb); raise exception 'Stale rotation published' using errcode='XX000'; exception when invalid_parameter_value then null; end;
  perform set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000003',true);
  if jsonb_array_length(public.my_volunteer_missions())<>2 then raise exception 'Failed republish erased old missions'; end if;
end $$;
reset role;
rollback;
