-- Read-only preflight BEFORE installing the volunteer module (2026-12-18).
-- Expected: zero rows. No user/club/notification records or credentials are read.
-- A blocker is not a request to apply a migration automatically.
with required_columns(schema_name,table_name,column_name,type_name) as (
  values
    ('auth', 'users', 'id', 'uuid'),
    ('auth', 'users', 'email', 'varchar'),
    ('auth', 'users', 'email_confirmed_at', 'timestamptz'),
    ('public', 'calendar_occupations', 'id', 'uuid'),
    ('public', 'calendar_occupations', 'resource_id', 'uuid'),
    ('public', 'calendar_occupations', 'starts_at', 'timestamptz'),
    ('public', 'calendar_occupations', 'ends_at', 'timestamptz'),
    ('public', 'calendar_occupations', 'cancelled_at', 'timestamptz'),
    ('public', 'championship_divisions', 'id', 'uuid'),
    ('public', 'championship_divisions', 'championship_id', 'uuid'),
    ('public', 'championship_match_reminder_events', 'match_id', 'uuid'),
    ('public', 'championship_match_reminder_events', 'communication_id', 'uuid'),
    ('public', 'championship_matches', 'id', 'uuid'),
    ('public', 'championship_matches', 'division_id', 'uuid'),
    ('public', 'championship_matches', 'team1_id', 'uuid'),
    ('public', 'championship_matches', 'team2_id', 'uuid'),
    ('public', 'championship_matches', 'status', 'championship_match_status'),
    ('public', 'championship_matches', 'score_team1', 'int4'),
    ('public', 'championship_matches', 'score_team2', 'int4'),
    ('public', 'championship_matches', 'score_raw', 'text'),
    ('public', 'championship_players', 'id', 'uuid'),
    ('public', 'championship_players', 'profile_id', 'uuid'),
    ('public', 'championship_players', 'link_status', 'championship_player_link_status'),
    ('public', 'championship_players', 'sport_player_id', 'uuid'),
    ('public', 'championship_team_players', 'team_id', 'uuid'),
    ('public', 'championship_team_players', 'player_id', 'uuid'),
    ('public', 'championships', 'id', 'uuid'),
    ('public', 'championships', 'status', 'championship_status'),
    ('public', 'club_communications', 'id', 'uuid'),
    ('public', 'club_communications', 'club_id', 'uuid'),
    ('public', 'club_communications', 'title', 'text'),
    ('public', 'club_communications', 'body', 'text'),
    ('public', 'club_communications', 'priority', 'communication_priority'),
    ('public', 'club_communications', 'status', 'communication_status'),
    ('public', 'club_communications', 'show_on_home', 'bool'),
    ('public', 'club_communications', 'published_at', 'timestamptz'),
    ('public', 'club_communications', 'expires_at', 'timestamptz'),
    ('public', 'club_communications', 'archived_at', 'timestamptz'),
    ('public', 'club_communications', 'created_by', 'uuid'),
    ('public', 'club_communications', 'updated_by', 'uuid'),
    ('public', 'club_communications', 'created_at', 'timestamptz'),
    ('public', 'club_communications', 'updated_at', 'timestamptz'),
    ('public', 'club_members', 'id', 'uuid'),
    ('public', 'club_members', 'club_id', 'uuid'),
    ('public', 'club_members', 'sport_player_id', 'uuid'),
    ('public', 'club_memberships', 'club_id', 'uuid'),
    ('public', 'club_memberships', 'profile_id', 'uuid'),
    ('public', 'club_memberships', 'role_id', 'uuid'),
    ('public', 'clubs', 'id', 'uuid'),
    ('public', 'clubs', 'name', 'text'),
    ('public', 'communication_audit_log', 'id', 'int8'),
    ('public', 'communication_audit_log', 'club_id', 'uuid'),
    ('public', 'communication_audit_log', 'communication_id', 'uuid'),
    ('public', 'communication_audit_log', 'action', 'text'),
    ('public', 'communication_audit_log', 'actor_id', 'uuid'),
    ('public', 'communication_audit_log', 'previous_data', 'jsonb'),
    ('public', 'communication_audit_log', 'new_data', 'jsonb'),
    ('public', 'communication_audit_log', 'created_at', 'timestamptz'),
    ('public', 'communication_deliveries', 'id', 'uuid'),
    ('public', 'communication_deliveries', 'communication_id', 'uuid'),
    ('public', 'communication_deliveries', 'club_id', 'uuid'),
    ('public', 'communication_deliveries', 'club_member_id', 'uuid'),
    ('public', 'communication_deliveries', 'profile_id_at_publication', 'uuid'),
    ('public', 'communication_deliveries', 'email_snapshot', 'text'),
    ('public', 'communication_deliveries', 'email_status', 'communication_email_status'),
    ('public', 'communication_deliveries', 'read_at', 'timestamptz'),
    ('public', 'communication_deliveries', 'created_at', 'timestamptz'),
    ('public', 'communication_deliveries', 'updated_at', 'timestamptz'),
    ('public', 'communication_deliveries', 'deleted_at', 'timestamptz'),
    ('public', 'event_resources', 'event_id', 'uuid'),
    ('public', 'event_resources', 'resource_id', 'uuid'),
    ('public', 'event_resources', 'calendar_occupation_id', 'uuid'),
    ('public', 'events', 'id', 'uuid'),
    ('public', 'events', 'club_id', 'uuid'),
    ('public', 'events', 'starts_at', 'timestamptz'),
    ('public', 'events', 'ends_at', 'timestamptz'),
    ('public', 'events', 'publication_status', 'event_publication_status'),
    ('public', 'events', 'archived_at', 'timestamptz'),
    ('public', 'permanent_slot_reminder_events', 'occurrence_id', 'uuid'),
    ('public', 'permanent_slot_reminder_events', 'communication_id', 'uuid'),
    ('public', 'profiles', 'id', 'uuid'),
    ('public', 'profiles', 'first_name', 'text'),
    ('public', 'profiles', 'last_name', 'text'),
    ('public', 'profiles', 'display_name', 'text'),
    ('public', 'profiles', 'member_id', 'uuid'),
    ('public', 'profiles', 'sport_player_id', 'uuid'),
    ('public', 'referee_slot_assignments', 'id', 'uuid'),
    ('public', 'referee_slot_assignments', 'club_id', 'uuid'),
    ('public', 'referee_slot_assignments', 'resource_id', 'uuid'),
    ('public', 'referee_slot_assignments', 'starts_at', 'timestamptz'),
    ('public', 'referee_slot_assignments', 'ends_at', 'timestamptz'),
    ('public', 'referee_slot_assignments', 'referee_profile_id', 'uuid'),
    ('public', 'referee_slot_assignments', 'legacy_assignment_id', 'uuid'),
    ('public', 'referee_slot_assignments', 'assigned_by', 'uuid'),
    ('public', 'referee_slot_assignments', 'assigned_at', 'timestamptz'),
    ('public', 'referee_slot_assignments', 'created_at', 'timestamptz'),
    ('public', 'referee_slot_assignments', 'updated_at', 'timestamptz'),
    ('public', 'reservable_resources', 'id', 'uuid'),
    ('public', 'reservable_resources', 'name', 'text'),
    ('public', 'reservable_resources', 'club_id', 'uuid'),
    ('public', 'reservation_payment_notification_events', 'payment_id', 'uuid'),
    ('public', 'reservation_payment_notification_events', 'communication_id', 'uuid'),
    ('public', 'reservations', 'resource_id', 'uuid'),
    ('public', 'reservations', 'status', 'reservation_status'),
    ('public', 'reservations', 'starts_at', 'timestamptz'),
    ('public', 'reservations', 'ends_at', 'timestamptz'),
    ('public', 'reservations', 'championship_match_id', 'uuid'),
    ('public', 'tournament_admin_reminder_events', 'tournament_id', 'uuid'),
    ('public', 'tournament_admin_reminder_events', 'communication_id', 'uuid'),
    ('public', 'tournament_external_player_identities', 'id', 'uuid'),
    ('public', 'tournament_external_player_identities', 'profile_id', 'uuid'),
    ('public', 'tournament_external_player_identities', 'status', 'text'),
    ('public', 'tournament_match_events', 'match_id', 'uuid'),
    ('public', 'tournament_match_events', 'event_id', 'uuid'),
    ('public', 'tournament_match_reminder_events', 'match_id', 'uuid'),
    ('public', 'tournament_match_reminder_events', 'communication_id', 'uuid'),
    ('public', 'tournament_match_results', 'match_id', 'uuid'),
    ('public', 'tournament_matches', 'id', 'uuid'),
    ('public', 'tournament_matches', 'tournament_id', 'uuid'),
    ('public', 'tournament_matches', 'team_a_id', 'uuid'),
    ('public', 'tournament_matches', 'team_b_id', 'uuid'),
    ('public', 'tournament_matches', 'phase', 'text'),
    ('public', 'tournament_notification_events', 'tournament_id', 'uuid'),
    ('public', 'tournament_notification_events', 'event_kind', 'text'),
    ('public', 'tournament_notification_events', 'communication_id', 'uuid'),
    ('public', 'tournament_reschedule_notification_events', 'request_id', 'uuid'),
    ('public', 'tournament_reschedule_notification_events', 'communication_id', 'uuid'),
    ('public', 'tournament_team_players', 'team_id', 'uuid'),
    ('public', 'tournament_team_players', 'member_id', 'uuid'),
    ('public', 'tournament_team_players', 'email', 'text'),
    ('public', 'tournament_team_players', 'external_identity_id', 'uuid'),
    ('public', 'tournament_teams', 'id', 'uuid'),
    ('public', 'tournament_teams', 'tournament_id', 'uuid'),
    ('public', 'tournament_teams', 'status', 'tournament_team_status'),
    ('public', 'tournaments', 'id', 'uuid'),
    ('public', 'tournaments', 'club_id', 'uuid'),
    ('public', 'tournaments', 'name', 'text'),
    ('public', 'tournaments', 'starts_on', 'date'),
    ('public', 'tournaments', 'ends_on', 'date'),
    ('public', 'tournaments', 'status', 'tournament_status'),
    ('public', 'tournaments', 'refereeing_enabled', 'bool'),
    ('public', 'club_role_permissions', 'role_id', 'uuid'),
    ('public', 'club_role_permissions', 'permission_key', 'text')
), required_functions(signature) as (
  values ('public.my_club_has_permission(uuid,text)'),
         ('public.profile_club_member_id(uuid,uuid)'),
         ('public.championship_match_effective_schedule(uuid)'),
         ('public.refereeing_current_match_slot(text,uuid)'),
         ('public.is_verified_tournament_player(uuid,uuid)'),
         ('public.list_my_notifications_v2()')
), blockers as (
  select 'column' as kind, r.schema_name||'.'||r.table_name||'.'||r.column_name as object,
    'Expected '||r.type_name||', found '||coalesce(c.udt_name,'missing') as detail
  from required_columns r left join information_schema.columns c
    on c.table_schema=r.schema_name and c.table_name=r.table_name and c.column_name=r.column_name
  where c.udt_name is distinct from r.type_name
  union all
  select 'function', signature, 'Missing prerequisite (check migrations)' from required_functions
  where to_regprocedure(signature) is null
  union all
  select 'permission guard', 'public.my_club_has_permission(uuid,text)', 'Implementation or grants differ from reviewed prerequisite'
  from pg_proc p where p.oid=to_regprocedure('public.my_club_has_permission(uuid,text)')
    and not coalesce((
      md5(p.prosrc)='05ba84d1878a0e0ec6252f8a49ebb7f7'
      and p.prorettype='boolean'::regtype and p.prosecdef and p.provolatile='s'
      and p.proconfig=array['search_path=""']
      and has_function_privilege('authenticated',p.oid,'execute')
      and not has_function_privilege('anon',p.oid,'execute')
    ),false)
  union all
  select 'notification routing', 'public.list_my_notifications_v2()', 'Existing implementation changed; review and rebase the route patch'
  from pg_proc where oid=to_regprocedure('public.list_my_notifications_v2()')
    and md5(prosrc)<>'ddce4f105b18e433fce3b014d20ca1b7'
  union all
  select 'collision','volunteer_private','Schema already exists' where to_regnamespace('volunteer_private') is not null
  union all
  select 'collision','public.volunteer_notification_routes','Table already exists' where to_regclass('public.volunteer_notification_routes') is not null
  union all
  select 'collision','public.'||p.proname,'RPC already exists' from pg_proc p
    join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='public' and p.proname in (
      'admin_assign_volunteer_shift',
      'admin_cancel_volunteer_shift',
      'admin_close_volunteer_availability_campaign',
      'admin_create_volunteer_event',
      'admin_create_volunteer_shift',
      'admin_decide_volunteer_exchange',
      'admin_publish_volunteer_team_plan',
      'admin_published_volunteer_team_status',
      'admin_relaunch_volunteer_availability',
      'admin_release_volunteer_referees',
      'admin_remove_volunteer_assignment',
      'admin_revoke_volunteer_grant',
      'admin_save_volunteer_team_draft',
      'admin_set_volunteer_availability_campaign',
      'admin_set_volunteer_grant',
      'admin_volunteer_availability',
      'admin_volunteer_exchanges',
      'admin_volunteer_planning',
      'admin_volunteer_print_snapshot',
      'admin_volunteer_referee_plan',
      'admin_volunteer_referee_batches',
      'admin_volunteer_team_draft',
      'admin_volunteer_workspace',
      'cancel_volunteer_exchange',
      'my_volunteer_access',
      'my_volunteer_availability',
      'my_volunteer_exchange_options',
      'my_volunteer_exchanges',
      'my_volunteer_missions',
      'reply_volunteer_exchange',
      'request_volunteer_exchange',
      'save_my_volunteer_availability'
    )
  union all
  select 'cron','pg_cron','Extension unavailable; do not activate notices' where not exists(select 1 from pg_extension where extname='pg_cron')
)
select * from blockers order by kind,object;
