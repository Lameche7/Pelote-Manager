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

-- The migration also replaces functions outside this reduced fixture. PostgreSQL
-- validates their declarations here; invoked functions are exercised below.
set check_function_bodies=off;
\ir ../../supabase/migrations/20261222171000_tournament_secondary_final_bracket.sql
set check_function_bodies=on;

select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000001',false);

do $test$
#variable_conflict use_variable
declare
 tournament_id uuid := gen_random_uuid();
 parent_id uuid := gen_random_uuid();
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
 insert into public.tournaments(id,club_id,season_id,name,starts_on,ends_on,registration_opens_at,registration_closes_at,status,pool_starts_on,pool_ends_on,finals_starts_on,finals_ends_on)
 values(tournament_id,'00000000-0000-0000-0000-000000000001',gen_random_uuid(),'Tournoi fictif','2027-01-01','2027-05-01',now()-interval '2 months',now()-interval '1 month','planning_generated','2027-01-01','2027-04-07','2027-04-13','2027-05-01');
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
