-- Ephemeral PostgreSQL test only. No production data.
create role anon;
create role authenticated;
create schema auth;
create schema pilotoki_private;
create function public.fi(text) returns uuid language sql immutable as $$select md5($1)::uuid$$;
create function auth.uid() returns uuid language sql stable as $$select public.fi('profile-a')$$;
create table public.tournaments(id uuid primary key,club_id uuid not null,status text,name text);
create table public.tournament_series(id uuid primary key,pool_ends_on_override date);
create table public.tournament_matches(id uuid primary key,tournament_id uuid,series_id uuid,pool_id uuid,team_a_id uuid,team_b_id uuid,phase text,final_round text,updated_at timestamptz default now());
create table public.reservable_resources(id uuid primary key,club_id uuid,name text,timezone text,is_active boolean);
create table public.tournament_match_planning(match_id uuid primary key,tournament_id uuid,resource_id uuid,play_date date,starts_at time,ends_at time,source text default 'generated',created_at timestamptz default now(),updated_at timestamptz default now());
create table public.tournament_match_results(id uuid,match_id uuid,status text);
create table public.events(id uuid primary key,publication_status text);
create table public.tournament_match_events(match_id uuid,event_id uuid);
create table public.event_resources(event_id uuid,calendar_occupation_id uuid);
create table public.calendar_occupations(id uuid,resource_id uuid,starts_at timestamptz,ends_at timestamptz,cancelled_at timestamptz);
create table public.tournament_resources(tournament_id uuid,resource_id uuid);
create table public.tournament_team_availability_slots(team_id uuid,play_date date,starts_at time,ends_at time);
create table public.fixture_teams(id uuid primary key,label text,keys text[],profile_id uuid);
create table public.profiles(id uuid primary key,email text);
create table public.club_members(id uuid primary key);
create function public.tournament_team_public_label(uuid) returns text language sql stable as $$select label from public.fixture_teams where id=$1$$;
create function public.tournament_profile_can_act_for_team(uuid,uuid) returns boolean language sql stable as $$select $2 is not null$$;
create function public.tournament_profile_is_linked_to_team(uuid,uuid) returns boolean language sql stable as $$select exists(select 1 from public.fixture_teams where id=$1 and profile_id=$2)$$;
create function public.profile_club_member_id(uuid,uuid) returns uuid language sql stable as $$select null::uuid$$;
create function pilotoki_private.operational_planning_team_keys(uuid,uuid) returns text[] language sql stable as $$select coalesce((select keys from public.fixture_teams where id=$2),'{}'::text[])$$;
create function public.tournament_planning_starts_at(date,time,text) returns timestamptz language sql immutable as $$select ($1+$2) at time zone $3$$;
create function pilotoki_private.tournament_series_pool_end(uuid,uuid) returns date language sql stable as $$select current_date+365$$;
create function pilotoki_private.tournament_pool_planning_slots(uuid)
returns table(phase text,play_date date,starts_at time,ends_at time) language sql stable as $$select 'pools'::text,current_date,time '20:00',time '21:00' where false$$;
create function public.tournament_generated_slots(uuid)
returns table(phase text,play_date date,starts_at time,ends_at time) language sql stable as $$select 'pools'::text,d,time '20:00',time '21:00' from (values(current_date+30),(current_date+44),(current_date+50)) dates(d)$$;
create function public.tournament_match_reschedule_latest_play_date(uuid) returns date language sql stable as $$select current_date+365$$;
create function public.tournament_final_reschedule_last_play_date(uuid,text) returns date language sql stable as $$select null::date$$;
-- Record both calls to the existing calendar synchronization routine. Its real
-- calendar implementation has separate regression tests; this fixture tests
-- the transactional application paths and the proposed slot arguments.
create table public.fixture_sync(match_id uuid,resource_id uuid,play_date date,starts_at time,ends_at time);
create function public.sync_tournament_reschedule_match_event(uuid,uuid,date,time,time) returns void language sql as $$insert into public.fixture_sync values($1,$2,$3,$4,$5)$$;
create function public.has_club_permission(uuid,text) returns boolean language sql stable as $$select true$$;
create function public.can_administer_club(uuid,text) returns boolean language sql stable as $$select true$$;
create function pilotoki_private.has_active_platform_lease(uuid,uuid) returns boolean language sql stable as $$select false$$;
create table public.tournament_reschedule_requests(
  id uuid primary key default gen_random_uuid(),tournament_id uuid,match_id uuid,
  requester_team_id uuid,requested_by uuid,proposal_kind text,swap_match_id uuid,
  target_resource_id uuid,target_play_date date,target_starts_at time,target_ends_at time,
  swap_return_resource_id uuid,swap_return_play_date date,swap_return_starts_at time,swap_return_ends_at time,
  proposal_snapshot jsonb,expires_at timestamptz,status text default 'pending',applied_by uuid,applied_at timestamptz,stale_reason text,application_snapshot jsonb,updated_at timestamptz default now()
);
create table public.tournament_reschedule_approvals(request_id uuid,team_id uuid,decision text,is_requester boolean,decided_by uuid,decided_at timestamptz,decision_source text,primary key(request_id,team_id));
create table public.tournament_reschedule_active_matches(match_id uuid,request_id uuid);
create table public.tournament_audit_log(tournament_id uuid,action text,payload jsonb,created_by uuid);
create function public.mark_tournament_reschedule_stale(uuid,text) returns void language sql as $$update public.tournament_reschedule_requests set status='stale' where id=$1$$;
create type public.communication_email_status as enum ('unavailable','not_configured');
create table public.club_communications(id uuid primary key default gen_random_uuid(),club_id uuid,title text,body text,priority text,status text,show_on_home boolean,expires_at timestamptz,created_by uuid,updated_by uuid,published_at timestamptz,updated_at timestamptz);
create table public.communication_audit_log(club_id uuid,communication_id uuid,action text,actor_id uuid,new_data jsonb);
create table public.communication_deliveries(communication_id uuid,club_id uuid,club_member_id uuid,profile_id_at_publication uuid,email_snapshot text,email_status public.communication_email_status,unique(communication_id,profile_id_at_publication));
create table public.tournament_reschedule_notification_events(request_id uuid,team_id uuid,event_kind text,communication_id uuid,primary key(request_id,team_id,event_kind));

-- Bootstrap the actual pre-change application functions (extracted from the
-- repository by the workflow). The remaining unrelated dependencies are not
-- invoked in this targeted stale-request test.
\i /tmp/shared-pool-original-functions.sql
\ir ../../supabase/migrations/20261224101200_shared_pool_reschedule_swaps.sql
create function public.get_my_tournament_reschedule_options(uuid,uuid) returns jsonb language sql as $$select public.get_my_tournament_reschedule_options_engine($1,$2)$$;

insert into public.tournaments values (fi('t'),fi('club'),'planning_published','Test pool'),(fi('t2'),fi('club'),'planning_published','Other tournament');
insert into public.tournament_series values(fi('s'),null);
insert into public.reservable_resources values(fi('r'),fi('club'),'Court','Europe/Paris',true),(fi('r2'),fi('club'),'Other court','Europe/Paris',true);
insert into public.tournament_resources values(fi('t'),fi('r'));
insert into public.fixture_teams values
 (fi('a'),'Team A',array['a'],fi('profile-a')),
 (fi('b'),'Team B',array['b'],fi('profile-b')),
 (fi('c'),'Team C',array['c'],fi('profile-c')),
 (fi('d'),'Team D',array['d'],fi('profile-d')),
 (fi('e'),'Team E',array['e'],fi('profile-e')),
 (fi('b2'),'Team B in the other tournament',array['b'],null);
insert into public.profiles select distinct profile_id,label||'@example.test' from public.fixture_teams where profile_id is not null;
insert into public.tournament_matches(id,tournament_id,series_id,pool_id,team_a_id,team_b_id,phase) values
 (fi('m1'),fi('t'),fi('s'),fi('pool'),fi('a'),fi('b'),'pools'),
 (fi('m2'),fi('t'),fi('s'),fi('pool'),fi('c'),fi('a'),'pools'),
 (fi('m3'),fi('t'),fi('s'),fi('other-pool'),fi('d'),fi('e'),'pools'),
 (fi('external'),fi('t2'),fi('s'),fi('pool2'),fi('b2'),fi('e'),'pools');
insert into public.tournament_match_planning(match_id,tournament_id,resource_id,play_date,starts_at,ends_at) values
 (fi('m1'),fi('t'),fi('r'),current_date+30,'20:00','21:00'),
 (fi('m2'),fi('t'),fi('r'),current_date+44,'20:00','21:00'),
 (fi('m3'),fi('t'),fi('r'),current_date+50,'20:00','21:00');
insert into public.events select id,'published' from public.tournament_matches;
insert into public.tournament_match_events select id,id from public.tournament_matches;
insert into public.tournament_team_availability_slots
select f.id,d,'20:00','21:00' from public.fixture_teams f cross join (values(current_date+30),(current_date+44),(current_date+50)) dates(d);

do $test$
declare options jsonb; v_request_id uuid; loop_team uuid; msg text; result jsonb;
begin
  if has_function_privilege('authenticated','pilotoki_private.shared_pool_reschedule_swap_allowed(uuid,uuid)','EXECUTE') then
    raise exception 'Private helper exposed';
  end if;
  -- Same pool and identical team, whether requester or opponent.
  foreach loop_team in array array[fi('a'),fi('b')] loop
    options := public.get_my_tournament_reschedule_options_engine(fi('m1'),loop_team);
    if not exists(select 1 from jsonb_array_elements(options->'swaps') v where v->>'swap_match_id'=fi('m2')::text
      and v->>'preference'='recommended') then raise exception 'Shared team permutation was not proposed'; end if;
    if not exists(select 1 from jsonb_array_elements(options->'swaps') v where v->>'swap_match_id'=fi('m3')::text)
      then raise exception 'Ordinary four-team swap regressed'; end if;
  end loop;
  if not pilotoki_private.shared_pool_reschedule_swap_allowed(fi('m1'),fi('m2')) then raise exception 'Valid same-pool swap refused'; end if;
  update public.tournament_matches set pool_id=fi('other-pool') where id=fi('m2');
  options := public.get_my_tournament_reschedule_options_engine(fi('m1'),fi('a'));
  if exists(select 1 from jsonb_array_elements(options->'swaps') v where v->>'swap_match_id'=fi('m2')::text)
    then raise exception 'Shared swap outside pool accepted'; end if;
  update public.tournament_matches set pool_id=fi('pool') where id=fi('m2');
  delete from public.tournament_team_availability_slots where team_id=fi('c') and play_date=current_date+30;
  options := public.get_my_tournament_reschedule_options_engine(fi('m1'),fi('a'));
  if exists(select 1 from jsonb_array_elements(options->'swaps') v where v->>'swap_match_id'=fi('m2')::text)
    then raise exception 'Unavailable other team accepted'; end if;
  insert into public.tournament_team_availability_slots values(fi('c'),current_date+30,'20:00','21:00');
  -- Another tournament has the same player (different team ID).
  insert into public.tournament_match_planning(match_id,tournament_id,resource_id,play_date,starts_at,ends_at) values(fi('external'),fi('t2'),fi('r2'),current_date+43,'20:00','21:00');
  options := public.get_my_tournament_reschedule_options_engine(fi('m1'),fi('a'));
  if exists(select 1 from jsonb_array_elements(options->'swaps') v where v->>'swap_match_id'=fi('m2')::text)
    then raise exception 'Cross-tournament 23h rest accepted'; end if;
  update public.tournament_match_planning set starts_at='19:00',ends_at='20:00' where match_id=fi('external');
  if not pilotoki_private.shared_pool_reschedule_swap_allowed(fi('m1'),fi('m2')) then raise exception 'Exactly 24h rest refused'; end if;
  delete from public.tournament_match_planning where match_id=fi('external');
  -- The original request creator must insert exactly three unique approvals.
  v_request_id := public.create_my_tournament_reschedule_request(fi('m1'),fi('a'),jsonb_build_object('kind','swap','swap_match_id',fi('m2')));
  if (select count(*) from public.tournament_reschedule_approvals a where a.request_id=v_request_id and a.decision='pending')<>2
    or (select count(*) from public.tournament_reschedule_approvals a where a.request_id=v_request_id and a.decision='approved')<>1
    then raise exception 'Wrong number of approvals'; end if;
  -- The canonical recipient helper reaches an externally linked player.
  if public.publish_tournament_reschedule_approval_notification(v_request_id,fi('c'))<>1 then raise exception 'Approval not published'; end if;
  -- Both real application endpoint bodies must re-evaluate a newly conflicting player.
  update public.tournament_reschedule_approvals a set decision='approved' where a.request_id=v_request_id;
  update public.tournament_reschedule_requests set status='approved' where id=v_request_id;
  insert into public.tournament_match_planning(match_id,tournament_id,resource_id,play_date,starts_at,ends_at) values(fi('external'),fi('t2'),fi('r2'),current_date+43,'20:00','21:00');
  result := public.admin_apply_tournament_reschedule_request(v_request_id);
  if result->>'reason'<>'shared_pool_swap_conflict' or result->>'reason' is null then raise exception 'Unscoped recheck failed: %',result; end if;
  update public.tournament_reschedule_requests set status='approved' where id=v_request_id;
  result := public.admin_apply_tournament_reschedule_request_for_club(fi('club'),v_request_id);
  if result->>'reason'<>'shared_pool_swap_conflict' or result->>'reason' is null then raise exception 'Scoped recheck failed: %',result; end if;
  delete from public.tournament_match_planning where match_id=fi('external');
  -- After removing the conflict, reapply through the real application routine.
  update public.tournament_reschedule_requests set status='approved' where id=v_request_id;
  result := public.admin_apply_tournament_reschedule_request(v_request_id);
  if result->>'status' is distinct from 'applied' then raise exception 'Valid swap failed: %',result; end if;
  if (select play_date from public.tournament_match_planning where match_id=fi('m1'))<>current_date+44
    or (select play_date from public.tournament_match_planning where match_id=fi('m2'))<>current_date+30
    or (select count(*) from public.fixture_sync)<>2
    or not exists(select 1 from public.fixture_sync where match_id=fi('m1') and play_date=current_date+44)
    or not exists(select 1 from public.fixture_sync where match_id=fi('m2') and play_date=current_date+30)
    then raise exception 'Both placements and calendar sync calls must be exchanged'; end if;

  -- A shared team receives ONE message with both match-specific dates/opponents.
  if public.publish_tournament_reschedule_applied_team_notification(v_request_id,fi('a'))<>1 then raise exception 'Shared notification not published'; end if;
  select c.body into msg from public.tournament_reschedule_notification_events e join public.club_communications c on c.id=e.communication_id
    where e.request_id=v_request_id and e.team_id=fi('a') and e.event_kind='applied';
  if msg is null or strpos(msg,'Team B')=0 or strpos(msg,'Team C')=0
    or strpos(msg,to_char(current_date+30,'DD/MM/YYYY'))=0
    or strpos(msg,to_char(current_date+44,'DD/MM/YYYY'))=0 then raise exception 'Incomplete shared confirmation: %',msg; end if;
  if public.publish_tournament_reschedule_applied_team_notification(v_request_id,fi('a'))<>0 then raise exception 'Duplicate notification'; end if;
  if public.publish_tournament_reschedule_applied_team_notification(v_request_id,fi('b'))<>1 then raise exception 'Single-team notification failed'; end if;
  select c.body into msg from public.tournament_reschedule_notification_events e join public.club_communications c on c.id=e.communication_id
    where e.request_id=v_request_id and e.team_id=fi('b') and e.event_kind='applied';
  if msg is null or strpos(msg,to_char(current_date+44,'DD/MM/YYYY'))=0
    or strpos(msg,to_char(current_date+30,'DD/MM/YYYY'))>0 then raise exception 'Wrong single-team confirmation'; end if;

  -- Reverse the permutation with the non-shared team requesting it, through
  -- the scoped administrator implementation.
  v_request_id := public.create_my_tournament_reschedule_request(fi('m1'),fi('b'),jsonb_build_object('kind','swap','swap_match_id',fi('m2')));
  update public.tournament_reschedule_approvals a set decision='approved' where a.request_id=v_request_id;
  update public.tournament_reschedule_requests set status='approved' where id=v_request_id;
  result := public.admin_apply_tournament_reschedule_request_for_club(fi('club'),v_request_id);
  if result->>'status' is distinct from 'applied' then raise exception 'Valid scoped swap failed: %',result; end if;
  if (select play_date from public.tournament_match_planning where match_id=fi('m1'))<>current_date+30
    or (select play_date from public.tournament_match_planning where match_id=fi('m2'))<>current_date+44
    or (select count(*) from public.fixture_sync)<>4
    then raise exception 'Scoped swap did not restore the two placements'; end if;
end
$test$;


-- Keep the previous regression suite, then exercise the new policy in the same fixture.
create or replace function pilotoki_private.operational_player_rest_conflict(target_match_id uuid)
returns boolean language sql stable set search_path='' as $$
  with current_match as (
    select m.id,m.phase,m.team_a_id,m.team_b_id,t.club_id,p.play_date,
      (p.play_date+p.starts_at) at time zone r.timezone as starts_at,
      (p.play_date+p.ends_at) at time zone r.timezone as ends_at,
      pilotoki_private.operational_planning_team_keys(t.club_id,m.team_a_id)
        ||pilotoki_private.operational_planning_team_keys(t.club_id,m.team_b_id) keys
    from public.tournament_matches m join public.tournaments t on t.id=m.tournament_id
    join public.tournament_match_planning p on p.match_id=m.id
    join public.reservable_resources r on r.id=p.resource_id
    where m.id=target_match_id and t.status not in ('cancelled','archived')
  )
  select exists (
    select 1 from current_match c
    join public.tournaments t on t.club_id=c.club_id and t.status not in ('cancelled','archived')
    join public.tournament_match_planning p on p.tournament_id=t.id and p.play_date between c.play_date-2 and c.play_date+2
    join public.tournament_matches m on m.id=p.match_id and m.id<>c.id
    join public.reservable_resources r on r.id=p.resource_id
    where (c.phase='pools' or m.phase='pools')
      and ((p.play_date+p.starts_at) at time zone r.timezone)<c.ends_at+interval '24 hours'
      and ((p.play_date+p.ends_at) at time zone r.timezone)>c.starts_at-interval '24 hours'
      and (m.team_a_id in (c.team_a_id,c.team_b_id) or m.team_b_id in (c.team_a_id,c.team_b_id)
        or c.keys && (pilotoki_private.operational_planning_team_keys(c.club_id,m.team_a_id)
          ||pilotoki_private.operational_planning_team_keys(c.club_id,m.team_b_id)))
  )
$$;

create or replace function pilotoki_private.guard_operational_player_rest_publication()
returns trigger language plpgsql security definer set search_path='' as $$
begin
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('pilotoki:club-planning:'||new.club_id::text,0));
  if exists (
    select 1 from public.tournament_matches m where m.tournament_id=new.id and m.phase='pools'
      and pilotoki_private.operational_player_rest_conflict(m.id)
  ) then raise exception 'Tournament player needs 24 hours of rest' using errcode='23514'; end if;
  return new;
end;
$$;
create trigger tournament_operational_player_rest_publication_guard
before update of status on public.tournaments for each row
when (new.status='planning_published' and old.status is distinct from new.status)
execute function pilotoki_private.guard_operational_player_rest_publication();


\ir ../../supabase/migrations/20261224143000_voluntary_reschedule_rhythm.sql
create constraint trigger tournament_operational_player_rest_guard
after insert or update on public.tournament_match_planning
deferrable initially deferred for each row execute function pilotoki_private.guard_operational_player_rest();

create or replace function pilotoki_private.tournament_pool_planning_slots(uuid)
returns table(phase text,play_date date,starts_at time,ends_at time) language sql stable as $$
select 'pools'::text,d,time '20:00',time '21:00' from (values(current_date+60)) dates(d)
$$;
create or replace function public.tournament_generated_slots(uuid)
returns table(phase text,play_date date,starts_at time,ends_at time) language sql stable as $fixture$
select 'pools'::text,d,time '20:00',time '21:00' from (values(current_date+30),(current_date+44),(current_date+50),(current_date+60)) dates(d)
$fixture$;
insert into public.fixture_teams values
 (fi('f'),'Team F',array['f'],null), (fi('g'),'Team G',array['g'],null);
insert into public.tournament_matches(id,tournament_id,series_id,pool_id,team_a_id,team_b_id,phase) values
 (fi('m4'),fi('t'),fi('s'),fi('pool'),fi('b'),fi('f'),'pools'),
 (fi('m5'),fi('t'),fi('s'),fi('pool'),fi('b'),fi('g'),'pools');
insert into public.events values(fi('m4'),'published'),(fi('m5'),'published');
insert into public.tournament_match_events values(fi('m4'),fi('m4')),(fi('m5'),fi('m5'));
insert into public.tournament_match_planning(match_id,tournament_id,resource_id,play_date,starts_at,ends_at,source) values
 (fi('m4'),fi('t'),fi('r'),current_date+44,'18:00','19:00','manual'),
 (fi('m5'),fi('t'),fi('r'),current_date+60,'18:00','19:00','manual');
insert into public.tournament_team_availability_slots values
 (fi('a'),current_date+30,'21:00','22:00'),
 (fi('b'),current_date+30,'21:00','22:00'),
 (fi('a'),current_date+60,'20:00','21:00'),
 (fi('b'),current_date+60,'20:00','21:00');

do $rhythm$
declare options jsonb; req uuid; result jsonb;
begin
  set constraints tournament_operational_player_rest_guard immediate;
  -- Same day, back-to-back fixtures sharing team A.
  update public.tournament_match_planning set play_date=current_date+30, starts_at='21:00',ends_at='22:00'
    where match_id=fi('m2');
  options := public.get_my_tournament_reschedule_options_engine(fi('m1'),fi('a'));
  if not exists(select 1 from jsonb_array_elements(options->'swaps') v where v->>'swap_match_id'=fi('m2')::text)
    then raise exception 'Back-to-back same-pool swap refused'; end if;
  update public.tournament_match_planning set play_date=current_date+44, starts_at='20:00',ends_at='21:00'
    where match_id=fi('m2');
  -- B already plays that day in the same tournament, and has another tournament
  -- appointment less than 24h earlier. Both are voluntary scheduling choices.
  insert into public.tournament_match_planning(match_id,tournament_id,resource_id,play_date,starts_at,ends_at,source)
    values(fi('external'),fi('t2'),fi('r2'),current_date+43,'20:00','21:00','manual');
  options := public.get_my_tournament_reschedule_options_engine(fi('m1'),fi('a'));
  if options#>>'{policy,other_teams_same_day_load_protected}' is distinct from 'false'
    or not exists(select 1 from jsonb_array_elements(options->'swaps') v where v->>'swap_match_id'=fi('m2')::text)
    or not exists(select 1 from jsonb_array_elements(options->'free_slots') v where v->>'play_date'=(current_date+60)::text)
    then raise exception 'Voluntary same-day or short-rest proposal missing'; end if;
  -- A real overlap across tournaments still blocks both suggestion and application.
  req := public.create_my_tournament_reschedule_request(fi('m1'),fi('a'),jsonb_build_object('kind','swap','swap_match_id',fi('m2')));
  update public.tournament_reschedule_approvals set decision='approved' where request_id=req;
  update public.tournament_reschedule_requests set status='approved' where id=req;
  update public.tournament_match_planning set play_date=current_date+44 where match_id=fi('external');
  options := public.get_my_tournament_reschedule_options_engine(fi('m1'),fi('a'));
  if exists(select 1 from jsonb_array_elements(options->'swaps') v where v->>'swap_match_id'=fi('m2')::text)
    then raise exception 'Simultaneous cross-tournament match proposed'; end if;
  result:=public.admin_apply_tournament_reschedule_request(req);
  if result->>'reason' is distinct from 'shared_pool_swap_conflict' then raise exception 'Unscoped simultaneous swap not rejected: %',result; end if;
  update public.tournament_reschedule_requests set status='approved' where id=req;
  result:=public.admin_apply_tournament_reschedule_request_for_club(fi('club'),req);
  if result->>'reason' is distinct from 'shared_pool_swap_conflict' then raise exception 'Scoped simultaneous swap not rejected: %',result; end if;
  update public.tournament_match_planning set starts_at='21:00',ends_at='22:00' where match_id=fi('external');
  update public.tournament_reschedule_requests set status='approved' where id=req;
  result:=public.admin_apply_tournament_reschedule_request(req);
  if result->>'status' is distinct from 'applied' then raise exception 'Same-day swap with other-team extra match failed: %',result; end if;
  -- Actual guard now allows sequential matches but still rejects overlap.
  begin
    update public.tournament_match_planning set starts_at='20:30',ends_at='21:30' where match_id=fi('external');
    raise exception 'Published concurrent player fixture was accepted';
  exception when check_violation then null; end;
  -- Free-slot report adds another fixture to B's day; scoped application must accept.
  req := public.create_my_tournament_reschedule_request(fi('m1'),fi('a'),jsonb_build_object(
    'kind','free_slot','resource_id',fi('r'),'play_date',current_date+60,'starts_at','20:00','ends_at','21:00'));
  update public.tournament_reschedule_approvals set decision='approved' where request_id=req;
  update public.tournament_reschedule_requests set status='approved' where id=req;
  result:=public.admin_apply_tournament_reschedule_request_for_club(fi('club'),req);
  if result->>'status' is distinct from 'applied' then raise exception 'Voluntary free-slot move failed: %',result; end if;
  -- Newly constructed schedules still enforce the rest rule.
  update public.tournaments set status='planning_generated' where id=fi('t2');
  begin
    update public.tournament_match_planning set play_date=current_date+59,starts_at='20:00',ends_at='21:00' where match_id=fi('external');
    raise exception 'Construction accepted less than 24 hours of rest';
  exception when check_violation then null; end;
  -- The original publication guard must still reject an invalid drafted schedule.
  update public.tournaments set status='planning_generated' where id=fi('t');
  begin
    update public.tournaments set status='planning_published' where id=fi('t');
    raise exception 'Invalid draft publication accepted';
  exception when check_violation then null; end;
end
$rhythm$;
