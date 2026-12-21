-- BUSINESS only. Install after 03. Preserve legacy TV and Live behavior.
-- Do not expand authorization to the shared YouTube channel.
begin;
create or replace function pilotoki_private.legacy_live_club_allowed(target_club_id uuid)
returns boolean language sql stable set search_path=''
as $gate$
  select target_club_id is not null
    and exists(select 1 from public.clubs where id=target_club_id)
    and not exists(select 1 from pilotoki_private.shared_club_onboardings where club_id=target_club_id)
    and pilotoki_private.shared_club_module_enabled(target_club_id,'live');
$gate$;
revoke all on function pilotoki_private.legacy_live_club_allowed(uuid) from public,anon,authenticated,service_role;

-- Preserve existing token verification, identity, ownership, ACLs and bodies.
do $patch$
declare
  item record;
  fn oid;
  definition text;
  source_body text;
begin
  for item in select * from (values
    ('public.admin_get_tv_settings()','  if not public.has_club_permission(club, ''settings.manage'') then','  if not pilotoki_private.shared_club_module_enabled(club,''tv'') or not public.has_club_permission(club, ''settings.manage'') then'),
    ('public.admin_rotate_tv_token()','  if not public.has_club_permission(club, ''settings.manage'') then','  if not pilotoki_private.shared_club_module_enabled(club,''tv'') or not public.has_club_permission(club, ''settings.manage'') then'),
    ('public.admin_save_tv_settings(jsonb)','  if not public.has_club_permission(club, ''settings.manage'') then','  if not pilotoki_private.shared_club_module_enabled(club,''tv'') or not public.has_club_permission(club, ''settings.manage'') then'),
    ('public.get_public_tv_display(uuid)','  if not settings.is_enabled then','  if not settings.is_enabled or not pilotoki_private.shared_club_module_enabled(settings.club_id,''tv'') then'),
    ('public.get_public_tv_media(uuid)','  if settings.club_id is null or not settings.is_enabled then','  if settings.club_id is null or not settings.is_enabled or not pilotoki_private.shared_club_module_enabled(settings.club_id,''tv'') then'),
    ('public.get_public_tv_championship_slot_decorations(uuid)','where settings.public_token = target_token','where settings.public_token = target_token
    and pilotoki_private.shared_club_module_enabled(settings.club_id,''tv'')'),
    ('public.get_public_tv_tournament_slot_colors(uuid)','where settings.public_token = target_token','where settings.public_token = target_token
    and pilotoki_private.shared_club_module_enabled(settings.club_id,''tv'')'),
    ('public.get_public_tv_view_duration(uuid)','where settings.public_token = target_token','where settings.public_token = target_token
    and pilotoki_private.shared_club_module_enabled(settings.club_id,''tv'')'),
    ('public.list_public_tv_media(uuid)','where settings.public_token = target_token','where settings.public_token = target_token
    and pilotoki_private.shared_club_module_enabled(settings.club_id,''tv'')'),
    ('public.admin_get_club_live_settings()',' if not public.has_club_permission(target_club,''settings.manage'') then',' if not pilotoki_private.legacy_live_club_allowed(target_club) or not public.has_club_permission(target_club,''settings.manage'') then'),
    ('public.admin_save_club_live_settings(jsonb)',' if not public.has_club_permission(target_club,''settings.manage'') then',' if not pilotoki_private.legacy_live_club_allowed(target_club) or not public.has_club_permission(target_club,''settings.manage'') then'),
    ('public.admin_list_live_broadcasters(uuid)','if auth.uid() is null or not public.has_club_permission(p_club_id, ''settings.manage'')','if auth.uid() is null or not pilotoki_private.legacy_live_club_allowed(p_club_id) or not public.has_club_permission(p_club_id, ''settings.manage'')'),
    ('public.admin_set_live_broadcaster(uuid,uuid,boolean,timestamptz,timestamptz)','if auth.uid() is null or not public.has_club_permission(p_club_id, ''settings.manage'')','if auth.uid() is null or not pilotoki_private.legacy_live_club_allowed(p_club_id) or not public.has_club_permission(p_club_id, ''settings.manage'')'),
    ('public.get_my_live_broadcaster_access()','where b.profile_id = (select auth.uid())','where b.profile_id = (select auth.uid())
    and pilotoki_private.legacy_live_club_allowed(b.club_id)')
  ) v(signature,anchor,replacement) loop
    fn:=to_regprocedure(item.signature);
    if fn is null then raise exception 'Missing RPC: %',item.signature; end if;
    select pg_get_functiondef(p.oid),replace(p.prosrc,chr(13),'')
      into definition,source_body from pg_proc p where p.oid=fn and p.prosecdef;
    if not found then raise exception 'Unexpected RPC security: %',item.signature; end if;
    if position(item.replacement in source_body)>0 then continue; end if;
    if cardinality(string_to_array(source_body,item.anchor))<>2 then
      raise exception 'Unexpected RPC anchor: %',item.signature; end if;
    execute replace(replace(definition,chr(13),''),item.anchor,item.replacement);
  end loop;
end
$patch$;
commit;
