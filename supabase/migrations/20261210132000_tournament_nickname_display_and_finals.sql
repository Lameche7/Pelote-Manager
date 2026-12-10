begin;

-- Guard every surgical replacement. Identity and authorization predicates stay
-- unchanged. Abort the transaction rather than silently overwrite a changed RPC.

do $migration$
declare
  definition text := replace(pg_get_functiondef('public.save_tournament_team_children(uuid,uuid,uuid,jsonb,jsonb)'::regprocedure), chr(13), '');
  old_fragment text;
  new_fragment text;
begin
  old_fragment := $old$  item_member_id uuid;$old$;
  new_fragment := $new$  item_member_id uuid;
  previous_players jsonb;$new$;
  if (length(definition) - length(replace(definition, old_fragment, ''))) / length(old_fragment) <> 1 then
    raise exception 'Tournament registration display patch changed: save_tournament_team_children';
  end if;
  definition := replace(definition, old_fragment, new_fragment);
  old_fragment := $old$  delete from public.tournament_team_players
  where team_id = target_team_id;$old$;
  new_fragment := $new$  select coalesce(jsonb_agg(to_jsonb(p)), '[]'::jsonb) into previous_players
  from public.tournament_team_players p where p.team_id = target_team_id;

  delete from public.tournament_team_players
  where team_id = target_team_id;$new$;
  if (length(definition) - length(replace(definition, old_fragment, ''))) / length(old_fragment) <> 1 then
    raise exception 'Tournament registration display patch changed: save_tournament_team_children';
  end if;
  definition := replace(definition, old_fragment, new_fragment);
  old_fragment := $old$      phone,
      display_order
    )$old$;
  new_fragment := $new$      phone,
      nickname,
      external_identity_id,
      display_order
    )$new$;
  if (length(definition) - length(replace(definition, old_fragment, ''))) / length(old_fragment) <> 1 then
    raise exception 'Tournament registration display patch changed: save_tournament_team_children';
  end if;
  definition := replace(definition, old_fragment, new_fragment);
  old_fragment := $old$      btrim(coalesce(item->>'phone', '')),
      item_index$old$;
  new_fragment := $new$      btrim(coalesce(item->>'phone', '')),
      coalesce((select previous.value->>'nickname'
        from jsonb_array_elements(previous_players) previous(value)
        where (nullif(item->>'member_id','') is not null
          and previous.value->>'member_id' = item->>'member_id')
          or (nullif(item->>'member_id','') is null and previous.value->>'member_id' is null
            and nullif(btrim(item->>'email'),'') is not null
            and lower(btrim(previous.value->>'email')) = lower(btrim(item->>'email'))
            and public.normalize_member_identity(previous.value->>'first_name') = public.normalize_member_identity(item->>'first_name')
            and public.normalize_member_identity(previous.value->>'last_name') = public.normalize_member_identity(item->>'last_name'))
        limit 1), ''),
      (select (previous.value->>'external_identity_id')::uuid
        from jsonb_array_elements(previous_players) previous(value)
        join public.tournament_external_player_identities identity
          on identity.id = (previous.value->>'external_identity_id')::uuid
          and identity.source = 'pilotoki_registration' and identity.status = 'verified'
        where nullif(item->>'member_id','') is null and previous.value->>'member_id' is null
          and nullif(btrim(item->>'email'),'') is not null
          and lower(btrim(previous.value->>'email')) = lower(btrim(item->>'email'))
          and public.normalize_member_identity(previous.value->>'first_name') = public.normalize_member_identity(item->>'first_name')
          and public.normalize_member_identity(previous.value->>'last_name') = public.normalize_member_identity(item->>'last_name')
        limit 1),
      item_index$new$;
  if (length(definition) - length(replace(definition, old_fragment, ''))) / length(old_fragment) <> 1 then
    raise exception 'Tournament registration display patch changed: save_tournament_team_children';
  end if;
  definition := replace(definition, old_fragment, new_fragment);
  execute definition;
end;
$migration$;

do $migration$
declare
  definition text := replace(pg_get_functiondef('public.admin_replace_tournament_player(uuid,text,jsonb,text)'::regprocedure), chr(13), '');
  old_fragment text;
  new_fragment text;
begin
  old_fragment := $old$    external_identity_id = replacement_identity.id
  where player.id = old_player.id;$old$;
  new_fragment := $new$    external_identity_id = replacement_identity.id,
    nickname = ''
  where player.id = old_player.id;$new$;
  if (length(definition) - length(replace(definition, old_fragment, ''))) / length(old_fragment) <> 1 then
    raise exception 'Tournament registration display patch changed: admin_replace_tournament_player';
  end if;
  definition := replace(definition, old_fragment, new_fragment);
  execute definition;
end;
$migration$;

do $migration$
declare
  definition text := replace(pg_get_functiondef('public.get_tournament_rankings(uuid)'::regprocedure), chr(13), '');
  old_fragment text;
  new_fragment text;
begin
  old_fragment := $old$btrim(concat_ws(' ', player.first_name, player.last_name)),$old$;
  new_fragment := $new$coalesce(nullif(player.nickname, ''), btrim(concat_ws(' ', player.first_name, player.last_name))),$new$;
  if (length(definition) - length(replace(definition, old_fragment, ''))) / length(old_fragment) <> 1 then
    raise exception 'Tournament registration display patch changed: get_tournament_rankings';
  end if;
  definition := replace(definition, old_fragment, new_fragment);
  execute definition;
end;
$migration$;

do $migration$
declare
  definition text := replace(pg_get_functiondef('public.tournament_general_ranking_rows(uuid,uuid)'::regprocedure), chr(13), '');
  old_fragment text;
  new_fragment text;
begin
  old_fragment := $old$btrim(concat_ws(' ', player.first_name, player.last_name)),$old$;
  new_fragment := $new$coalesce(nullif(player.nickname, ''), btrim(concat_ws(' ', player.first_name, player.last_name))),$new$;
  if (length(definition) - length(replace(definition, old_fragment, ''))) / length(old_fragment) <> 1 then
    raise exception 'Tournament registration display patch changed: tournament_general_ranking_rows';
  end if;
  definition := replace(definition, old_fragment, new_fragment);
  execute definition;
end;
$migration$;

do $migration$
declare
  definition text := replace(pg_get_functiondef('public.get_my_tournament_statistics()'::regprocedure), chr(13), '');
  old_fragment text;
  new_fragment text;
begin
  old_fragment := $old$btrim(concat_ws(' ', player.first_name, player.last_name)),$old$;
  new_fragment := $new$coalesce(nullif(player.nickname, ''), btrim(concat_ws(' ', player.first_name, player.last_name))),$new$;
  if (length(definition) - length(replace(definition, old_fragment, ''))) / length(old_fragment) <> 1 then
    raise exception 'Tournament registration display patch changed: get_my_tournament_statistics';
  end if;
  definition := replace(definition, old_fragment, new_fragment);
  execute definition;
end;
$migration$;

do $migration$
declare
  definition text := replace(pg_get_functiondef('public.get_refereeing_workspace()'::regprocedure), chr(13), '');
  old_fragment text;
  new_fragment text;
begin
  old_fragment := $old$string_agg(concat_ws(' ',p.first_name,p.last_name),' / ' order by p.display_order)$old$;
  new_fragment := $new$string_agg(coalesce(nullif(p.nickname, ''), concat_ws(' ',p.first_name,p.last_name)),' / ' order by p.display_order)$new$;
  if (length(definition) - length(replace(definition, old_fragment, ''))) / length(old_fragment) <> 2 then
    raise exception 'Tournament registration display patch changed: get_refereeing_workspace';
  end if;
  definition := replace(definition, old_fragment, new_fragment);
  execute definition;
end;
$migration$;

do $migration$
declare
  definition text := replace(pg_get_functiondef('public.list_tournament_refereeing_matches()'::regprocedure), chr(13), '');
  old_fragment text;
  new_fragment text;
begin
  old_fragment := $old$string_agg(concat_ws(' ',p.first_name,p.last_name),' / ' order by p.display_order)$old$;
  new_fragment := $new$string_agg(coalesce(nullif(p.nickname, ''), concat_ws(' ',p.first_name,p.last_name)),' / ' order by p.display_order)$new$;
  if (length(definition) - length(replace(definition, old_fragment, ''))) / length(old_fragment) <> 2 then
    raise exception 'Tournament registration display patch changed: list_tournament_refereeing_matches';
  end if;
  definition := replace(definition, old_fragment, new_fragment);
  execute definition;
end;
$migration$;

do $migration$
declare
  definition text := replace(pg_get_functiondef('public.list_available_slots_v3(uuid,date,date)'::regprocedure), chr(13), '');
  old_fragment text;
  new_fragment text;
begin
  old_fragment := $old$string_agg(concat_ws(' ', upper(player.last_name), player.first_name), ' / ' order by player.display_order, player.id)$old$;
  new_fragment := $new$string_agg(coalesce(nullif(player.nickname, ''), concat_ws(' ', upper(player.last_name), player.first_name)), ' / ' order by player.display_order, player.id)$new$;
  if (length(definition) - length(replace(definition, old_fragment, ''))) / length(old_fragment) <> 2 then
    raise exception 'Tournament registration display patch changed: list_available_slots_v3';
  end if;
  definition := replace(definition, old_fragment, new_fragment);
  execute definition;
end;
$migration$;

do $migration$
declare
  definition text := replace(pg_get_functiondef('public.get_my_tournaments()'::regprocedure), chr(13), '');
  old_fragment text;
  new_fragment text;
begin
  old_fragment := $old$'first_name', player.first_name,$old$;
  new_fragment := $new$'nickname', player.nickname, 'first_name', player.first_name,$new$;
  if (length(definition) - length(replace(definition, old_fragment, ''))) / length(old_fragment) <> 1 then
    raise exception 'Tournament registration display patch changed: get_my_tournaments';
  end if;
  definition := replace(definition, old_fragment, new_fragment);
  old_fragment := $old$'first_name', opponent_player.first_name,$old$;
  new_fragment := $new$'nickname', opponent_player.nickname, 'first_name', opponent_player.first_name,$new$;
  if (length(definition) - length(replace(definition, old_fragment, ''))) / length(old_fragment) <> 1 then
    raise exception 'Tournament registration display patch changed: get_my_tournaments';
  end if;
  definition := replace(definition, old_fragment, new_fragment);
  execute definition;
end;
$migration$;

do $migration$
declare
  definition text := replace(pg_get_functiondef('public.admin_list_tournament_teams(uuid)'::regprocedure), chr(13), '');
  old_fragment text;
  new_fragment text;
begin
  old_fragment := $old$'first_name', player.first_name,$old$;
  new_fragment := $new$'nickname', player.nickname, 'first_name', player.first_name,$new$;
  if (length(definition) - length(replace(definition, old_fragment, ''))) / length(old_fragment) <> 1 then
    raise exception 'Tournament registration display patch changed: admin_list_tournament_teams';
  end if;
  definition := replace(definition, old_fragment, new_fragment);
  execute definition;
end;
$migration$;

do $migration$
declare
  definition text := replace(pg_get_functiondef('public.admin_list_tournament_teams_for_club(uuid,uuid)'::regprocedure), chr(13), '');
  old_fragment text;
  new_fragment text;
begin
  old_fragment := $old$'first_name', player.first_name,$old$;
  new_fragment := $new$'nickname', player.nickname, 'first_name', player.first_name,$new$;
  if (length(definition) - length(replace(definition, old_fragment, ''))) / length(old_fragment) <> 1 then
    raise exception 'Tournament registration display patch changed: admin_list_tournament_teams_for_club';
  end if;
  definition := replace(definition, old_fragment, new_fragment);
  execute definition;
end;
$migration$;

do $migration$
declare
  definition text := replace(pg_get_functiondef('public.admin_get_tournament_final_planning_workspace(uuid)'::regprocedure), chr(13), '');
  old_fragment text;
  new_fragment text;
begin
  old_fragment := $old$'first_name', player.first_name,$old$;
  new_fragment := $new$'nickname', player.nickname, 'first_name', player.first_name,$new$;
  if (length(definition) - length(replace(definition, old_fragment, ''))) / length(old_fragment) <> 1 then
    raise exception 'Tournament registration display patch changed: admin_get_tournament_final_planning_workspace';
  end if;
  definition := replace(definition, old_fragment, new_fragment);
  execute definition;
end;
$migration$;

do $migration$
declare
  definition text := replace(pg_get_functiondef('public.admin_get_tournament_planning_workspace(uuid)'::regprocedure), chr(13), '');
  old_fragment text;
  new_fragment text;
begin
  old_fragment := $old$'first_name', player.first_name,$old$;
  new_fragment := $new$'nickname', player.nickname, 'first_name', player.first_name,$new$;
  if (length(definition) - length(replace(definition, old_fragment, ''))) / length(old_fragment) <> 1 then
    raise exception 'Tournament registration display patch changed: admin_get_tournament_planning_workspace';
  end if;
  definition := replace(definition, old_fragment, new_fragment);
  execute definition;
end;
$migration$;

do $migration$
declare
  definition text := replace(pg_get_functiondef('public.admin_get_tournament_planning_workspace_for_club(uuid,uuid)'::regprocedure), chr(13), '');
  old_fragment text;
  new_fragment text;
begin
  old_fragment := $old$'first_name', player.first_name,$old$;
  new_fragment := $new$'nickname', player.nickname, 'first_name', player.first_name,$new$;
  if (length(definition) - length(replace(definition, old_fragment, ''))) / length(old_fragment) <> 1 then
    raise exception 'Tournament registration display patch changed: admin_get_tournament_planning_workspace_for_club';
  end if;
  definition := replace(definition, old_fragment, new_fragment);
  execute definition;
end;
$migration$;

do $migration$
declare
  definition text := replace(pg_get_functiondef('public.admin_get_tournament_pool_workspace(uuid)'::regprocedure), chr(13), '');
  old_fragment text;
  new_fragment text;
begin
  old_fragment := $old$'first_name', player.first_name,$old$;
  new_fragment := $new$'nickname', player.nickname, 'first_name', player.first_name,$new$;
  if (length(definition) - length(replace(definition, old_fragment, ''))) / length(old_fragment) <> 1 then
    raise exception 'Tournament registration display patch changed: admin_get_tournament_pool_workspace';
  end if;
  definition := replace(definition, old_fragment, new_fragment);
  execute definition;
end;
$migration$;

do $migration$
declare
  definition text := replace(pg_get_functiondef('public.admin_get_tournament_pool_workspace_v2_for_club(uuid,uuid)'::regprocedure), chr(13), '');
  old_fragment text;
  new_fragment text;
begin
  old_fragment := $old$'first_name', player.first_name,$old$;
  new_fragment := $new$'nickname', player.nickname, 'first_name', player.first_name,$new$;
  if (length(definition) - length(replace(definition, old_fragment, ''))) / length(old_fragment) <> 1 then
    raise exception 'Tournament registration display patch changed: admin_get_tournament_pool_workspace_v2_for_club';
  end if;
  definition := replace(definition, old_fragment, new_fragment);
  execute definition;
end;
$migration$;

do $migration$
declare
  definition text := replace(pg_get_functiondef('public.super_admin_get_planning_lab_workspace(uuid,uuid)'::regprocedure), chr(13), '');
  old_fragment text;
  new_fragment text;
begin
  old_fragment := $old$'first_name', player.first_name,$old$;
  new_fragment := $new$'nickname', player.nickname, 'first_name', player.first_name,$new$;
  if (length(definition) - length(replace(definition, old_fragment, ''))) / length(old_fragment) <> 1 then
    raise exception 'Tournament registration display patch changed: super_admin_get_planning_lab_workspace';
  end if;
  definition := replace(definition, old_fragment, new_fragment);
  execute definition;
end;
$migration$;

do $migration$
declare
  definition text := replace(pg_get_functiondef('public.tournament_team_busy_dates_for_team(uuid,uuid)'::regprocedure), chr(13), '');
  old_fragment text;
  new_fragment text;
begin
  old_fragment := $old$      on lp.member_id is not null
  ),$old$;
  new_fragment := $new$      on lp.member_id is not null
    union
    select n.play_date, 'Autre tournoi Pilotoki'::text
    from linked_players lp
    join public.tournament_external_player_identities identity
      on identity.id = lp.external_identity_id and identity.status = 'verified'
    join lateral pilotoki_private.tournament_network_partner_busy_dates(target_tournament_id, identity.profile_id) n
      on identity.profile_id is not null
  ),$new$;
  if (length(definition) - length(replace(definition, old_fragment, ''))) / length(old_fragment) <> 1 then
    raise exception 'Tournament registration display patch changed: tournament_team_busy_dates_for_team';
  end if;
  definition := replace(definition, old_fragment, new_fragment);
  execute definition;
end;
$migration$;

do $migration$
declare
  definition text := replace(pg_get_functiondef('public.update_my_tournament_team_finals_availability(uuid,uuid,jsonb)'::regprocedure), chr(13), '');
  old_fragment text;
  new_fragment text;
begin
  old_fragment := $old$    from public.tournaments t where t.id = target_tournament_id
    for update;$old$;
  new_fragment := $new$    from public.tournaments t where t.id = target_tournament_id
      and t.status in ('registrations_closed','pools_generated','pools_validated','planning_generated','planning_published','in_progress')
    for update;$new$;
  if (length(definition) - length(replace(definition, old_fragment, ''))) / length(old_fragment) <> 1 then
    raise exception 'Tournament registration display patch changed: update_my_tournament_team_finals_availability';
  end if;
  definition := replace(definition, old_fragment, new_fragment);
  old_fragment := $old$select count(distinct concat(value->>'date','|',value->>'starts_at','|',value->>'ends_at'))$old$;
  new_fragment := $new$select count(distinct row((value->>'date')::date, (value->>'starts_at')::time, (value->>'ends_at')::time))$new$;
  if (length(definition) - length(replace(definition, old_fragment, ''))) / length(old_fragment) <> 1 then
    raise exception 'Tournament registration display patch changed: update_my_tournament_team_finals_availability';
  end if;
  definition := replace(definition, old_fragment, new_fragment);
  execute definition;
end;
$migration$;

commit;
