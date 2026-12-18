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
declare a constant uuid:='00000000-0000-0000-0000-000000000001'; b constant uuid:='00000000-0000-0000-0000-000000000002';
  admin_a constant uuid:='20000000-0000-0000-0000-000000000001'; admin_b constant uuid:='20000000-0000-0000-0000-000000000002';
  one constant uuid:='20000000-0000-0000-0000-000000000003'; two constant uuid:='20000000-0000-0000-0000-000000000006';
  event_a uuid; data jsonb; answers jsonb; rotation jsonb; draft jsonb; revision uuid; source_id uuid; target_id uuid; request_id uuid; replacement_id uuid;
begin
  perform set_config('request.jwt.claim.sub',admin_a::text,true);
  event_a:=public.admin_create_volunteer_event(a,'50000000-0000-0000-0000-000000000001','Tournament A',current_date,current_date+5);
  perform public.admin_set_volunteer_grant(a,one,null,event_a,array['Bar']);
  perform public.admin_set_volunteer_grant(a,null,'outside@test.local',event_a,array['Bar']);
  perform public.admin_set_volunteer_availability_campaign(a,event_a,72);
  data:=public.admin_volunteer_availability(a,event_a);
  answers:=jsonb_build_array((data->'sessions'->0)||jsonb_build_object('available',true),(data->'sessions'->1)||jsonb_build_object('available',true));
  rotation:=jsonb_build_array((data->'sessions'->0)||jsonb_build_object('team_id','manual-1'),(data->'sessions'->1)||jsonb_build_object('team_id','manual-2'));
  draft:=jsonb_build_object('targetCount',2,'needs',jsonb_build_array(jsonb_build_object('post','Bar','count',1)), 'teams',jsonb_build_array(
    jsonb_build_object('id','manual-1','name','Team 1','manual',true,'members',jsonb_build_array(jsonb_build_object('profileId',one,'post','Bar'))),
    jsonb_build_object('id','manual-2','name','Team 2','manual',true,'members',jsonb_build_array(jsonb_build_object('profileId',two,'post','Bar')))));
  revision:=public.admin_save_volunteer_team_draft(a,event_a,null,draft);
  perform set_config('request.jwt.claim.sub',one::text,true);
  perform public.save_my_volunteer_availability(a,event_a,answers);
  perform set_config('request.jwt.claim.sub',two::text,true);
  perform public.save_my_volunteer_availability(a,event_a,answers);
  perform set_config('request.jwt.claim.sub',admin_a::text,true);
  perform public.admin_close_volunteer_availability_campaign(a,event_a);
  perform public.admin_publish_volunteer_team_plan(a,event_a,revision,rotation);
  perform set_config('request.jwt.claim.sub',one::text,true);
  source_id:=(public.my_volunteer_missions()->0->>'id')::uuid;
  if public.my_volunteer_missions()->0->>'can_exchange'<>'true' then raise exception 'Missing exchange affordance'; end if;
  data:=public.my_volunteer_exchange_options(source_id);
  select (x->>'shift_id')::uuid into target_id from jsonb_array_elements(data) x where x->>'profile_id'=two::text and x->>'shift_id' is not null;
  if target_id is null or not exists(select 1 from jsonb_array_elements(data) x where x->>'profile_id'=two::text and x->>'shift_id' is null) then raise exception 'Missing compatible options %',data; end if;
  begin perform public.my_volunteer_exchange_options(target_id); raise exception 'Read another volunteer options' using errcode='XX000'; exception when insufficient_privilege then null; end;
  request_id:=public.request_volunteer_exchange(source_id,two,target_id);
  begin perform public.reply_volunteer_exchange(request_id,true); raise exception 'Requester self-accepted' using errcode='XX000'; exception when insufficient_privilege then null; end;
  if public.my_volunteer_missions()->0->>'id'<>source_id::text then raise exception 'Request changed assignment'; end if;
  perform set_config('request.jwt.claim.sub',admin_b::text,true);
  if public.my_volunteer_exchanges()<>'[]'::jsonb then raise exception 'Foreign volunteer read requests'; end if;
  begin perform public.admin_volunteer_exchanges(b,event_a); raise exception 'Foreign event read' using errcode='XX000'; exception when insufficient_privilege then null; end;
  begin perform public.admin_decide_volunteer_exchange(b,request_id,true); raise exception 'Foreign admin decision' using errcode='XX000'; exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub',admin_a::text,true);
  begin perform public.admin_decide_volunteer_exchange(a,request_id,true); raise exception 'No recipient approval' using errcode='XX000'; exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub',two::text,true);
  if public.my_volunteer_exchanges()->0->>'id'<>request_id::text then raise exception 'No received proposal'; end if;
  perform public.reply_volunteer_exchange(request_id,true);
  if public.my_volunteer_missions()->0->>'id'<>target_id::text then raise exception 'Recipient acceptance changed assignment'; end if;
  perform set_config('request.jwt.claim.sub',admin_a::text,true);
  if public.admin_volunteer_exchanges(a,event_a)->0->>'status'<>'pending_admin' then raise exception 'No admin request'; end if;
  perform public.admin_decide_volunteer_exchange(a,request_id,true);
  if (public.admin_published_volunteer_team_status(a,event_a)->>'has_confirmed_exchanges')::boolean is not true then raise exception 'Approved exchange unprotected'; end if;
  if exists(select 1 from jsonb_array_elements(public.admin_published_volunteer_team_status(a,event_a)->'sessions') x where (x->>'needs_review')::boolean) then raise exception 'Valid exchange generated a false warning'; end if;
  begin perform public.admin_decide_volunteer_exchange(a,request_id,true); raise exception 'Double approval' using errcode='XX000'; exception when insufficient_privilege then null; end;
  begin perform public.admin_publish_volunteer_team_plan(a,event_a,revision,rotation); raise exception 'Republish overwrote exchange without consent' using errcode='XX000'; exception when invalid_parameter_value then null; end;
  perform set_config('request.jwt.claim.sub',one::text,true);
  if public.my_volunteer_missions()->0->>'id'<>target_id::text then raise exception 'Requester did not receive target'; end if;
  perform set_config('request.jwt.claim.sub',two::text,true);
  if public.my_volunteer_missions()->0->>'id'<>source_id::text then raise exception 'Recipient did not receive source'; end if;
  -- Replacement without reciprocal mission, followed by cancellation.
  replacement_id:=public.request_volunteer_exchange(source_id,one,null);
  perform public.cancel_volunteer_exchange(replacement_id);
  replacement_id:=public.request_volunteer_exchange(source_id,one,null);
  perform set_config('request.jwt.claim.sub',one::text,true);
  perform public.reply_volunteer_exchange(replacement_id,true);
  perform set_config('request.jwt.claim.sub',admin_a::text,true);
  perform public.admin_publish_volunteer_team_plan(a,event_a,revision,rotation,true);
  begin perform public.admin_decide_volunteer_exchange(a,replacement_id,true); raise exception 'Stale consent applied after republish' using errcode='XX000'; exception when invalid_parameter_value then null; end;
  -- A replacement really transfers the duty and leaves both slots covered.
  perform set_config('request.jwt.claim.sub',one::text,true);
  source_id:=(public.my_volunteer_missions()->0->>'id')::uuid;
  replacement_id:=public.request_volunteer_exchange(source_id,two,null);
  perform set_config('request.jwt.claim.sub',two::text,true);
  perform public.reply_volunteer_exchange(replacement_id,true);
  perform set_config('request.jwt.claim.sub',admin_a::text,true);
  perform public.admin_decide_volunteer_exchange(a,replacement_id,true);
  data:=public.admin_published_volunteer_team_status(a,event_a);
  if data->'sessions'->0->'members'->0->>'name'<>'External' then raise exception 'Published roster did not reflect replacement %',data; end if;
  perform set_config('request.jwt.claim.sub',one::text,true);
  if public.my_volunteer_missions()<>'[]'::jsonb then raise exception 'Replacement did not remove outgoing mission'; end if;
  perform set_config('request.jwt.claim.sub',two::text,true);
  if jsonb_array_length(public.my_volunteer_missions())<>2 then raise exception 'Replacement did not transfer mission'; end if;
  perform set_config('fixture.exchange_id',request_id::text,true);
end $$;
reset role;
do $$ begin
  if (select count(*) from volunteer_private.notice_queue where kind='exchange_requested' and notice_key=current_setting('fixture.exchange_id') and profile_id='20000000-0000-0000-0000-000000000006')<>1 then raise exception 'Request notification not targeted'; end if;
  if exists(select 1 from volunteer_private.notice_queue q where q.kind='exchange_requested' and q.notice_key=current_setting('fixture.exchange_id') and volunteer_private.emit_volunteer_notice(q)) then raise exception 'Obsolete request notification delivered'; end if;
end $$;
rollback;
