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
  one constant uuid := '20000000-0000-0000-0000-000000000003'; event_a uuid; revision uuid; data jsonb; draft jsonb;
begin
  perform set_config('request.jwt.claim.sub',admin_a::text,true);
  event_a:=public.admin_create_volunteer_event(a,'50000000-0000-0000-0000-000000000001','Tournament A',current_date,current_date+5);
  perform public.admin_set_volunteer_grant(a,one,null,event_a,array['Bar']);
  data:=public.admin_volunteer_team_draft(a,event_a);
  if jsonb_array_length(data->'sessions')<>2 or (data->'sessions'->0->>'match_count')::int<>3 or (data->'sessions'->1->>'match_count')::int<>1 then raise exception 'Incorrect published sessions: %',data; end if;
  begin perform public.admin_create_volunteer_shift(a,event_a,'Bar',(current_date+1)+time '10:00',(current_date+1)+time '11:00',1); raise exception 'Manual tournament slot accepted' using errcode='XX000'; exception when invalid_parameter_value then null; end;
  draft:=jsonb_build_object('targetCount',12,'needs',jsonb_build_array(jsonb_build_object('post','Bar','count',1)), 'teams',jsonb_build_array(jsonb_build_object('id','m1','name','Manual','manual',true,'members',jsonb_build_array(jsonb_build_object('profileId',one,'post','Bar')))));
  revision:=public.admin_save_volunteer_team_draft(a,event_a,null,draft);
  if public.admin_volunteer_team_draft(a,event_a)->'draft'<>draft then raise exception 'Draft not persisted'; end if;
  begin perform public.admin_save_volunteer_team_draft(a,event_a,null,draft); raise exception 'Stale write accepted' using errcode='XX000'; exception when serialization_failure then null; end;
  perform public.admin_save_volunteer_team_draft(a,event_a,revision,draft);
  perform set_config('request.jwt.claim.sub',one::text,true);
  begin perform public.admin_volunteer_team_draft(a,event_a); raise exception 'Volunteer read admin draft' using errcode='XX000'; exception when insufficient_privilege then null; end;
  if public.my_volunteer_missions()<>'[]'::jsonb then raise exception 'Draft leaked into missions'; end if;
  perform set_config('request.jwt.claim.sub',admin_b::text,true);
  begin perform public.admin_volunteer_team_draft(b,event_a); raise exception 'Cross-club read accepted' using errcode='XX000'; exception when insufficient_privilege then null; end;
  begin perform public.admin_save_volunteer_team_draft(b,event_a,null,draft); raise exception 'Cross-club write accepted' using errcode='XX000'; exception when insufficient_privilege then null; end;
end $$;
rollback;
