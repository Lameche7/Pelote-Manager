-- BUSINESS only; install after 11. Scope calendar management and swaps
-- without granting new table privileges. Retain all original match checks.
begin;
do $patch$
declare
 item record; fn oid; definition text; body text;
begin
 for item in select * from (values
   (0,'public.admin_delete_calendar_block(uuid)','not public.is_profile_admin()','not exists(select 1 from public.get_my_club_access() scoped_access where scoped_access.club_id=public.admin_current_club_id() and ''settings.manage''=any(scoped_access.permission_keys) and ''reservations.manage''=any(scoped_access.permission_keys))'),
   (1,'public.admin_update_calendar_block(uuid,text)','not public.is_profile_admin()','not exists(select 1 from public.get_my_club_access() scoped_access where scoped_access.club_id=public.admin_current_club_id() and ''settings.manage''=any(scoped_access.permission_keys) and ''reservations.manage''=any(scoped_access.permission_keys))'),
   (2,'public.admin_list_calendar_blocks()','not public.is_profile_admin()','not exists(select 1 from public.get_my_club_access() scoped_access where scoped_access.club_id=public.admin_current_club_id() and ''settings.manage''=any(scoped_access.permission_keys) and ''reservations.manage''=any(scoped_access.permission_keys))'),
   (3,'public.admin_slot_exchange_candidates(uuid,timestamptz,timestamptz)','not public.is_profile_admin()','not exists(select 1 from public.get_my_club_access() scoped_access where scoped_access.club_id=public.admin_current_club_id() and ''settings.manage''=any(scoped_access.permission_keys) and ''reservations.manage''=any(scoped_access.permission_keys))'),
   (4,'public.admin_slot_exchange_candidates(uuid,timestamptz,timestamptz)','  if range_end <= range_start','  if not public.admin_scoped_resource_access(target_resource_id) then raise exception ''Terrain hors club'' using errcode=''42501''; end if;
  if range_end <= range_start'),
   (5,'public.admin_exchange_reservation_slots(uuid,uuid)','not public.is_profile_admin()','not exists(select 1 from public.get_my_club_access() scoped_access where scoped_access.club_id=public.admin_current_club_id() and ''settings.manage''=any(scoped_access.permission_keys) and ''reservations.manage''=any(scoped_access.permission_keys))'),
   (6,'public.admin_exchange_reservation_slots(uuid,uuid)','  if a.starts_at <= now() or b.starts_at <= now()','  if not public.admin_scoped_resource_access(a.resource_id) or not public.admin_scoped_resource_access(b.resource_id)
    or (select club_id from public.reservable_resources where id=a.resource_id) is distinct from public.admin_current_club_id()
    or (select club_id from public.reservable_resources where id=b.resource_id) is distinct from public.admin_current_club_id()
    or not pilotoki_private.shared_club_module_enabled(public.admin_current_club_id(),''reservations'') then
    raise exception ''Échange hors club ou module désactivé'' using errcode=''42501'';
  end if;
  if a.starts_at <= now() or b.starts_at <= now()'),
   (7,'public.admin_exchange_calendar_occupations(uuid,uuid)','not public.is_profile_admin()','not exists(select 1 from public.get_my_club_access() scoped_access where scoped_access.club_id=public.admin_current_club_id() and ''settings.manage''=any(scoped_access.permission_keys) and ''reservations.manage''=any(scoped_access.permission_keys))'),
   (8,'public.admin_exchange_calendar_occupations(uuid,uuid)',' if a_kind=''unsupported'' or b_kind=''unsupported'' then',' if not public.admin_scoped_resource_access(a.resource_id) or not public.admin_scoped_resource_access(b.resource_id) then
   raise exception ''Échange hors club'' using errcode=''42501'';
 end if;
 if ((a_kind=''tournament'' or b_kind=''tournament'') and not (
   pilotoki_private.shared_club_module_enabled(public.admin_current_club_id(),''tournaments'')
   and pilotoki_private.shared_club_module_enabled(public.admin_current_club_id(),''tournamentPlanning'')
   and public.has_club_permission(public.admin_current_club_id(),''tournaments.manage'')
 )) then raise exception ''Planning tournoi désactivé'' using errcode=''42501''; end if;
 if (a_kind=''reservation'' and not public.admin_scoped_reservation_access(a.reservation_id))
    or (b_kind=''reservation'' and not public.admin_scoped_reservation_access(b.reservation_id)) then
   raise exception ''Réservation hors club ou module désactivé'' using errcode=''42501'';
 end if;
 if a_kind=''unsupported'' or b_kind=''unsupported'' then'),
   (9,'public.admin_publish_slot_exchange_notifications(uuid)','not public.is_profile_admin()','not exists(select 1 from public.get_my_club_access() scoped_access where scoped_access.club_id=public.admin_current_club_id() and ''settings.manage''=any(scoped_access.permission_keys) and ''reservations.manage''=any(scoped_access.permission_keys))'),
   (10,'public.admin_publish_slot_exchange_notifications(uuid)','if not exists (select 1 from public.admin_slot_exchange_audit a where a.id = target_exchange_id) then','if not exists (select 1 from public.admin_slot_exchange_audit a where a.id = target_exchange_id
    and public.admin_scoped_occupation_access(a.first_occupation_id)
    and public.admin_scoped_occupation_access(a.second_occupation_id)) then'),
   (11,'public.admin_publish_slot_exchange_notifications(uuid)','  for entry in','  if not pilotoki_private.shared_club_module_enabled(public.admin_current_club_id(),''communication'') then
    return 0; -- Keep pending notifications; never mark them sent.
  end if;
  for entry in')
 ) v(sequence,signature,anchor,replacement) order by sequence loop
   fn:=to_regprocedure(item.signature);
   if fn is null then raise exception 'Missing RPC: %',item.signature; end if;
   select replace(pg_get_functiondef(p.oid),chr(13),''),replace(p.prosrc,chr(13),'')
     into definition,body from pg_proc p where p.oid=fn and p.prosecdef;
   if not found then raise exception 'Unexpected RPC security: %',item.signature; end if;
   if position(item.replacement in body)>0 then continue; end if;
   if cardinality(string_to_array(body,item.anchor))<>2 then
     raise exception 'Unexpected RPC anchor: %',item.signature;
   end if;
   execute replace(definition,item.anchor,item.replacement);
 end loop;
end
$patch$;
commit;
