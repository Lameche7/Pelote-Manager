\set ON_ERROR_STOP on
-- Synthetic PostgreSQL fixture; no real users or tournament data.
\ir scoped-club-sport-setup-fixture.sql

alter table public.tournament_series add column pool_ends_on_override date;
create table public.tournament_final_seeds (
 tournament_id uuid not null, series_id uuid not null references public.tournament_series(id) on delete cascade,
 seed integer not null check (seed>=1), team_id uuid not null references public.tournament_teams(id),
 primary key(tournament_id,series_id,seed), unique(tournament_id,series_id,team_id), created_at timestamptz default now()
);
create table public.tournament_match_results (
 id uuid primary key default gen_random_uuid(), match_id uuid not null unique, tournament_id uuid not null, status text not null,
 score jsonb default '{}', team_a_sets smallint default 2, team_b_sets smallint default 0,
 team_a_points integer not null default 35, team_b_points integer not null default 0,
 team_a_ranking_points integer default 3, team_b_ranking_points integer default 1,
 winner_team_id uuid, validated_at timestamptz default now()
);
create table public.tournament_match_events(match_id uuid primary key,event_id uuid not null,created_at timestamptz default now());
create table public.events(id uuid primary key,publication_status text);
create table public.tournament_final_planning_nodes(
 tournament_id uuid not null,series_id uuid not null,round text not null,round_number integer not null,display_order integer not null,
 resource_id uuid,play_date date,starts_at time,ends_at time,source text,created_at timestamptz default now(),updated_at timestamptz default now(),
 primary key (tournament_id,series_id,round_number,display_order)
);
create function pilotoki_private.require_shared_tournament_module(uuid,text) returns void language plpgsql as $$ begin return; end $$;
create function public.tournament_planning_starts_at(date,time,text) returns timestamptz language sql stable as $$ select ($1+$2) at time zone $3 $$;
-- Standings fixture: within each pool the lower display order wins all head-to-heads.
-- The production general ranking function then computes the cross-pool seed order.
create function public.get_tournament_rankings(target_tournament_id uuid) returns jsonb language sql stable as $$
 select jsonb_build_object('series',coalesce(jsonb_agg(jsonb_build_object(
 'id',s.id,'pools',(select jsonb_agg(jsonb_build_object('number',p.display_order+1,'teams',
 (select jsonb_agg(jsonb_build_object('team_id',pt.team_id,'position',pt.display_order+1) order by pt.display_order)
 from public.tournament_pool_teams pt where pt.pool_id=p.id)) order by p.display_order)
 from public.tournament_pools p where p.series_id=s.id)
 )), '[]'::jsonb)) from public.tournament_series s where s.tournament_id=target_tournament_id and s.enabled
$$;
CREATE OR REPLACE FUNCTION public.tournament_main_bracket_size(qualifier_count integer)
 RETURNS integer
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
declare
  result integer := 1;
begin
  if qualifier_count < 2 then
    return 0;
  end if;

  while result * 2 <= qualifier_count loop
    result := result * 2;
  end loop;

  return result;
end;
$function$;

CREATE OR REPLACE FUNCTION public.tournament_final_seed_order(bracket_size integer)
 RETURNS integer[]
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
declare
  previous integer[];
  result integer[] := '{}'::integer[];
  current_seed integer;
begin
  if bracket_size < 2 or (bracket_size & (bracket_size - 1)) <> 0 then
    raise exception 'Final bracket size must be a power of two'
      using errcode = '22023';
  end if;

  if bracket_size = 2 then
    return array[1, 2];
  end if;

  previous := public.tournament_final_seed_order(bracket_size / 2);
  foreach current_seed in array previous
  loop
    result := array_append(result, current_seed);
    result := array_append(result, bracket_size + 1 - current_seed);
  end loop;

  return result;
end;
$function$;

CREATE OR REPLACE FUNCTION public.tournament_final_round_key(bracket_size integer)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  select case bracket_size
    when 2 then 'final'
    when 4 then 'semifinal'
    when 8 then 'quarterfinal'
    when 16 then 'round_of_16'
    when 32 then 'round_of_32'
    else concat('round_of_', bracket_size)
  end;
$function$;

CREATE OR REPLACE FUNCTION public.tournament_team_public_label(target_team_id uuid)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce(nullif(string_agg(
    coalesce(nullif(btrim(player.nickname), ''), nullif(btrim(concat_ws(' ', player.first_name, player.last_name)), '')),
    ' / ' order by player.display_order
  ), ''), 'Équipe')
  from public.tournament_team_players player
  where player.team_id = target_team_id
$function$;

alter table public.tournament_match_planning add primary key(match_id);
create table public.tournament_team_availability_slots(tournament_id uuid,team_id uuid,play_date date,starts_at time,ends_at time);
CREATE OR REPLACE FUNCTION public.sync_tournament_final_planning_node_to_match(target_match_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  target_match public.tournament_matches;
  target_node public.tournament_final_planning_nodes;
  can_apply boolean := false;
begin
  select match.*
  into target_match
  from public.tournament_matches as match
  where match.id = target_match_id
    and match.phase = 'finals';

  if target_match.id is null then
    return;
  end if;

  if exists (
    select 1
    from public.tournament_match_events as event_link
    where event_link.match_id = target_match.id
  ) or exists (
    select 1
    from public.tournament_match_results as result
    where result.match_id = target_match.id
      and result.status = 'validated'
  ) then
    return;
  end if;

  select node.*
  into target_node
  from public.tournament_final_planning_nodes as node
  where node.tournament_id = target_match.tournament_id
    and node.series_id = target_match.series_id
    and node.round_number = target_match.final_round_number
    and node.display_order = target_match.display_order;

  if target_node.tournament_id is null or target_node.resource_id is null then
    delete from public.tournament_match_planning as planning
    where planning.match_id = target_match.id;

    update public.tournament_matches
    set status = 'to_schedule', updated_at = now()
    where id = target_match.id;
    return;
  end if;

  can_apply := target_node.source = 'manual'
    or (
      exists (
        select 1
        from public.tournament_team_availability_slots as availability
        where availability.tournament_id = target_match.tournament_id
          and availability.team_id = target_match.team_a_id
          and availability.play_date = target_node.play_date
          and availability.starts_at = target_node.starts_at
          and availability.ends_at = target_node.ends_at
      )
      and exists (
        select 1
        from public.tournament_team_availability_slots as availability
        where availability.tournament_id = target_match.tournament_id
          and availability.team_id = target_match.team_b_id
          and availability.play_date = target_node.play_date
          and availability.starts_at = target_node.starts_at
          and availability.ends_at = target_node.ends_at
      )
    );

  if not can_apply then
    delete from public.tournament_match_planning as planning
    where planning.match_id = target_match.id;

    update public.tournament_matches
    set status = 'to_schedule', updated_at = now()
    where id = target_match.id;
    return;
  end if;

  insert into public.tournament_match_planning (
    match_id,
    tournament_id,
    resource_id,
    play_date,
    starts_at,
    ends_at,
    source,
    updated_at
  )
  values (
    target_match.id,
    target_match.tournament_id,
    target_node.resource_id,
    target_node.play_date,
    target_node.starts_at,
    target_node.ends_at,
    target_node.source,
    now()
  )
  on conflict (match_id) do update
  set
    resource_id = excluded.resource_id,
    play_date = excluded.play_date,
    starts_at = excluded.starts_at,
    ends_at = excluded.ends_at,
    source = excluded.source,
    updated_at = now();

  update public.tournament_matches
  set status = 'scheduled', updated_at = now()
  where id = target_match.id;
end;
$function$;
-- The migration also replaces functions outside this reduced fixture. PostgreSQL
-- validates their declarations here; invoked functions are exercised below.
set check_function_bodies=off;
\ir ../../supabase/migrations/20261222171000_tournament_secondary_final_bracket.sql
set check_function_bodies=on;
\ir ../../supabase/migrations/20261222182500_scoped_tournament_qualification_preparation.sql
create trigger fixture_pool_result_lock before insert or update or delete on public.tournament_match_results
for each row execute function public.prevent_pool_result_change_after_finals_generation();

select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000001',false);

do $test$
#variable_conflict use_variable
declare
 tournament_id uuid := gen_random_uuid();
 parent_id uuid := gen_random_uuid();
 season_id uuid := gen_random_uuid();
 local_club constant uuid := '00000000-0000-0000-0000-000000000001';
 other_club constant uuid := '00000000-0000-0000-0000-000000000002';
 foreign_admin constant uuid := '10000000-0000-0000-0000-000000000009';
 child_id uuid;
 pool_id uuid;
 a uuid;
 b uuid;
 m uuid;
 pool_no integer;
 i integer;
 j integer;
 result jsonb;
 denied boolean;
 expected_primary uuid[];
 expected_secondary uuid[];
begin
 insert into public.club_seasons(id,club_id,name,starts_on,ends_on) values(season_id,local_club,'Saison test','2026-09-01','2027-08-31');
 insert into public.tournaments(id,club_id,season_id,name,starts_on,ends_on,registration_opens_at,registration_closes_at,status,pool_starts_on,pool_ends_on,finals_starts_on,finals_ends_on)
 values(tournament_id,local_club,season_id,'Tournoi fictif','2027-01-01','2027-05-01',now()-interval '2 months',now()-interval '1 month','planning_generated','2027-01-01','2027-04-07','2027-04-13','2027-05-01');
 insert into public.tournament_series(id,tournament_id,name,capacity,enabled)
 values(parent_id,tournament_id,'Féminines',12,true);

 for pool_no in 0..2 loop
   pool_id:=gen_random_uuid();
   insert into public.tournament_pools(id,tournament_id,series_id,display_order,target_size)
   values(pool_id,tournament_id,parent_id,pool_no,4);
   for i in 0..3 loop
     a:=gen_random_uuid();
     insert into public.tournament_teams(id,tournament_id,series_id,status,contact_email,registration_price_cents)
     values(a,tournament_id,parent_id,'accepted','synthetic@example.test',0);
     insert into public.tournament_pool_teams(pool_id,team_id,display_order) values(pool_id,a,i);
   end loop;
   for i in 0..2 loop
     for j in i+1..3 loop
       select pt.team_id into a from public.tournament_pool_teams pt where pt.pool_id=pool_id and pt.display_order=i;
       select pt.team_id into b from public.tournament_pool_teams pt where pt.pool_id=pool_id and pt.display_order=j;
       m:=gen_random_uuid();
       insert into public.tournament_matches(id,tournament_id,pool_id,series_id,team_a_id,team_b_id,display_order)
       values(m,tournament_id,pool_id,parent_id,a,b,i*4+j);
     end loop;
   end loop;
 end loop;


 -- Explicit club scope: actor has no local rights; only a time-limited
 -- lease on the selected club allows the same preparation operations.
 if has_function_privilege('authenticated','pilotoki_private.save_tournament_series_qualifiers_for_club(uuid,uuid,jsonb)','execute')
 or has_function_privilege('anon','public.platform_admin_save_tournament_series_qualifiers(uuid,uuid,jsonb)','execute') then
   raise exception 'private or anonymous write exposed';
 end if;
 perform set_config('request.jwt.claim.sub',foreign_admin::text,false);
 denied:=false;
 begin
   perform public.platform_admin_get_tournament_series_qualifiers(local_club,tournament_id);
 exception when insufficient_privilege then denied:=true; end;
 if not denied then raise exception 'read accepted without lease'; end if;
 insert into pilotoki_private.platform_admin_leases values (foreign_admin,local_club,null,now()+interval '1 hour');
 insert into pilotoki_private.platform_admin_leases values (foreign_admin,other_club,null,now()+interval '1 hour');
 denied:=false;
 begin
   perform public.platform_admin_save_tournament_series_qualifiers(other_club,tournament_id,jsonb_build_array(jsonb_build_object('series_id',parent_id,'finals_qualifier_count',8,'secondary_qualifier_count',4)));
 exception when no_data_found then denied:=true; end;
 if not denied then raise exception 'cross-club tournament mutation accepted'; end if;
 denied:=false;
 begin
   perform public.admin_get_tournament_series_qualifiers(tournament_id);
 exception when insufficient_privilege then denied:=true; end;
 if not denied then raise exception 'lease leaked into implicit local access'; end if;
 perform public.platform_admin_save_tournament_series_qualifiers(local_club,tournament_id,jsonb_build_array(jsonb_build_object('series_id',parent_id,'finals_qualifier_count',8,'secondary_qualifier_count',4)));
 result:=public.platform_admin_get_tournament_series_qualifiers(local_club,tournament_id);
 if jsonb_array_length(result)<>1 or (result->0->>'secondary_qualifier_count')::int<>4 or (result->0->>'cross_pools')::boolean is distinct from false then
   raise exception 'wrong scoped preparation: %',result;
 end if;
 perform public.platform_admin_set_tournament_finals_dates(local_club,tournament_id,'2027-04-14','2027-05-01');
 if not exists(select 1 from public.tournaments t where t.id=tournament_id and t.finals_starts_on='2027-04-14') then raise exception 'scoped dates failed'; end if;
 denied:=false;
 begin
   perform public.platform_admin_set_tournament_finals_dates(other_club,tournament_id,'2027-04-15','2027-05-01');
 exception when no_data_found then denied:=true; end;
 if not denied then raise exception 'cross-club dates changed'; end if;
 update pilotoki_private.platform_admin_leases set expires_at=now()-interval '1 second' where business_user_id=foreign_admin;
 denied:=false;
 begin
   perform public.platform_admin_save_tournament_series_qualifiers(local_club,tournament_id,'[]'::jsonb);
 exception when insufficient_privilege then denied:=true; end;
 if not denied then raise exception 'expired lease accepted'; end if;
 perform set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000001',false);
 perform public.admin_set_tournament_finals_dates(tournament_id,'2027-04-13','2027-05-01');
 -- Local and scoped preparation reuse a single canonical write implementation.

 -- Organizer configures 8/4 before publication and can change it to 6/6.
 perform public.admin_save_tournament_series_qualifiers(tournament_id,jsonb_build_array(jsonb_build_object('series_id',parent_id,'finals_qualifier_count',8,'secondary_qualifier_count',4)));
 select s.id into child_id from public.tournament_series s where s.finals_parent_series_id=parent_id;
 if child_id is null or not exists(select 1 from public.tournament_series s where s.id=child_id and not s.enabled and s.finals_qualifier_count=4) then raise exception 'secondary not configured'; end if;
 result:=public.admin_get_tournament_series_qualifiers(tournament_id);
 if jsonb_array_length(result)<>1 or (result->0->>'secondary_qualifier_count')::int<>4 or (result->0->>'pool_team_count')::int<>12 then raise exception 'configuration must expose one real series: %',result; end if;
 perform public.admin_save_tournament_series_qualifiers(tournament_id,jsonb_build_array(jsonb_build_object('series_id',parent_id,'finals_qualifier_count',6,'secondary_qualifier_count',6)));
 if not exists(select 1 from public.tournament_series s where s.id=child_id and s.finals_qualifier_count=6) then raise exception 'child identity changed'; end if;

 denied:=false;
 begin
   perform public.admin_save_tournament_series_qualifiers(tournament_id,jsonb_build_array(jsonb_build_object('series_id',parent_id,'finals_qualifier_count',8,'secondary_qualifier_count',6)));
 exception when invalid_parameter_value then denied:=true; end;
 if not denied then raise exception 'over-allocation was accepted'; end if;

 update public.tournaments t set status='planning_published' where t.id=tournament_id;
 denied:=false;
 begin
   perform public.admin_generate_tournament_final_stage(tournament_id,parent_id);
 exception when raise_exception then denied:=true; end;
 if not denied or exists(select 1 from public.tournament_final_seeds s where s.tournament_id=tournament_id) then raise exception 'generated before validated results'; end if;

 insert into public.tournament_match_results(match_id,tournament_id,status,team_a_points,team_b_points,winner_team_id)
 select mm.id,mm.tournament_id,'validated',35,10+pp.display_order,mm.team_a_id
 from public.tournament_matches mm join public.tournament_pools pp on pp.id=mm.pool_id where mm.tournament_id=tournament_id;
 -- An unresolved tie at the 8/4 boundary must roll back both brackets.
 update public.tournament_match_results res set team_b_points=10 where res.tournament_id=tournament_id;
 perform public.admin_save_tournament_series_qualifiers(tournament_id,jsonb_build_array(jsonb_build_object('series_id',parent_id,'finals_qualifier_count',8,'secondary_qualifier_count',4)));
 denied:=false;
 begin
   perform public.admin_generate_tournament_final_stage(tournament_id,parent_id);
 exception when raise_exception then denied:=true; end;
 if not denied or exists(select 1 from public.tournament_final_seeds s where s.tournament_id=tournament_id) then raise exception 'unresolved boundary must roll back both brackets'; end if;
 perform public.admin_save_tournament_series_qualifiers(tournament_id,jsonb_build_array(jsonb_build_object('series_id',parent_id,'finals_qualifier_count',6,'secondary_qualifier_count',6)));

 select array_agg(r.team_id order by r.position) filter(where r.position<=6),
        array_agg(r.team_id order by r.position) filter(where r.position>6)
 into expected_primary,expected_secondary from public.tournament_general_ranking_rows(tournament_id,parent_id) r;
 if cardinality(expected_primary)<>6 or cardinality(expected_secondary)<>6 then raise exception 'ranking did not contain 12 teams'; end if;

 if public.admin_generate_tournament_final_stage(tournament_id,parent_id)<>4 then raise exception 'expected four barrages in two brackets'; end if;
 if public.admin_generate_tournament_final_stage(tournament_id,child_id)<>0 then raise exception 'duplicate generation'; end if;
 if (select array_agg(s.team_id order by s.seed) from public.tournament_final_seeds s where s.series_id=parent_id) is distinct from expected_primary
 or (select array_agg(s.team_id order by s.seed) from public.tournament_final_seeds s where s.series_id=child_id) is distinct from expected_secondary then raise exception 'wrong or overlapping bracket seeds'; end if;
 if (select count(*) from public.tournament_teams tt where tt.tournament_id=tournament_id and tt.series_id=parent_id)<>12
 or exists(select 1 from public.tournament_teams tt where tt.series_id=child_id) then raise exception 'registration moved or duplicated'; end if;
 if (select count(*) from public.tournament_matches mm where mm.tournament_id=tournament_id and mm.phase='pools')<>18 then raise exception 'pools changed'; end if;

 result:=public.admin_get_tournament_final_stage(tournament_id);
 if jsonb_array_length(result->'series')<>2 then raise exception 'admin must see two brackets: %', result; end if;
 result:=public.get_tournament_general_rankings(tournament_id);
 if jsonb_array_length(result->'series')<>1 or (result->'series'->0->>'qualifier_count')::int<>12 then raise exception 'wrong public qualified count'; end if;

 perform public.admin_prepare_tournament_final_planning_grid(tournament_id);
 if (select count(*) from public.tournament_final_planning_nodes n where n.tournament_id=tournament_id)<>10 then raise exception 'expected ten planned nodes'; end if;
 result:=public.get_public_tournament_results(tournament_id);
 if jsonb_array_length(result->'series')<>2 or not exists(select 1 from jsonb_array_elements(result->'series') s where s->>'finals_parent_series_id'=parent_id::text and jsonb_array_length(s->'final_seeds')=6) then raise exception 'public bracket missing'; end if;
 -- The same round/order in each bracket must retain its own scheduling node.
 update public.tournament_final_planning_nodes n set resource_id=gen_random_uuid(),play_date='2027-04-15',starts_at='18:00',ends_at='19:00',source='manual' where n.series_id=child_id and n.round_number=0 and n.display_order=0;
 select mm.id into m from public.tournament_matches mm where mm.series_id=child_id and mm.phase='finals' and mm.final_round_number=0 and mm.display_order=0;
 perform public.sync_tournament_final_planning_node_to_match(m);
 if not exists(select 1 from public.tournament_match_planning pl where pl.match_id=m and pl.play_date='2027-04-15') then raise exception 'secondary slot was not applied'; end if;
 if exists(select 1 from public.tournament_match_planning pl join public.tournament_matches mm on mm.id=pl.match_id where mm.series_id=parent_id and mm.phase='finals') then raise exception 'secondary slot affected principal'; end if;
 insert into public.tournament_match_results(match_id,tournament_id,status,winner_team_id)
 select mm.id,mm.tournament_id,'validated',mm.team_a_id from public.tournament_matches mm
 where mm.series_id=child_id and mm.phase='finals';
 if public.admin_advance_tournament_final_stage(tournament_id,child_id)<>2 then raise exception 'secondary should advance independently'; end if;
 if exists(select 1 from public.tournament_matches mm where mm.series_id=parent_id and mm.phase='finals' and mm.final_round_number>0) then raise exception 'secondary result advanced principal'; end if;
 if exists(select 1 from public.tournament_matches mm where mm.series_id=child_id and (not(mm.team_a_id=any(expected_secondary)) or not(mm.team_b_id=any(expected_secondary)))) then raise exception 'secondary used principal team'; end if;

 denied:=false;
 begin
   perform public.admin_save_tournament_series_qualifiers(tournament_id,jsonb_build_array(jsonb_build_object('series_id',parent_id,'finals_qualifier_count',8,'secondary_qualifier_count',4)));
 exception when raise_exception then denied:=true; end;
 if not denied then raise exception 'generated split changed'; end if;
 perform set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000009',false);
 denied:=false;
 begin
   perform public.admin_save_tournament_series_qualifiers(tournament_id,jsonb_build_array(jsonb_build_object('series_id',parent_id,'finals_qualifier_count',6,'secondary_qualifier_count',6)));
 exception when insufficient_privilege then denied:=true; end;
 if not denied then raise exception 'unauthorized organizer configured brackets'; end if;
 raise notice 'Secondary bracket fixture succeeded';
end $test$;

