-- Isolated regression of the real migration's timing replacements.
-- These small fixture functions reproduce the old timing clauses and retain
-- their permission/duplicate guards; they do not model the entire production schema.
begin;

create role authenticated nologin;
create role anon nologin;

create table public.score_entry_fixture (
  id uuid primary key,
  starts_at timestamptz not null,
  ends_at timestamptz not null,
  authorized boolean not null default true,
  has_result boolean not null default false
);

insert into public.score_entry_fixture (id, starts_at, ends_at, authorized, has_result)
values
 ('00000000-0000-0000-0000-000000000001', now() + interval '10 minutes', now() + interval '70 minutes', true, false),
 ('00000000-0000-0000-0000-000000000002', now(), now() + interval '60 minutes', true, false),
 ('00000000-0000-0000-0000-000000000003', now() - interval '20 minutes', now() + interval '40 minutes', true, false),
 ('00000000-0000-0000-0000-000000000004', now() - interval '80 minutes', now() - interval '20 minutes', true, false),
 ('00000000-0000-0000-0000-000000000005', now() - interval '20 minutes', now() + interval '40 minutes', false, false),
 ('00000000-0000-0000-0000-000000000006', now() - interval '20 minutes', now() + interval '40 minutes', true, true);

-- A fixture timestamp adapter with the production call shape.
create function public.tournament_planning_starts_at(date, timestamptz, text)
returns timestamptz language sql immutable as $$ select $2 $$;

create function public.referee_submit_tournament_result(target_match_id uuid, score_payload jsonb)
returns uuid language plpgsql security definer set search_path='' as $$
declare pl record; tz text := 'Europe/Paris';
begin
 select f.*, current_date as play_date into pl from public.score_entry_fixture f where id=target_match_id;
 if not pl.authorized then raise exception 'Forbidden' using errcode='42501'; end if;
 if public.tournament_planning_starts_at(pl.play_date,pl.ends_at,tz)>now() then raise exception 'La partie doit être terminée'; end if;
 if pl.has_result then raise exception 'Un résultat existe déjà'; end if;
 return pl.id;
end;$$;

create function public.submit_my_tournament_match_result(target_match_id uuid, score_payload jsonb)
returns uuid language plpgsql security definer set search_path='' as $$
declare target_planning record; target_timezone text := 'Europe/Paris';
begin
 select f.*, current_date as play_date into target_planning from public.score_entry_fixture f where id=target_match_id;
 if not target_planning.authorized then raise exception 'Forbidden' using errcode='42501'; end if;
 if public.tournament_planning_starts_at(
    target_planning.play_date,
    target_planning.ends_at,
    target_timezone
  ) > now() then
    raise exception 'Tournament result cannot be entered before the scheduled end' using errcode='P0001';
 end if;
 if target_planning.has_result then raise exception 'Tournament result has already been submitted'; end if;
 return target_planning.id;
end;$$;

create function public.get_my_tournaments()
returns jsonb language sql stable security definer set search_path='' as $$
 select jsonb_object_agg(planning.id::text, jsonb_build_object(
   'can_submit_result', planning.authorized and not planning.has_result and public.tournament_planning_starts_at(
                      current_date,
                      planning.ends_at,
                      resource.timezone
                    ) <= now()
 ))
 from public.score_entry_fixture planning
 cross join (select 'Europe/Paris'::text as timezone) resource;
$$;

create function public.referee_submit_championship_result(target_match_id uuid, target_score_team1 integer, target_score_team2 integer)
returns jsonb language plpgsql security definer set search_path='' as $$
declare v_end timestamptz; f public.score_entry_fixture%rowtype;
begin
 select * into f from public.score_entry_fixture where id=target_match_id;
 if not f.authorized then raise exception 'Forbidden' using errcode='42501'; end if;
 select r.ends_at into v_end from public.score_entry_fixture r where r.id=target_match_id;
 if v_end is null or v_end>now() then raise exception 'La partie doit être terminée avant la saisie'; end if;
 if f.has_result then raise exception 'Un résultat est déjà en attente de validation'; end if;
 return jsonb_build_object('id', f.id, 'status', 'pending');
end;$$;

create function public.resolve_calendar_player_actions(target_resource_id uuid, target_starts_at timestamptz, target_ends_at timestamptz)
returns jsonb language sql stable security definer set search_path='' as $$
 select jsonb_build_object(
   'canSubmitResultNow',target_ends_at<=now(),
   'canRequestReport',target_starts_at>now() and f.authorized
 ) from public.score_entry_fixture f
 where f.id=target_resource_id and f.starts_at=target_starts_at and f.ends_at=target_ends_at;
$$;

revoke all on function public.referee_submit_tournament_result(uuid,jsonb),
 public.submit_my_tournament_match_result(uuid,jsonb),
 public.get_my_tournaments(),
 public.referee_submit_championship_result(uuid,integer,integer),
 public.resolve_calendar_player_actions(uuid,timestamptz,timestamptz)
 from public, anon, authenticated;
grant execute on function public.referee_submit_tournament_result(uuid,jsonb),
 public.submit_my_tournament_match_result(uuid,jsonb),
 public.get_my_tournaments(),
 public.referee_submit_championship_result(uuid,integer,integer),
 public.resolve_calendar_player_actions(uuid,timestamptz,timestamptz)
 to authenticated;

\ir ../../supabase/migrations/20261211064500_allow_score_entry_from_match_start.sql

grant select on public.score_entry_fixture to authenticated;
set local role authenticated;

do $test$
declare
  f record;
  rpc text;
  statement text;
  failure text;
  workspace jsonb := public.get_my_tournaments();
  expected boolean;
  calendar jsonb;
begin
  -- Inspect the synthetic data via the test-only read permission.
  for f in select * from public.score_entry_fixture order by id loop
    expected := f.starts_at <= now() and f.authorized and not f.has_result;
    if (workspace->f.id::text->>'can_submit_result')::boolean is distinct from expected then
      raise exception 'Wrong tournament workspace eligibility for %', f.id;
    end if;
    calendar := public.resolve_calendar_player_actions(f.id, f.starts_at, f.ends_at);
    if (calendar->>'canSubmitResultNow')::boolean is distinct from (f.starts_at <= now()) then
      raise exception 'Wrong calendar timing for %', f.id;
    end if;
    if (calendar->>'canRequestReport')::boolean is distinct from (f.starts_at > now() and f.authorized) then
      raise exception 'Report timing changed for %', f.id;
    end if;
    foreach rpc in array array['referee_submit_tournament_result','submit_my_tournament_match_result','referee_submit_championship_result'] loop
      statement := case when rpc='referee_submit_championship_result'
        then format('select public.%I(%L::uuid,40,31)', rpc, f.id)
        else format('select public.%I(%L::uuid,%L::jsonb)', rpc, f.id, '{}') end;
      failure := null;
      begin
        execute statement;
      exception when others then
        failure := sqlstate;
      end;
      if expected and failure is not null then
        raise exception 'Submission unexpectedly denied: % / % / %', rpc, f.id, failure;
      elsif not expected and failure is null then
        raise exception 'Submission unexpectedly allowed: % / %', rpc, f.id;
      elsif not f.authorized and failure is distinct from '42501' then
        raise exception 'Authorization changed: % / %', rpc, f.id;
      elsif f.authorized and not expected and failure is distinct from 'P0001' then
        raise exception 'Unexpected timing or duplicate error: % / % / %', rpc, f.id, failure;
      end if;
    end loop;
  end loop;
end;
$test$;

reset role;
do $grants$
declare signature text;
begin
 foreach signature in array array[
  'public.referee_submit_tournament_result(uuid,jsonb)',
  'public.submit_my_tournament_match_result(uuid,jsonb)',
  'public.get_my_tournaments()',
  'public.referee_submit_championship_result(uuid,integer,integer)',
  'public.resolve_calendar_player_actions(uuid,timestamptz,timestamptz)'
 ] loop
  if has_function_privilege('anon', signature, 'EXECUTE')
    or not has_function_privilege('authenticated', signature, 'EXECUTE') then
    raise exception 'Function grants changed: %', signature;
  end if;
 end loop;
end;
$grants$;

rollback;
