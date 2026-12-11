-- Allow score submission from the scheduled start, not the scheduled end.
-- Preserve the existing authorization, result validation, duplicate checks,
-- notifications, scheduling and function grants.
-- Fail closed if the deployed definition no longer matches the expected clause.
do $migration$
declare
  definition text;
  previous text;
begin
  definition := pg_get_functiondef('public.referee_submit_tournament_result(uuid,jsonb)'::regprocedure);
  previous := definition;
  definition := replace(definition, $old$public.tournament_planning_starts_at(pl.play_date,pl.ends_at,tz)>now()$old$, $new$public.tournament_planning_starts_at(pl.play_date,pl.starts_at,tz)>now()$new$);
  if definition = previous then
    raise exception 'Missing expected score-entry clause in public.referee_submit_tournament_result(uuid,jsonb)';
  end if;
  previous := definition;
  definition := replace(definition, $old$La partie doit être terminée$old$, $new$La partie doit avoir commencé$new$);
  if definition = previous then
    raise exception 'Missing expected score-entry clause in public.referee_submit_tournament_result(uuid,jsonb)';
  end if;
  execute definition;

  definition := pg_get_functiondef('public.submit_my_tournament_match_result(uuid,jsonb)'::regprocedure);
  previous := definition;
  definition := replace(definition, $old$target_planning.ends_at,$old$, $new$target_planning.starts_at,$new$);
  if definition = previous then
    raise exception 'Missing expected score-entry clause in public.submit_my_tournament_match_result(uuid,jsonb)';
  end if;
  previous := definition;
  definition := replace(definition, $old$Tournament result cannot be entered before the scheduled end$old$, $new$Tournament result cannot be entered before the scheduled start$new$);
  if definition = previous then
    raise exception 'Missing expected score-entry clause in public.submit_my_tournament_match_result(uuid,jsonb)';
  end if;
  execute definition;

  definition := pg_get_functiondef('public.get_my_tournaments()'::regprocedure);
  previous := definition;
  definition := regexp_replace(definition, $old$planning.ends_at,\s+resource.timezone\s+\) <= now\(\)$old$, $new$planning.starts_at,
                      resource.timezone
                    ) <= now()$new$);
  if definition = previous then
    raise exception 'Missing expected score-entry clause in public.get_my_tournaments()';
  end if;
  execute definition;

  definition := pg_get_functiondef('public.referee_submit_championship_result(uuid,integer,integer)'::regprocedure);
  previous := definition;
  definition := replace(definition, $old$select r.ends_at into v_end$old$, $new$select r.starts_at into v_end$new$);
  if definition = previous then
    raise exception 'Missing expected score-entry clause in public.referee_submit_championship_result(uuid,integer,integer)';
  end if;
  previous := definition;
  definition := replace(definition, $old$La partie doit être terminée avant la saisie$old$, $new$La partie doit avoir commencé avant la saisie$new$);
  if definition = previous then
    raise exception 'Missing expected score-entry clause in public.referee_submit_championship_result(uuid,integer,integer)';
  end if;
  execute definition;

  definition := pg_get_functiondef('public.resolve_calendar_player_actions(uuid,timestamptz,timestamptz)'::regprocedure);
  previous := definition;
  definition := replace(definition, $old$'canSubmitResultNow',target_ends_at<=now()$old$, $new$'canSubmitResultNow',target_starts_at<=now()$new$);
  if definition = previous then
    raise exception 'Missing expected score-entry clause in public.resolve_calendar_player_actions(uuid,timestamptz,timestamptz)';
  end if;
  execute definition;

end;
$migration$;
