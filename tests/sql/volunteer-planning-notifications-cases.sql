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
-- Deterministic relative timing, even if the CI runs around midnight.
update public.events set starts_at=now()+make_interval(hours=>case right(id::text,1) when '1' then 12 when '2' then 13 when '3' then 12 when '4' then 16 else 18 end),ends_at=now()+make_interval(hours=>case right(id::text,1) when '1' then 13 when '2' then 14 when '3' then 13 when '4' then 17 else 19 end);
update public.calendar_occupations o set starts_at=e.starts_at,ends_at=e.ends_at from public.events e join public.event_resources er on er.event_id=e.id where er.calendar_occupation_id=o.id;
set local role authenticated;
do $$
declare a constant uuid := '00000000-0000-0000-0000-000000000001'; admin_a constant uuid := '20000000-0000-0000-0000-000000000001'; one constant uuid := '20000000-0000-0000-0000-000000000003'; event_a uuid;
begin
  perform set_config('request.jwt.claim.sub',admin_a::text,true);
  event_a:=public.admin_create_volunteer_event(a,'50000000-0000-0000-0000-000000000001','Tournament A',current_date,current_date+5);
  perform public.admin_set_volunteer_grant(a,one,null,event_a,array['Bar']);
  perform public.admin_set_volunteer_grant(a,null,'outside@test.local',event_a,array['Bar']);
  perform public.admin_set_volunteer_availability_campaign(a,event_a,72);
  perform set_config('fixture.notice_event',event_a::text,true);
  if public.admin_relaunch_volunteer_availability(a,event_a)<>0 then raise exception 'Immediate duplicate relaunch queued'; end if;
  perform set_config('request.jwt.claim.sub',one::text,true);
  begin perform public.admin_relaunch_volunteer_availability(a,event_a); raise exception 'Volunteer relaunch accepted' using errcode='XX000'; exception when insufficient_privilege then null; end;
  begin perform volunteer_private.run_due_volunteer_notices(); raise exception 'Volunteer ran cron' using errcode='XX000'; exception when insufficient_privilege then null; end;
end $$;
reset role;
do $$ begin
  if volunteer_private.run_due_volunteer_notices()<>2 then raise exception 'Open alerts not emitted: %',(select jsonb_agg(to_jsonb(n)) from volunteer_private.notice_queue n); end if;
  if volunteer_private.run_due_volunteer_notices()<>0 then raise exception 'Open notifications duplicated'; end if;
  if (select count(*) from public.communication_deliveries where club_member_id is null and profile_id_at_publication is not null)<>2 then raise exception 'Non-private delivery'; end if;
end $$;
set local role authenticated;
do $$
declare a constant uuid := '00000000-0000-0000-0000-000000000001'; e uuid:=current_setting('fixture.notice_event')::uuid; answers jsonb;
begin
  perform set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000003',true);
  if (select count(*) from public.list_my_notifications_v2() where action_url='/mon-espace/missions')<>1 then raise exception 'Personal opening alert missing or wrong route'; end if;
  select jsonb_agg(s||jsonb_build_object('available',true)) into answers from jsonb_array_elements(public.my_volunteer_availability()->0->'sessions') s;
  perform public.save_my_volunteer_availability(a,e,answers);
  perform set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000004',true);
  if exists(select 1 from public.list_my_notifications_v2()) then raise exception 'Non-volunteer notification leakage'; end if;
end $$;
reset role;
-- Simulate an existing 72h collection near its deadline.
update volunteer_private.availability_campaigns set opened_at=now()-interval '30 hours',closes_at=now()+interval '10 hours' where event_id=current_setting('fixture.notice_event')::uuid;
update volunteer_private.notice_queue set delivered_at=now()-interval '7 hours' where event_id=current_setting('fixture.notice_event')::uuid and kind='campaign_open';
set local role authenticated;
do $$ begin
  perform set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000001',true);
  if public.admin_relaunch_volunteer_availability('00000000-0000-0000-0000-000000000001',current_setting('fixture.notice_event')::uuid)<>1 then raise exception 'Manual reminder not targeted to incomplete account'; end if;
  if public.admin_relaunch_volunteer_availability('00000000-0000-0000-0000-000000000001',current_setting('fixture.notice_event')::uuid)<>0 then raise exception 'Repeated manual reminders queued'; end if;
end $$;
reset role;
do $$ begin
  if volunteer_private.run_due_volunteer_notices()<>1 then raise exception 'Automatic/manual reminders not de-duplicated'; end if;
  if volunteer_private.run_due_volunteer_notices()<>0 then raise exception 'Reminder duplicated'; end if;
  if exists(select 1 from volunteer_private.notice_queue where profile_id='20000000-0000-0000-0000-000000000003' and kind in ('campaign_manual','campaign_reminder')) then raise exception 'Complete volunteer reminded'; end if;
end $$;
set local role authenticated;
do $$
declare a constant uuid := '00000000-0000-0000-0000-000000000001'; e uuid:=current_setting('fixture.notice_event')::uuid; one constant uuid := '20000000-0000-0000-0000-000000000003'; draft jsonb; rotation jsonb; revision uuid;
begin
  perform set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000001',true);
  perform public.admin_close_volunteer_availability_campaign(a,e);
  select jsonb_agg(s||jsonb_build_object('team_id','t1')) into rotation from jsonb_array_elements(public.admin_volunteer_availability(a,e)->'sessions') s;
  draft:=jsonb_build_object('targetCount',1,'needs',jsonb_build_array(jsonb_build_object('post','Bar','count',1)), 'teams',jsonb_build_array(jsonb_build_object('id','t1','name','Team 1','manual',true,'members',jsonb_build_array(jsonb_build_object('profileId',one,'post','Bar')))));
  revision:=public.admin_save_volunteer_team_draft(a,e,null,draft);
  perform public.admin_publish_volunteer_team_plan(a,e,revision,rotation);
  perform public.admin_publish_volunteer_team_plan(a,e,revision,rotation);
end $$;
reset role;
do $$ begin
  if (select count(*) from volunteer_private.notice_queue where kind in ('plan_published','plan_changed'))<>1 then raise exception 'Identical republish queued duplicate alert'; end if;
  if volunteer_private.run_due_volunteer_notices()<>1 then raise exception 'Publication alert missing'; end if;
  if exists(select 1 from public.club_communications where title like 'Bénévoles · disponibilités%' and status='published') then raise exception 'Closed campaign alert still active'; end if;
end $$;
-- Simulate the day-before reminder window without changing the exact slots.
update volunteer_private.shifts set published_at=now()-interval '2 hours' where event_id=current_setting('fixture.notice_event')::uuid and cancelled_at is null;
do $$ declare expected integer; begin
  select count(*) into expected from volunteer_private.shifts where event_id=current_setting('fixture.notice_event')::uuid and cancelled_at is null;
  if volunteer_private.run_due_volunteer_notices()<>expected then raise exception 'Mission reminders missing'; end if;
  if volunteer_private.run_due_volunteer_notices()<>0 then raise exception 'Mission reminders duplicated'; end if;
end $$;
set local role authenticated;
do $$ begin
  perform set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000006',true);
  if exists(select 1 from public.list_my_notifications_v2() where title in ('Bénévoles · planning publié','Bénévoles · rappel de mission')) then raise exception 'Unassigned volunteer received mission alert'; end if;
  perform set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000003',true);
  if not exists(select 1 from public.list_my_notifications_v2() where title='Bénévoles · rappel de mission' and action_url='/mon-espace/missions') then raise exception 'Mission deep link missing'; end if;
  begin perform 1 from public.volunteer_notification_routes; raise exception 'Route table exposed' using errcode='XX000'; exception when insufficient_privilege then null; end;
end $$;
reset role;
set local role authenticated;
do $$
declare a constant uuid := '00000000-0000-0000-0000-000000000001'; e uuid:=current_setting('fixture.notice_event')::uuid; outside constant uuid := '20000000-0000-0000-0000-000000000006'; draft jsonb; rotation jsonb; revision uuid; prior_revision uuid; answers jsonb;
begin
  perform set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000001',true);
  perform public.admin_set_volunteer_availability_campaign(a,e,72);
  perform set_config('request.jwt.claim.sub',outside::text,true);
  select jsonb_agg(s||jsonb_build_object('available',true)) into answers from jsonb_array_elements(public.my_volunteer_availability()->0->'sessions') s;
  perform public.save_my_volunteer_availability(a,e,answers);
  perform set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000001',true);
  perform public.admin_close_volunteer_availability_campaign(a,e);
  prior_revision:=(public.admin_volunteer_team_draft(a,e)->>'revision')::uuid;
  select jsonb_agg(s||jsonb_build_object('team_id','t2')) into rotation from jsonb_array_elements(public.admin_volunteer_availability(a,e)->'sessions') s;
  draft:=jsonb_build_object('targetCount',1,'needs',jsonb_build_array(jsonb_build_object('post','Bar','count',1)), 'teams',jsonb_build_array(jsonb_build_object('id','t2','name','Team 2','manual',true,'members',jsonb_build_array(jsonb_build_object('profileId',outside,'post','Bar')))));
  revision:=public.admin_save_volunteer_team_draft(a,e,prior_revision,draft);
  perform public.admin_publish_volunteer_team_plan(a,e,revision,rotation);
end $$;
reset role;
do $$ begin
  if volunteer_private.run_due_volunteer_notices()<>2 then raise exception 'Changed roster notices missing'; end if;
  if exists(select 1 from volunteer_private.notice_queue n join public.club_communications m on m.id=n.communication_id where n.profile_id='20000000-0000-0000-0000-000000000003' and n.kind in ('plan_published','mission_reminder') and m.status='published') then raise exception 'Obsolete mission alert still active'; end if;
  if not exists(select 1 from volunteer_private.notice_queue where profile_id='20000000-0000-0000-0000-000000000003' and kind='plan_changed' and delivered_at is not null) then raise exception 'Removed volunteer not notified'; end if;
end $$;

\if :{?module_gate}
-- This block is enabled only by the independent module-gate test.
do $$
declare
  a constant uuid := '00000000-0000-0000-0000-000000000001';
  one constant uuid := '20000000-0000-0000-0000-000000000003';
  outsider constant uuid := '20000000-0000-0000-0000-000000000004';
  e uuid := current_setting('fixture.notice_event')::uuid;
  msg uuid;
  queued uuid;
  before_grants bigint;
  before_assignments bigint;
begin
  if has_function_privilege('authenticated','public.volunteer_push_delivery_allowed(uuid,uuid)','execute')
    or has_function_privilege('anon','public.volunteer_push_delivery_allowed(uuid,uuid)','execute') then
    raise exception 'Push guard exposed to browser roles';
  end if;
  select n.communication_id into strict msg from volunteer_private.notice_queue n
    join public.club_communications m on m.id=n.communication_id
    where n.club_id=a and n.profile_id=one and n.kind='plan_changed'
      and m.status='published' limit 1;
  if not public.volunteer_push_delivery_allowed(msg,one)
    or public.volunteer_push_delivery_allowed(msg,outsider)
    or public.volunteer_push_delivery_allowed(null,one) then
    raise exception 'Incorrect live push authorization';
  end if;
  perform set_config('fixture.push_message',msg::text,true);
end $$;
set local role service_role;
do $$
begin
  if not public.volunteer_push_delivery_allowed(
    current_setting('fixture.push_message')::uuid,
    '20000000-0000-0000-0000-000000000003') then
    raise exception 'Trusted sender cannot use guard';
  end if;
end $$;
reset role;
do $$
declare
  a constant uuid := '00000000-0000-0000-0000-000000000001';
  one constant uuid := '20000000-0000-0000-0000-000000000003';
  e uuid := current_setting('fixture.notice_event')::uuid;
  msg uuid := current_setting('fixture.push_message')::uuid;
  queued uuid;
  before_grants bigint;
  before_assignments bigint;
begin
  insert into pilotoki_private.shared_club_onboardings(club_id) values(a);
  insert into pilotoki_private.club_module_profiles(club_id,modules)
    values(a,'{"volunteers":false}')
    on conflict(club_id) do update set modules=excluded.modules;
  select count(*) into before_grants from volunteer_private.access_grants;
  select count(*) into before_assignments from volunteer_private.assignments;
  if public.volunteer_push_delivery_allowed(msg,one) then
    raise exception 'Previously published push allowed after module disable';
  end if;
  insert into volunteer_private.notice_queue(club_id,event_id,profile_id,kind,notice_key)
    values(a,e,one,'plan_changed','disabled-module-fixture') returning id into queued;
  if volunteer_private.run_due_volunteer_notices()<>0 then
    raise exception 'Disabled club emitted a notification';
  end if;
  if not exists(select 1 from volunteer_private.notice_queue where id=queued
    and skipped_at is not null and communication_id is null) then
    raise exception 'Disabled pending notice not safely skipped';
  end if;
  if exists(select 1 from public.club_communications m
      join volunteer_private.notice_queue n on n.communication_id=m.id
      where n.club_id=a and m.status='published') then
    raise exception 'Disabled club retained active volunteer notifications';
  end if;
  if (select count(*) from volunteer_private.access_grants)<>before_grants
    or (select count(*) from volunteer_private.assignments)<>before_assignments then
    raise exception 'Module disable destroyed assignments or grants';
  end if;
  update pilotoki_private.club_module_profiles set modules='{"volunteers":true}' where club_id=a;
  if public.volunteer_push_delivery_allowed(msg,one) then
    raise exception 'Archived notice revived';
  end if;
end $$;
\endif
rollback;
