begin;
-- Two adjacent matches and a parallel match, then a later match, with a draft
-- and a foreign club's calendar projection that must not become sessions.
insert into public.reservable_resources values ('90000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000001'),('90000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000002');
insert into public.tournament_matches select ('91000000-0000-0000-0000-00000000000'||i)::uuid, '50000000-0000-0000-0000-000000000001'::uuid,case when i=2 then 'finals' else 'pools' end from generate_series(1,6) i;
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
  one constant uuid := '20000000-0000-0000-0000-000000000003'; outside constant uuid := '20000000-0000-0000-0000-000000000006'; event_a uuid; grant_a uuid; data jsonb; answers jsonb;
begin
  perform set_config('request.jwt.claim.sub',admin_a::text,true);
  event_a:=public.admin_create_volunteer_event(a,'50000000-0000-0000-0000-000000000001','Tournament A',current_date,current_date+5);
  grant_a:=public.admin_set_volunteer_grant(a,one,null,event_a,array['Bar']);
  perform public.admin_set_volunteer_availability_campaign(a,event_a,72);
  data:=public.admin_volunteer_availability(a,event_a);
  if data->'campaign'->>'open'<>'true' or jsonb_array_length(data->'sessions')<>2 or jsonb_array_length(data->'responses')<>0 then raise exception 'Campaign not opened: %',data; end if;
  answers:=jsonb_build_array((data->'sessions'->0)||jsonb_build_object('available',true),(data->'sessions'->1)||jsonb_build_object('available',false));
  perform set_config('request.jwt.claim.sub',outside::text,true);
  if public.my_volunteer_availability()<>'[]'::jsonb then raise exception 'Unauthorized campaigns visible'; end if;
  begin perform public.save_my_volunteer_availability(a,event_a,answers); raise exception 'Unrelated person answered' using errcode='XX000'; exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub',one::text,true);
  if jsonb_array_length(public.my_volunteer_availability())<>1 then raise exception 'Eligible volunteer cannot see campaign'; end if;
  perform public.save_my_volunteer_availability(a,event_a,answers);
  if public.my_volunteer_availability()->0->'sessions'->0->>'available'<>'true' or public.my_volunteer_availability()->0->'sessions'->1->>'available'<>'false' then raise exception 'Answers not returned'; end if;
  begin perform public.save_my_volunteer_availability(a,event_a,jsonb_build_array(jsonb_build_object('starts_at',now()+interval '10 days','ends_at',now()+interval '11 days','available',true))); raise exception 'Fabricated window accepted' using errcode='XX000'; exception when invalid_parameter_value then null; end;
  begin perform public.admin_close_volunteer_availability_campaign(a,event_a); raise exception 'Volunteer closed campaign' using errcode='XX000'; exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub',admin_b::text,true);
  begin perform public.admin_volunteer_availability(b,event_a); raise exception 'Cross-club availability visible' using errcode='XX000'; exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub',admin_a::text,true);
  if jsonb_array_length(public.admin_volunteer_availability(a,event_a)->'responses')<>2 then raise exception 'Missing response'; end if;
  perform public.admin_close_volunteer_availability_campaign(a,event_a);
  perform set_config('request.jwt.claim.sub',one::text,true);
  begin perform public.save_my_volunteer_availability(a,event_a,answers); raise exception 'Answer accepted after close' using errcode='XX000'; exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub',admin_a::text,true);
  perform public.admin_set_volunteer_availability_campaign(a,event_a,48);
  if jsonb_array_length(public.admin_volunteer_availability(a,event_a)->'responses')<>2 then raise exception 'Reopening erased answers'; end if;
  perform public.admin_revoke_volunteer_grant(a,grant_a);
  perform public.admin_set_volunteer_grant(a,one,null,event_a,array['Bar']);
  if jsonb_array_length(public.admin_volunteer_availability(a,event_a)->'responses')<>0 then raise exception 'Revoked answers resurrected'; end if;
end $$;
reset role;
rollback;
