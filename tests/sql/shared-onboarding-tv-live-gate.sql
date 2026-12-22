\set ON_ERROR_STOP on
-- Reduced TV schema exercises token lookup and the real module predicate;
-- complex TV payloads and broadcaster operations are contract doubles.
-- club_tv_settings is now initialized by the shared onboarding fixture.
create function public.get_public_tv_view_duration(target_token uuid)
returns integer language sql stable security definer set search_path='' as $body$
  select settings.view_duration_seconds
  from public.club_tv_settings as settings
  where settings.public_token = target_token
  limit 1;
$body$;
create function public.get_public_tv_display(target_token uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $body$
declare settings public.club_tv_settings;
begin
  select * into settings from public.club_tv_settings where public_token=target_token;
  if settings.club_id is null then return jsonb_build_object('status','invalid'); end if;
  if not settings.is_enabled then
    return jsonb_build_object('status','disabled');
  end if;
  return jsonb_build_object('status','ok');
end;
$body$;
create function public.admin_get_tv_settings() returns text language sql security definer as $double$
 select $anchor$  if not public.has_club_permission(club, 'settings.manage') then$anchor$::text;
$double$;
create function public.admin_rotate_tv_token() returns text language sql security definer as $double$
 select $anchor$  if not public.has_club_permission(club, 'settings.manage') then$anchor$::text;
$double$;
create function public.admin_save_tv_settings(jsonb) returns text language sql security definer as $double$
 select $anchor$  if not public.has_club_permission(club, 'settings.manage') then$anchor$::text;
$double$;
create function public.get_public_tv_media(uuid) returns text language sql security definer as $double$
 select $anchor$  if settings.club_id is null or not settings.is_enabled then$anchor$::text;
$double$;
create function public.get_public_tv_championship_slot_decorations(uuid) returns text language sql security definer as $double$
 select $anchor$where settings.public_token = target_token$anchor$::text;
$double$;
create function public.get_public_tv_tournament_slot_colors(uuid) returns text language sql security definer as $double$
 select $anchor$where settings.public_token = target_token$anchor$::text;
$double$;
create function public.list_public_tv_media(uuid) returns text language sql security definer as $double$
 select $anchor$where settings.public_token = target_token$anchor$::text;
$double$;
create function public.admin_get_club_live_settings() returns text language sql security definer as $double$
 select $anchor$ if not public.has_club_permission(target_club,'settings.manage') then$anchor$::text;
$double$;
create function public.admin_save_club_live_settings(jsonb) returns text language sql security definer as $double$
 select $anchor$ if not public.has_club_permission(target_club,'settings.manage') then$anchor$::text;
$double$;
create function public.admin_list_live_broadcasters(uuid) returns text language sql security definer as $double$
 select $anchor$if auth.uid() is null or not public.has_club_permission(p_club_id, 'settings.manage')$anchor$::text;
$double$;
create function public.admin_set_live_broadcaster(uuid,uuid,boolean,timestamptz,timestamptz) returns text language sql security definer as $double$
 select $anchor$if auth.uid() is null or not public.has_club_permission(p_club_id, 'settings.manage')$anchor$::text;
$double$;
create function public.get_my_live_broadcaster_access() returns text language sql security definer as $double$
 select $anchor$where b.profile_id = (select auth.uid())$anchor$::text;
$double$;
grant execute on function public.get_public_tv_display(uuid),public.get_public_tv_view_duration(uuid) to anon,authenticated;
\ir ../../supabase/onboarding/09_business_shared_tv_live_gate.draft.sql
\ir ../../supabase/onboarding/09_business_shared_tv_live_gate.draft.sql
begin;
do $test$
declare
  cid uuid:=(select id from public.clubs where slug='new-club');
  legacy constant uuid:='00000000-0000-0000-0000-000000000001';
  token uuid:=gen_random_uuid(); old_token uuid:=gen_random_uuid();
  original jsonb:=(select modules from pilotoki_private.club_module_profiles where club_id=cid);
  item record;
begin
  insert into public.club_tv_settings values(cid,token,true,45),(legacy,old_token,true,60)
  on conflict(club_id) do update set public_token=excluded.public_token,
    is_enabled=excluded.is_enabled,view_duration_seconds=excluded.view_duration_seconds;
  update pilotoki_private.club_module_profiles set modules=original||'{"tv":false,"live":false}' where club_id=cid;
  if public.get_public_tv_display(token)->>'status'<>'disabled'
    or public.get_public_tv_view_duration(token) is not null then
    raise exception 'Disabled TV token exposed data'; end if;
  if public.get_public_tv_display(old_token)->>'status'<>'ok'
    or public.get_public_tv_view_duration(old_token)<>60 then
    raise exception 'Legacy TV broken'; end if;
  update pilotoki_private.club_module_profiles set modules=original||'{"tv":true,"live":true}' where club_id=cid;
  if public.get_public_tv_display(token)->>'status'<>'ok'
    or public.get_public_tv_view_duration(token)<>45 then
    raise exception 'Reactivation failed'; end if;
  if pilotoki_private.legacy_live_club_allowed(cid)
    or pilotoki_private.legacy_live_club_allowed(null)
    or not pilotoki_private.legacy_live_club_allowed(legacy) then
    raise exception 'Shared YouTube access not isolated'; end if;
  if (select count(*) from public.club_tv_settings where public_token=token and is_enabled)<>1 then
    raise exception 'TV settings deleted or rewritten'; end if;
  if has_function_privilege('authenticated','pilotoki_private.legacy_live_club_allowed(uuid)','execute')
    or has_function_privilege('anon','pilotoki_private.legacy_live_club_allowed(uuid)','execute') then
    raise exception 'Private helper exposed'; end if;
  for item in select * from (values
    ('public.admin_get_tv_settings()','  if not pilotoki_private.shared_club_module_enabled(club,''tv'') or not public.has_club_permission(club, ''settings.manage'') then'),
    ('public.admin_rotate_tv_token()','  if not pilotoki_private.shared_club_module_enabled(club,''tv'') or not public.has_club_permission(club, ''settings.manage'') then'),
    ('public.admin_save_tv_settings(jsonb)','  if not pilotoki_private.shared_club_module_enabled(club,''tv'') or not public.has_club_permission(club, ''settings.manage'') then'),
    ('public.get_public_tv_display(uuid)','  if not settings.is_enabled or not pilotoki_private.shared_club_module_enabled(settings.club_id,''tv'') then'),
    ('public.get_public_tv_media(uuid)','  if settings.club_id is null or not settings.is_enabled or not pilotoki_private.shared_club_module_enabled(settings.club_id,''tv'') then'),
    ('public.get_public_tv_championship_slot_decorations(uuid)','where settings.public_token = target_token
    and pilotoki_private.shared_club_module_enabled(settings.club_id,''tv'')'),
    ('public.get_public_tv_tournament_slot_colors(uuid)','where settings.public_token = target_token
    and pilotoki_private.shared_club_module_enabled(settings.club_id,''tv'')'),
    ('public.get_public_tv_view_duration(uuid)','where settings.public_token = target_token
    and pilotoki_private.shared_club_module_enabled(settings.club_id,''tv'')'),
    ('public.list_public_tv_media(uuid)','where settings.public_token = target_token
    and pilotoki_private.shared_club_module_enabled(settings.club_id,''tv'')'),
    ('public.admin_get_club_live_settings()',' if not pilotoki_private.legacy_live_club_allowed(target_club) or not public.has_club_permission(target_club,''settings.manage'') then'),
    ('public.admin_save_club_live_settings(jsonb)',' if not pilotoki_private.legacy_live_club_allowed(target_club) or not public.has_club_permission(target_club,''settings.manage'') then'),
    ('public.admin_list_live_broadcasters(uuid)','if auth.uid() is null or not pilotoki_private.legacy_live_club_allowed(p_club_id) or not public.has_club_permission(p_club_id, ''settings.manage'')'),
    ('public.admin_set_live_broadcaster(uuid,uuid,boolean,timestamptz,timestamptz)','if auth.uid() is null or not pilotoki_private.legacy_live_club_allowed(p_club_id) or not public.has_club_permission(p_club_id, ''settings.manage'')'),
    ('public.get_my_live_broadcaster_access()','where b.profile_id = (select auth.uid())
    and pilotoki_private.legacy_live_club_allowed(b.club_id)')
  ) v(signature,replacement) loop
    if position(item.replacement in (select prosrc from pg_proc where oid=to_regprocedure(item.signature)))=0 then
      raise exception 'Guard not installed: %',item.signature; end if;
  end loop;
  perform set_config('fixture.tv_token',token::text,true);
end
$test$;
set local role anon;
do $anon$
begin
  if public.get_public_tv_display(current_setting('fixture.tv_token')::uuid)->>'status'<>'ok' then
    raise exception 'Public TV token no longer usable'; end if;
end
$anon$;
reset role;
rollback;
