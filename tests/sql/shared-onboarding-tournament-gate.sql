\set ON_ERROR_STOP on
-- Runs after shared-onboarding-permission-gate.sql, in the disposable database.
-- The two boolean RPCs below are exercised with real data; the larger RPCs
-- are minimal contract doubles to exercise the exact signature/body patch.
-- They do NOT simulate the full planning or registration engines.
create table public.tournaments(
 id uuid primary key, club_id uuid not null references public.clubs(id),
 status text not null, registration_opens_at timestamptz, registration_closes_at timestamptz
);
create function public.can_administer_club(target_club_id uuid, required_permission text)
returns boolean language sql stable as $$
 select public.has_club_permission(target_club_id,required_permission)
$$;
create function pilotoki_private.has_active_platform_lease(actor uuid,target_club_id uuid)
returns boolean language sql stable as $$
 select false
$$;
create function public.admin_get_tournament_planning_workspace(target_tournament_id uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
begin
  if auth.uid() is null then raise exception 'Original authorization' using errcode='42501'; end if;
  return '{"original":true}'::jsonb;
end;
$$;
revoke all on function public.admin_get_tournament_planning_workspace(uuid) from public,anon;
grant execute on function public.admin_get_tournament_planning_workspace(uuid) to authenticated;
create function public.admin_get_tournament_planning_workspace_for_club(target_club_id uuid,target_tournament_id uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
begin
  if auth.uid() is null then raise exception 'Original authorization' using errcode='42501'; end if;
  return '{"original":true}'::jsonb;
end;
$$;
revoke all on function public.admin_get_tournament_planning_workspace_for_club(uuid,uuid) from public,anon;
grant execute on function public.admin_get_tournament_planning_workspace_for_club(uuid,uuid) to authenticated;
create function public.admin_save_tournament_planning(target_tournament_id uuid,payload jsonb) returns void
language plpgsql security definer set search_path='' as $$
begin
  if auth.uid() is null then raise exception 'Original authorization' using errcode='42501'; end if;
  return;
end;
$$;
revoke all on function public.admin_save_tournament_planning(uuid,jsonb) from public,anon;
grant execute on function public.admin_save_tournament_planning(uuid,jsonb) to authenticated;
create function public.admin_save_tournament_planning_for_club(target_club_id uuid,target_tournament_id uuid,payload jsonb) returns void
language plpgsql security definer set search_path='' as $$
begin
  if auth.uid() is null then raise exception 'Original authorization' using errcode='42501'; end if;
  return;
end;
$$;
revoke all on function public.admin_save_tournament_planning_for_club(uuid,uuid,jsonb) from public,anon;
grant execute on function public.admin_save_tournament_planning_for_club(uuid,uuid,jsonb) to authenticated;
create function public.admin_publish_tournament_planning(target_tournament_id uuid) returns integer
language plpgsql security definer set search_path='' as $$
begin
  if auth.uid() is null then raise exception 'Original authorization' using errcode='42501'; end if;
  return 7;
end;
$$;
revoke all on function public.admin_publish_tournament_planning(uuid) from public,anon;
grant execute on function public.admin_publish_tournament_planning(uuid) to authenticated;
create function public.admin_publish_tournament_planning_priority(target_tournament_id uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
begin
  if auth.uid() is null then raise exception 'Original authorization' using errcode='42501'; end if;
  return '{"original":true}'::jsonb;
end;
$$;
revoke all on function public.admin_publish_tournament_planning_priority(uuid) from public,anon;
grant execute on function public.admin_publish_tournament_planning_priority(uuid) to authenticated;
create function public.admin_unpublish_tournament_planning(target_tournament_id uuid) returns integer
language plpgsql security definer set search_path='' as $$
begin
  if auth.uid() is null then raise exception 'Original authorization' using errcode='42501'; end if;
  return 7;
end;
$$;
revoke all on function public.admin_unpublish_tournament_planning(uuid) from public,anon;
grant execute on function public.admin_unpublish_tournament_planning(uuid) to authenticated;
create function public.admin_get_tournament_final_full_planning_workspace(target_tournament_id uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
begin
  if auth.uid() is null then raise exception 'Original authorization' using errcode='42501'; end if;
  return '{"original":true}'::jsonb;
end;
$$;
revoke all on function public.admin_get_tournament_final_full_planning_workspace(uuid) from public,anon;
grant execute on function public.admin_get_tournament_final_full_planning_workspace(uuid) to authenticated;
create function public.admin_get_tournament_final_planning_workspace(target_tournament_id uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
begin
  if auth.uid() is null then raise exception 'Original authorization' using errcode='42501'; end if;
  return '{"original":true}'::jsonb;
end;
$$;
revoke all on function public.admin_get_tournament_final_planning_workspace(uuid) from public,anon;
grant execute on function public.admin_get_tournament_final_planning_workspace(uuid) to authenticated;
create function public.admin_prepare_tournament_final_planning_grid(target_tournament_id uuid) returns integer
language plpgsql security definer set search_path='' as $$
begin
  if auth.uid() is null then raise exception 'Original authorization' using errcode='42501'; end if;
  return 7;
end;
$$;
revoke all on function public.admin_prepare_tournament_final_planning_grid(uuid) from public,anon;
grant execute on function public.admin_prepare_tournament_final_planning_grid(uuid) to authenticated;
create function public.admin_save_tournament_final_full_planning(target_tournament_id uuid,payload jsonb) returns integer
language plpgsql security definer set search_path='' as $$
begin
  if auth.uid() is null then raise exception 'Original authorization' using errcode='42501'; end if;
  return 7;
end;
$$;
revoke all on function public.admin_save_tournament_final_full_planning(uuid,jsonb) from public,anon;
grant execute on function public.admin_save_tournament_final_full_planning(uuid,jsonb) to authenticated;
create function public.admin_save_tournament_final_planning(target_tournament_id uuid,payload jsonb) returns integer
language plpgsql security definer set search_path='' as $$
begin
  if auth.uid() is null then raise exception 'Original authorization' using errcode='42501'; end if;
  return 7;
end;
$$;
revoke all on function public.admin_save_tournament_final_planning(uuid,jsonb) from public,anon;
grant execute on function public.admin_save_tournament_final_planning(uuid,jsonb) to authenticated;
create function public.save_my_tournament_registration(target_tournament_id uuid,payload jsonb) returns uuid
language plpgsql security definer set search_path='' as $$
begin
  if auth.uid() is null then raise exception 'Original authorization' using errcode='42501'; end if;
  return target_tournament_id;
end;
$$;
revoke all on function public.save_my_tournament_registration(uuid,jsonb) from public,anon;
grant execute on function public.save_my_tournament_registration(uuid,jsonb) to authenticated;
create function public.save_my_tournament_registration_v2(target_tournament_id uuid,payload jsonb) returns uuid
language plpgsql security definer set search_path='' as $$
begin
  if auth.uid() is null then raise exception 'Original authorization' using errcode='42501'; end if;
  return target_tournament_id;
end;
$$;
revoke all on function public.save_my_tournament_registration_v2(uuid,jsonb) from public,anon;
grant execute on function public.save_my_tournament_registration_v2(uuid,jsonb) to authenticated;
create function public.save_my_tournament_registration_v3(target_tournament_id uuid,payload jsonb) returns uuid
language plpgsql security definer set search_path='' as $$
begin
  if auth.uid() is null then raise exception 'Original authorization' using errcode='42501'; end if;
  return target_tournament_id;
end;
$$;
revoke all on function public.save_my_tournament_registration_v3(uuid,jsonb) from public,anon;
grant execute on function public.save_my_tournament_registration_v3(uuid,jsonb) to authenticated;
create function public.save_my_tournament_registration_v4(target_tournament_id uuid,payload jsonb) returns uuid
language plpgsql security definer set search_path='' as $$
begin
  if auth.uid() is null then raise exception 'Original authorization' using errcode='42501'; end if;
  return target_tournament_id;
end;
$$;
revoke all on function public.save_my_tournament_registration_v4(uuid,jsonb) from public,anon;
grant execute on function public.save_my_tournament_registration_v4(uuid,jsonb) to authenticated;
create function public.save_my_tournament_registration_v5(target_tournament_id uuid,payload jsonb) returns uuid
language plpgsql security definer set search_path='' as $$
begin
  if auth.uid() is null then raise exception 'Original authorization' using errcode='42501'; end if;
  return target_tournament_id;
end;
$$;
revoke all on function public.save_my_tournament_registration_v5(uuid,jsonb) from public,anon;
grant execute on function public.save_my_tournament_registration_v5(uuid,jsonb) to authenticated;
create function public.admin_set_tournament_registration_access(target_tournament_id uuid,access_mode text,access_code text,public_at timestamptz) returns void
language plpgsql security definer set search_path='' as $$
begin
  if auth.uid() is null then raise exception 'Original authorization' using errcode='42501'; end if;
  return;
end;
$$;
revoke all on function public.admin_set_tournament_registration_access(uuid,text,text,timestamptz) from public,anon;
grant execute on function public.admin_set_tournament_registration_access(uuid,text,text,timestamptz) to authenticated;
-- Match the existing ACLs for the two central predicates.
create function public.tournament_registration_is_open(target_tournament_id uuid)
returns boolean language sql stable security definer as $$select false$$;
revoke all on function public.tournament_registration_is_open(uuid) from public,anon,authenticated;
grant execute on function public.tournament_registration_is_open(uuid) to service_role;
create function public.can_manage_tournament_planning_for_club(target_club_id uuid)
returns boolean language sql stable security definer as $$select false$$;
revoke all on function public.can_manage_tournament_planning_for_club(uuid) from public,anon;
grant execute on function public.can_manage_tournament_planning_for_club(uuid) to authenticated;
\ir ../../supabase/onboarding/05_business_shared_tournament_gate.draft.sql
-- Idempotence: applying it again must not duplicate guards.
\ir ../../supabase/onboarding/05_business_shared_tournament_gate.draft.sql
do $$
declare
  cid uuid := (select id from public.clubs where slug='new-club');
  tid uuid := gen_random_uuid();
  legacy_tid uuid := gen_random_uuid();
  legacy uuid := '00000000-0000-0000-0000-000000000001';
  original jsonb := (select modules from pilotoki_private.club_module_profiles where club_id=cid);
  item record;
  statement text;
begin
  insert into public.tournaments values
    (tid,cid,'registrations_open',now()-interval '1 hour',now()+interval '1 hour'),
    (legacy_tid,legacy,'registrations_open',now()-interval '1 hour',now()+interval '1 hour');
  perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000012',true);
  if has_function_privilege('authenticated','public.tournament_registration_is_open(uuid)','execute')
    or has_function_privilege('anon','public.can_manage_tournament_planning_for_club(uuid)','execute') then
    raise exception 'Central predicate ACL changed';
  end if;
  update pilotoki_private.club_module_profiles set modules=original||'{"tournaments":true,"registrations":false,"tournamentPlanning":false}' where club_id=cid;
  if public.tournament_registration_is_open(tid) or public.can_manage_tournament_planning_for_club(cid) then
    raise exception 'Disabled central predicate allowed'; end if;
  if not public.tournament_registration_is_open(legacy_tid) or not public.has_club_permission(cid,'tournaments.manage') then
    raise exception 'Legacy registration or parent tournament capability broken'; end if;
  for item in select * from (values
    ('admin_get_tournament_planning_workspace','uuid','tournamentPlanning'),
    ('admin_get_tournament_planning_workspace_for_club','uuid,uuid','tournamentPlanning'),
    ('admin_save_tournament_planning','uuid,jsonb','tournamentPlanning'),
    ('admin_save_tournament_planning_for_club','uuid,uuid,jsonb','tournamentPlanning'),
    ('admin_publish_tournament_planning','uuid','tournamentPlanning'),
    ('admin_publish_tournament_planning_priority','uuid','tournamentPlanning'),
    ('admin_unpublish_tournament_planning','uuid','tournamentPlanning'),
    ('admin_get_tournament_final_full_planning_workspace','uuid','tournamentPlanning'),
    ('admin_get_tournament_final_planning_workspace','uuid','tournamentPlanning'),
    ('admin_prepare_tournament_final_planning_grid','uuid','tournamentPlanning'),
    ('admin_save_tournament_final_full_planning','uuid,jsonb','tournamentPlanning'),
    ('admin_save_tournament_final_planning','uuid,jsonb','tournamentPlanning'),
    ('save_my_tournament_registration','uuid,jsonb','registrations'),
    ('save_my_tournament_registration_v2','uuid,jsonb','registrations'),
    ('save_my_tournament_registration_v3','uuid,jsonb','registrations'),
    ('save_my_tournament_registration_v4','uuid,jsonb','registrations'),
    ('save_my_tournament_registration_v5','uuid,jsonb','registrations'),
    ('admin_set_tournament_registration_access','uuid,text,text,timestamptz','registrations')
  ) v(name,args,module_key) loop
    statement:=case item.args
      when 'uuid,uuid' then format('select public.%I(%L::uuid,%L::uuid)',item.name,cid,tid)
      when 'uuid,uuid,jsonb' then format('select public.%I(%L::uuid,%L::uuid, %L::jsonb)',item.name,cid,tid,'{}')
      when 'uuid,jsonb' then format('select public.%I(%L::uuid,%L::jsonb)',item.name,tid,'{}')
      when 'uuid,text,text,timestamptz' then format('select public.%I(%L::uuid,%L,null,null)',item.name,tid,'free')
      else format('select public.%I(%L::uuid)',item.name,tid) end;
    begin
      execute statement;
      raise exception 'Disabled RPC allowed: %',item.name;
    exception when insufficient_privilege then null; end;
  end loop;
  update pilotoki_private.club_module_profiles set modules=original||'{"tournaments":true,"registrations":true,"tournamentPlanning":false}' where club_id=cid;
  if not public.tournament_registration_is_open(tid) or public.can_manage_tournament_planning_for_club(cid)
    or public.save_my_tournament_registration_v5(tid,'{}')<>tid then raise exception 'Independent registrations failed'; end if;
  update pilotoki_private.club_module_profiles set modules=original||'{"tournaments":true,"registrations":false,"tournamentPlanning":true}' where club_id=cid;
  if public.tournament_registration_is_open(tid) or not public.can_manage_tournament_planning_for_club(cid)
    or public.admin_publish_tournament_planning(tid)<>7 then raise exception 'Independent planning failed'; end if;
  update pilotoki_private.club_module_profiles set modules=original||'{"tournaments":false,"registrations":true,"tournamentPlanning":true}' where club_id=cid;
  if public.tournament_registration_is_open(tid) or public.can_manage_tournament_planning_for_club(cid) then
    raise exception 'Child modules bypassed disabled parent'; end if;
  update pilotoki_private.club_module_profiles set modules=original where club_id=cid;
  perform set_config('request.jwt.claim.sub','',true);
  if public.can_manage_tournament_planning_for_club(cid) then raise exception 'Unauthenticated planning allowed'; end if;
  begin
    perform public.admin_publish_tournament_planning(legacy_tid);
    raise exception 'Original authentication was bypassed';
  exception when insufficient_privilege then null; end;
end $$;
