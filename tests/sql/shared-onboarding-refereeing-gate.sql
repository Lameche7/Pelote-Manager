\set ON_ERROR_STOP on
-- Run after tournament gate. Four existing RPC bodies are installed from the
-- inspected production catalogue; other complex read/score paths use anchors
-- in contract doubles to exercise the patch without full competition schemas.
create schema volunteer_private;
create table public.club_members(id uuid primary key default gen_random_uuid(), club_id uuid, sport_player_id uuid, is_active boolean);
alter table public.profiles add column sport_player_id uuid;
create table public.tournament_matches(id uuid primary key, tournament_id uuid references public.tournaments(id));
create table public.fixture_referee_slots(match_id uuid, source_type text, club_id uuid, resource_id uuid, starts_at timestamptz, ends_at timestamptz);
create table public.referee_slot_assignments(
 club_id uuid,resource_id uuid,starts_at timestamptz,ends_at timestamptz,
 referee_profile_id uuid,assigned_by uuid,assigned_at timestamptz default now(),updated_at timestamptz default now(),
 unique(resource_id,starts_at)
);
create function public.admin_current_club_id() returns uuid language sql stable as $$
 select nullif(current_setting('fixture.referee_club',true),'')::uuid
$$;
create function public.refereeing_current_match_slot(target_source_type text,target_match_id uuid)
returns table(club_id uuid,resource_id uuid,starts_at timestamptz,ends_at timestamptz)
language sql stable as $$
 select s.club_id,s.resource_id,s.starts_at,s.ends_at from public.fixture_referee_slots s
 where s.source_type=target_source_type and s.match_id=target_match_id
$$;
create function public.is_verified_tournament_player(person uuid,tournament uuid)
returns boolean language sql stable as $$select false$$;
CREATE OR REPLACE FUNCTION public.admin_set_referee(target_source_type text, target_match_id uuid, target_profile_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare s record; current_club uuid := public.admin_current_club_id();
begin
 if auth.uid() is null or current_club is null
 or not public.has_club_permission(current_club,'championships.manage')
 then raise exception 'Accès refusé' using errcode='42501'; end if;
 select * into s from public.refereeing_current_match_slot(target_source_type,target_match_id);
 if not found or s.club_id <> current_club then
   raise exception 'Partie extérieure ou sans créneau' using errcode='42501';
 end if;
 if target_profile_id is not null and not (
   exists (
     select 1 from public.club_memberships cm
     where cm.profile_id = target_profile_id and cm.club_id = current_club
   )
   or exists (
     select 1 from public.profiles p
     join public.club_members m on m.sport_player_id = p.sport_player_id
     where p.id = target_profile_id and p.sport_player_id is not null
       and m.club_id = current_club and m.is_active
   )
   or (target_source_type = 'tournament' and exists (
     select 1 from public.tournament_matches tm
     where tm.id=target_match_id
       and public.is_verified_tournament_player(target_profile_id,tm.tournament_id)
   ))
 ) then raise exception 'Membre non disponible'; end if;
 perform pg_advisory_xact_lock(hashtextextended(s.resource_id::text||s.starts_at::text,0));
 if target_profile_id is null then
   delete from public.referee_slot_assignments a
   where a.resource_id=s.resource_id and a.starts_at=s.starts_at and a.club_id=s.club_id;
 else
   insert into public.referee_slot_assignments
     (club_id,resource_id,starts_at,ends_at,referee_profile_id,assigned_by,assigned_at)
   values(s.club_id,s.resource_id,s.starts_at,s.ends_at,target_profile_id,auth.uid(),now())
   on conflict (resource_id,starts_at) do update
   set referee_profile_id=excluded.referee_profile_id,
       assigned_by=excluded.assigned_by,assigned_at=now(),updated_at=now()
   where public.referee_slot_assignments.club_id=excluded.club_id
     and public.referee_slot_assignments.ends_at=excluded.ends_at;
   if not found then raise exception 'Conflit de créneau'; end if;
 end if;
end $function$;
CREATE OR REPLACE FUNCTION public.admin_set_tournament_referee_for_club(target_club_id uuid, target_match_id uuid, target_profile_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare s record; current_club uuid := target_club_id;
begin
 if not (auth.uid() is not null and target_club_id is not null and (coalesce(public.can_administer_club(target_club_id, 'tournaments.manage'),false) or coalesce(pilotoki_private.has_active_platform_lease(auth.uid(), target_club_id),false)))
 then raise exception 'Accès refusé' using errcode='42501'; end if;
 select * into s from public.refereeing_current_match_slot('tournament',target_match_id);
 if not found or s.club_id is distinct from current_club or not exists (select 1 from public.tournament_matches m join public.tournaments t on t.id=m.tournament_id where m.id=target_match_id and t.club_id=target_club_id) then
   raise exception 'Partie extérieure ou sans créneau' using errcode='42501';
 end if;
 if target_profile_id is not null and not (
   exists (
     select 1 from public.club_memberships cm
     where cm.profile_id = target_profile_id and cm.club_id = current_club
   )
   or exists (
     select 1 from public.profiles p
     join public.club_members m on m.sport_player_id = p.sport_player_id
     where p.id = target_profile_id and p.sport_player_id is not null
       and m.club_id = current_club and m.is_active
   )
   or ('tournament' = 'tournament' and exists (
     select 1 from public.tournament_matches tm
     where tm.id=target_match_id
       and public.is_verified_tournament_player(target_profile_id,tm.tournament_id)
   ))
 ) then raise exception 'Membre non disponible'; end if;
 perform pg_advisory_xact_lock(hashtextextended(s.resource_id::text||s.starts_at::text,0));
 if target_profile_id is null then
   delete from public.referee_slot_assignments a
   where a.resource_id=s.resource_id and a.starts_at=s.starts_at and a.club_id=s.club_id;
 else
   insert into public.referee_slot_assignments
     (club_id,resource_id,starts_at,ends_at,referee_profile_id,assigned_by,assigned_at)
   values(s.club_id,s.resource_id,s.starts_at,s.ends_at,target_profile_id,auth.uid(),now())
   on conflict (resource_id,starts_at) do update
   set referee_profile_id=excluded.referee_profile_id,
       assigned_by=excluded.assigned_by,assigned_at=now(),updated_at=now()
   where public.referee_slot_assignments.club_id=excluded.club_id
     and public.referee_slot_assignments.ends_at=excluded.ends_at;
   if not found then raise exception 'Conflit de créneau'; end if;
 end if;
end $function$;
CREATE OR REPLACE FUNCTION public.volunteer_for_refereeing(target_source_type text, target_match_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 s record;
 actor uuid := auth.uid();
begin
 if actor is null then
   raise exception 'Connexion requise' using errcode = '42501';
 end if;
 select * into s from public.refereeing_current_match_slot(target_source_type,target_match_id);
 if not found or not (
   exists (
     select 1 from public.club_memberships cm
     where cm.profile_id = actor and cm.club_id = s.club_id
   )
   or exists (
     select 1 from public.profiles p
     join public.club_members m on m.sport_player_id = p.sport_player_id
     where p.id = actor and p.sport_player_id is not null
       and m.club_id = s.club_id and m.is_active
   )
   or (target_source_type = 'tournament' and exists (
     select 1 from public.tournament_matches tm
     where tm.id = target_match_id
       and public.is_verified_tournament_player(actor,tm.tournament_id)
   ))
 ) then
   raise exception 'Arbitrage non disponible pour ce club' using errcode = '42501';
 end if;
 insert into public.referee_slot_assignments
   (club_id,resource_id,starts_at,ends_at,referee_profile_id,assigned_by)
 values (s.club_id,s.resource_id,s.starts_at,s.ends_at,actor,actor);
exception when unique_violation then
 raise exception 'Ce créneau possède déjà un arbitre.';
end $function$;
CREATE OR REPLACE FUNCTION public.withdraw_from_refereeing(target_source_type text, target_match_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare s record; actor uuid:=auth.uid();
begin
 if actor is null then raise exception 'Connexion requise' using errcode='42501'; end if;
 select * into s from public.refereeing_current_match_slot(target_source_type,target_match_id);
 if not found then raise exception 'Créneau indisponible'; end if;
 delete from public.referee_slot_assignments a
 where a.club_id=s.club_id and a.resource_id=s.resource_id
 and a.starts_at=s.starts_at and a.ends_at=s.ends_at
 and a.referee_profile_id=actor and a.assigned_by=actor;
 if not found then raise exception 'Vous ne pouvez pas retirer cet arbitrage.'; end if;
end $function$;
-- Preserve browser grants as in the actual mutation endpoints.
revoke all on function public.admin_set_referee(text,uuid,uuid),public.admin_set_tournament_referee_for_club(uuid,uuid,uuid),public.volunteer_for_refereeing(text,uuid),public.withdraw_from_refereeing(text,uuid) from public,anon;
grant execute on function public.admin_set_referee(text,uuid,uuid),public.admin_set_tournament_referee_for_club(uuid,uuid,uuid),public.volunteer_for_refereeing(text,uuid),public.withdraw_from_refereeing(text,uuid) to authenticated;
-- Minimal contract doubles with the original anchors.
create function public.referee_submit_championship_result(uuid,integer,integer) returns text language sql as $double$
 select $anchor$where ra.referee_profile_id=v_actor;$anchor$::text;
$double$;
create function public.referee_submit_tournament_result(uuid,jsonb) returns text language sql as $double$
 select $anchor$where ra.referee_profile_id=actor$anchor$::text;
$double$;
create function public.get_referee_tournament_score_context(uuid) returns text language sql as $double$
 select $anchor$where m.id=target_match_id and t.refereeing_enabled;$anchor$::text;
$double$;
create function public.get_refereeing_workspace() returns text language sql as $double$
 select $anchor$left join public.profiles pr on pr.id=ra.referee_profile_id;$anchor$::text;
$double$;
create function public.list_tournament_refereeing_matches() returns text language sql as $double$
 select $anchor$where (mp.play_date+mp.starts_at)>=$anchor$::text;
$double$;
create function public.list_tournament_referee_candidates_for_club(uuid) returns text language sql as $double$
 select $anchor$select case when (auth.uid()$anchor$::text;
$double$;
create function public.admin_set_tournament_refereeing(uuid,boolean) returns text language sql as $double$
 select $anchor$  update public.tournaments$anchor$::text;
$double$;
create function volunteer_private.require_referee_admin(uuid) returns text language sql as $double$
 select $anchor$  perform volunteer_private.require_admin(target_club_id);$anchor$::text;
$double$;
\ir ../../supabase/onboarding/06_business_shared_refereeing_gate.draft.sql
\ir ../../supabase/onboarding/06_business_shared_refereeing_gate.draft.sql
begin;
do $$
declare
  cid uuid:=(select id from public.clubs where slug='new-club');
  tid uuid:=(select id from public.tournaments where club_id=cid limit 1);
  person constant uuid:='00000000-0000-0000-0000-000000000012';
  legacy constant uuid:='00000000-0000-0000-0000-000000000001';
  tour uuid:=gen_random_uuid(); champ uuid:=gen_random_uuid();
  resource uuid:=gen_random_uuid();
  original jsonb:=(select modules from pilotoki_private.club_module_profiles where club_id=cid);
begin
  insert into public.tournament_matches values(tour,tid);
  insert into public.fixture_referee_slots values
    (tour,'tournament',cid,resource,now()+interval '1 hour',now()+interval '2 hours'),
    (champ,'championship',cid,resource,now()+interval '3 hours',now()+interval '4 hours');
  perform set_config('request.jwt.claim.sub',person::text,true);
  perform set_config('fixture.referee_club',cid::text,true);
  if not pilotoki_private.shared_refereeing_enabled(legacy,'tournament') or not pilotoki_private.shared_refereeing_enabled(legacy,'championship') then
    raise exception 'Legacy refereeing changed'; end if;
  update pilotoki_private.club_module_profiles set modules=original||'{"tournaments":true,"tournamentRefereeing":false,"championships":true}' where club_id=cid;
  if pilotoki_private.shared_refereeing_enabled(cid,'tournament') or not pilotoki_private.shared_refereeing_enabled(cid,'championship') then
    raise exception 'Module independence failed'; end if;
  begin perform public.volunteer_for_refereeing('tournament',tour); raise exception 'Disabled player signup'; exception when insufficient_privilege then null; end;
  begin perform public.admin_set_referee('tournament',tour,person); raise exception 'Disabled admin assignment'; exception when insufficient_privilege then null; end;
  begin perform public.admin_set_tournament_referee_for_club(cid,tour,person); raise exception 'Disabled scoped assignment'; exception when insufficient_privilege then null; end;
  perform public.volunteer_for_refereeing('championship',champ);
  if (select count(*) from public.referee_slot_assignments where club_id=cid)<>1 then raise exception 'Championship assignment missing'; end if;
  update pilotoki_private.club_module_profiles set modules=original||'{"tournaments":true,"tournamentRefereeing":true,"championships":false}' where club_id=cid;
  if not pilotoki_private.shared_refereeing_enabled(cid,'tournament') or pilotoki_private.shared_refereeing_enabled(cid,'championship') then raise exception 'Inverse independence failed'; end if;
  begin perform public.withdraw_from_refereeing('championship',champ); raise exception 'Disabled removal'; exception when insufficient_privilege then null; end;
  perform public.admin_set_tournament_referee_for_club(cid,tour,person);
  if (select count(*) from public.referee_slot_assignments where club_id=cid)<>2 then raise exception 'Existing referee removed'; end if;
  update pilotoki_private.club_module_profiles set modules=original||'{"tournaments":false,"tournamentRefereeing":true,"championships":false}' where club_id=cid;
  if pilotoki_private.shared_refereeing_enabled(cid,'tournament') then raise exception 'Parent bypass'; end if;
  if (select count(*) from public.referee_slot_assignments where club_id=cid)<>2 then raise exception 'History lost'; end if;
  update pilotoki_private.club_module_profiles set modules=original||'{"tournaments":true,"tournamentRefereeing":true,"championships":true}' where club_id=cid;
  perform public.withdraw_from_refereeing('championship',champ);
  perform public.admin_set_referee('tournament',tour,null);
  if exists(select 1 from public.referee_slot_assignments where club_id=cid) then raise exception 'Reactivation failed'; end if;
  if has_function_privilege('authenticated','pilotoki_private.shared_refereeing_enabled(uuid,text)','execute') then raise exception 'Private helper exposed'; end if;
end $$;
rollback;
