create role anon;
create role authenticated;
create schema auth;
create schema pilotoki_private;
create function auth.uid() returns uuid language sql stable as $$
  select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid
$$;
grant usage on schema auth to authenticated;
create function public.fixture_id(n int) returns uuid language sql immutable as $$
  select ('00000000-0000-4000-8000-'||lpad(n::text,12,'0'))::uuid
$$;
create table auth.users(id uuid primary key,email text,email_confirmed_at timestamptz);
create table public.profiles(id uuid primary key,email text,first_name text,last_name text,display_name text,member_id uuid);
create table public.club_members(id uuid primary key,club_id uuid,first_name text,last_name text);
create table public.tournaments(id uuid primary key,club_id uuid);
create table public.tournament_series(id uuid primary key,tournament_id uuid,name text);
create table public.tournament_teams(id uuid primary key,tournament_id uuid,series_id uuid,status text,submitted_by uuid);
create table public.tournament_external_player_identities(
  id uuid primary key default gen_random_uuid(),source text,first_name text,last_name text,
  first_name_normalized text,last_name_normalized text,profile_id uuid,status text,
  verification_method text,verified_at timestamptz,verified_by uuid
);
create table public.tournament_team_players(
  id uuid primary key,team_id uuid,tournament_id uuid,member_id uuid,external_identity_id uuid,
  first_name text,last_name text,email text,role text,nickname text default '',display_order int
);
create table public.tournament_audit_log(tournament_id uuid,action text,payload jsonb,created_by uuid);
create function public.normalize_member_identity(value text) returns text language sql immutable as $$
  select lower(regexp_replace(coalesce(value,''),'[[:space:]]+','','g'))
$$;
create function public.admin_current_club_id() returns uuid language sql stable as $$
  select case when auth.uid()=public.fixture_id(1) then public.fixture_id(10) end
$$;
create function public.has_club_permission(club_id uuid,permission text) returns boolean language sql stable as $$
  select auth.uid()=public.fixture_id(1) and club_id=public.fixture_id(10) and permission='tournaments.manage'
$$;
create function public.can_administer_club(club_id uuid,permission text) returns boolean language sql stable as $$
  select public.has_club_permission(club_id,permission)
$$;
create function pilotoki_private.has_active_platform_lease(profile_id uuid,club_id uuid) returns boolean language sql stable as $$
  select profile_id=public.fixture_id(2) and club_id=public.fixture_id(10)
$$;
create function public.profile_club_member_id(profile_id uuid,club_id uuid) returns uuid language sql stable as $$
  select m.id from public.club_members m join public.profiles p on p.member_id=m.id
  where p.id=$1 and m.club_id=$2
$$;
create function public.admin_list_tournament_account_audit_for_club(club_id uuid,tournament_id uuid) returns jsonb language sql stable as $$
  select coalesce(jsonb_agg(jsonb_build_object('externalIdentityId',i.id,'firstName',i.first_name,'lastName',i.last_name,
    'status',case when i.status='verified' and i.profile_id is not null then 'recognized'
      when jsonb_array_length(c.items)>0 then 'probable' else 'unmatched' end,
    'participations',jsonb_build_array(jsonb_build_object('teamId',p.team_id)),
    'candidates',c.items)),
    '[]'::jsonb) from public.tournament_external_player_identities i
    join public.tournament_team_players p on p.external_identity_id=i.id
    cross join lateral (
      select coalesce(jsonb_agg(jsonb_build_object('id',pr.id,'firstName',pr.first_name,
        'lastName',pr.last_name,'emailConfirmed',u.email_confirmed_at is not null)), '[]'::jsonb) items
      from public.profiles pr join auth.users u on u.id=pr.id
      where i.profile_id is null and (
        (public.normalize_member_identity(pr.first_name)=i.first_name_normalized
          and public.normalize_member_identity(pr.last_name)=i.last_name_normalized)
        or lower(btrim(pr.email))=lower(btrim(p.email))
      )
    ) c
    where p.tournament_id=$2
$$;
create function public.admin_list_tournament_account_audit(tournament_id uuid) returns jsonb language sql stable as $$
  select public.admin_list_tournament_account_audit_for_club(public.admin_current_club_id(),tournament_id)
$$;
insert into public.tournaments values (public.fixture_id(20),public.fixture_id(10)),(public.fixture_id(21),public.fixture_id(11));
insert into public.tournament_series values (public.fixture_id(30),public.fixture_id(20),'Série 1'),(public.fixture_id(31),public.fixture_id(21),'Série 1');
insert into public.profiles values
  (public.fixture_id(100),'a@example.test','Alice','Durand','Alice',null),
  (public.fixture_id(101),'b@example.test','Bob','Martin','Bob',null),
  (public.fixture_id(102),'c@example.test','Charles','Autre','Charles',null),
  (public.fixture_id(103),'d@example.test','David','Nom','David',null),
  (public.fixture_id(104),'e@example.test','Elsa','Nom','Elsa',null),
  (public.fixture_id(105),'f@example.test','Elsa','Nom','Elsa 2',null);
insert into auth.users select id,email,case when id=public.fixture_id(101) then null else now() end from public.profiles;
insert into public.tournament_teams values
  (public.fixture_id(40),public.fixture_id(20),public.fixture_id(30),'accepted',public.fixture_id(100)),
  (public.fixture_id(41),public.fixture_id(20),public.fixture_id(30),'accepted',null),
  (public.fixture_id(42),public.fixture_id(20),public.fixture_id(30),'accepted',null),
  (public.fixture_id(43),public.fixture_id(21),public.fixture_id(31),'accepted',null),
  (public.fixture_id(44),public.fixture_id(20),public.fixture_id(30),'withdrawn',null);
insert into public.tournament_team_players(id,team_id,tournament_id,first_name,last_name,email,role,display_order) values
  (public.fixture_id(50),public.fixture_id(40),public.fixture_id(20),'Alice','Durand','a@example.test','front',0),
  (public.fixture_id(51),public.fixture_id(40),public.fixture_id(20),'Bob','Martin','b@example.test','back',1),
  (public.fixture_id(52),public.fixture_id(41),public.fixture_id(20),'Camille','Différent','c@example.test','front',0),
  (public.fixture_id(53),public.fixture_id(41),public.fixture_id(20),'David','Nom','new@example.test','back',1),
  (public.fixture_id(54),public.fixture_id(42),public.fixture_id(20),'Elsa','Nom','unknown@example.test','front',0),
  (public.fixture_id(55),public.fixture_id(42),public.fixture_id(20),'Personne','Inconnue','none@example.test','back',1),
  (public.fixture_id(56),public.fixture_id(43),public.fixture_id(21),'Alice','Durand','a@example.test','front',0),
  (public.fixture_id(57),public.fixture_id(44),public.fixture_id(20),'Retiré','Joueur','none@example.test','front',0);
create function public.get_my_tournament_registration_v3(target_tournament_id uuid) returns jsonb language sql stable as $$
  select jsonb_build_object('id',public.fixture_id(41),'players',(
    select jsonb_agg(jsonb_build_object('role',p.role,'email',p.email,'first_name',p.first_name,'last_name',p.last_name) order by p.display_order)
    from public.tournament_team_players p where p.team_id=public.fixture_id(41) and p.tournament_id=target_tournament_id
  ))
$$;
\ir ../../supabase/migrations/20261210145000_audit_native_tournament_accounts.sql

do $$ begin
  if has_function_privilege('anon','public.admin_list_tournament_account_audit_v2(uuid,uuid)','execute')
    or has_function_privilege('authenticated','pilotoki_private.native_tournament_account_candidates(uuid,uuid,uuid)','execute')
  then raise exception 'Excessive privileges'; end if;
end $$;

set role authenticated;
select set_config('request.jwt.claim.sub',public.fixture_id(1)::text,false);
do $$
declare
  audit jsonb;
  actual text;
begin
  audit := public.admin_list_tournament_account_audit_v2(public.fixture_id(20),public.fixture_id(10));
  if jsonb_array_length(audit)<>6 then raise exception 'Not all native participants included: %',audit; end if;
  foreach actual in array array['50:recognized','51:pending_confirmation','52:probable','53:probable','54:probable','55:unmatched'] loop
    if not exists (select 1 from jsonb_array_elements(audit) a
      where a->>'playerId'=public.fixture_id(split_part(actual,':',1)::int)::text
        and a->>'status'=split_part(actual,':',2))
    then raise exception 'Incorrect status %',actual; end if;
  end loop;
  if public.admin_list_tournament_account_audit_v2(public.fixture_id(20))<>audit then raise exception 'Unscoped admin mismatch'; end if;
  begin
    perform public.admin_list_tournament_account_audit_v2(public.fixture_id(21),public.fixture_id(10));
    raise exception 'Other club tournament visible';
  exception when sqlstate 'P0002' then null; end;
  begin
    perform public.admin_link_native_tournament_account(public.fixture_id(20),public.fixture_id(51),public.fixture_id(101),public.fixture_id(10));
    raise exception 'Unconfirmed account linked';
  exception when invalid_parameter_value then null; end;
  begin
    perform public.admin_link_native_tournament_account(public.fixture_id(20),public.fixture_id(55),public.fixture_id(100),public.fixture_id(10));
    raise exception 'Unrelated account linked';
  exception when invalid_parameter_value then null; end;
end $$;
reset role;
do $$ begin
  if exists(select 1 from public.tournament_external_player_identities) then raise exception 'Audit created identities'; end if;
end $$;
update auth.users set email_confirmed_at=now() where id=public.fixture_id(101);
set role authenticated;
select set_config('request.jwt.claim.sub',public.fixture_id(2)::text,false);
do $$
declare audit jsonb;
begin
  audit:=public.admin_list_tournament_account_audit_v2(public.fixture_id(20),public.fixture_id(10));
  if not exists(select 1 from jsonb_array_elements(audit) a where a->>'playerId'=public.fixture_id(51)::text and a->>'status'='recognized')
  then raise exception 'New confirmation not recognized'; end if;
  perform public.admin_link_native_tournament_account(public.fixture_id(20),public.fixture_id(53),public.fixture_id(103),public.fixture_id(10));
  audit:=public.admin_list_tournament_account_audit_v2(public.fixture_id(20),public.fixture_id(10));
  if jsonb_array_length(audit)<>6 then raise exception 'Manual linkage lost a participant'; end if;
  begin
    perform public.admin_link_native_tournament_account(public.fixture_id(20),public.fixture_id(53),public.fixture_id(103),public.fixture_id(10));
    raise exception 'Existing link overwritten';
  exception when sqlstate 'P0002' then null; end;
end $$;
select set_config('request.jwt.claim.sub',public.fixture_id(999)::text,false);
do $$ begin
  begin
    perform public.admin_list_tournament_account_audit_v2(public.fixture_id(20),public.fixture_id(10));
    raise exception 'Unauthorized audit allowed';
  exception when insufficient_privilege then null; end;
end $$;
reset role;
do $$ begin
  if (select count(*) from public.tournament_external_player_identities)<>1
    or (select count(*) from public.tournament_audit_log)<>1
    or not exists(select 1 from public.tournament_team_players p
      join public.tournament_external_player_identities i on i.id=p.external_identity_id
      where p.id=public.fixture_id(53) and p.email='new@example.test' and p.first_name='David'
        and i.profile_id=public.fixture_id(103) and i.status='verified')
  then raise exception 'Manual link scope or preservation failed'; end if;
end $$;

-- Manually associated accounts keep the original contact and must not be
-- preselected as a network account requiring that contact to be its login.
do $$ begin
  if public.get_my_tournament_registration_v4(public.fixture_id(20))#>>'{players,1,profile_id}' is not null
    or public.get_my_tournament_registration_v4(public.fixture_id(20))#>>'{players,1,email}' <> 'new@example.test'
  then raise exception 'Manual linkage would block a subsequent registration edit'; end if;
end $$;


-- Coverage uses the real production team-access predicate, not a mock
-- that treats a name match as permission.
CREATE OR REPLACE FUNCTION public.tournament_profile_is_linked_to_team(target_team_id uuid, target_profile_id uuid DEFAULT auth.uid())
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with actor as (
    select profile.id, profile.email
    from public.profiles as profile
    where profile.id = target_profile_id
  )
  select exists (
    select 1
    from public.tournament_teams as team
    join public.tournaments as tournament on tournament.id = team.tournament_id
    cross join actor
    where team.id = target_team_id
      and team.status in ('pending', 'accepted')
      and (
        team.submitted_by = actor.id
        or exists (
          select 1
          from public.tournament_team_players as player
          left join public.tournament_external_player_identities as identity
            on identity.id = player.external_identity_id
          where player.team_id = team.id
            and (
              (
                player.member_id is not null
                and player.member_id = public.profile_club_member_id(
                  actor.id,
                  tournament.club_id
                )
              )
              or (
                identity.status = 'verified'
                and identity.profile_id = actor.id
              )
              or (
                player.external_identity_id is null
                and nullif(btrim(actor.email), '') is not null
                and nullif(btrim(player.email), '') is not null
                and lower(btrim(player.email)) = lower(btrim(actor.email))
              )
            )
        )
      )
  );
$function$;
\ir ../../supabase/migrations/20261210152000_tournament_account_coverage.sql

insert into public.profiles values
  (public.fixture_id(106),'partner@example.test','Nicolas','Exemple','Nicolas',null),
  (public.fixture_id(107),'own@example.test','Christophe','Exemple','Christophe',null);
insert into auth.users select id,email,now() from public.profiles where id in (public.fixture_id(106),public.fixture_id(107));
insert into public.tournament_teams values
  (public.fixture_id(45),public.fixture_id(20),public.fixture_id(30),'accepted',public.fixture_id(106));
insert into public.tournament_team_players(id,team_id,tournament_id,first_name,last_name,email,role,display_order) values
  (public.fixture_id(58),public.fixture_id(45),public.fixture_id(20),'Nicolas','Exemple','partner@example.test','front',0),
  (public.fixture_id(59),public.fixture_id(45),public.fixture_id(20),'Christophe','Exemple','partner@example.test','back',1);

do $$ begin
  if has_function_privilege('anon','public.admin_list_tournament_account_audit_v3(uuid,uuid)','execute')
    or has_function_privilege('authenticated','pilotoki_private.native_tournament_account_candidates(uuid,uuid,uuid)','execute')
  then raise exception 'Coverage exposes unauthorized functions'; end if;
end $$;

set role authenticated;
select set_config('request.jwt.claim.sub',public.fixture_id(1)::text,false);
do $$
declare
  audit jsonb;
  candidate jsonb;
  stats jsonb;
begin
  audit:=public.admin_list_tournament_account_audit_v3(public.fixture_id(20),public.fixture_id(10));
  stats:=audit->'coverage';
  if stats->>'totalTeams'<>'4' or stats->>'coveredTeams'<>'3'
    or stats->>'totalParticipations'<>'8' or stats->>'coveredParticipations'<>'4'
    or stats->>'needsLink'<>'2'
  then raise exception 'Incorrect coverage %',stats; end if;
  select a into candidate from jsonb_array_elements(audit->'items') a
    where a->>'playerId'=public.fixture_id(59)::text;
  if candidate->>'sharedEmail'<>'true' or candidate->>'needsLink'<>'true'
    or candidate->'candidates'->0->>'id'<>public.fixture_id(107)::text
    or jsonb_array_length(candidate->'candidates')<>1
  then raise exception 'Partner account was suggested or exact identity missing %',candidate; end if;
  begin
    perform public.admin_link_native_tournament_account(public.fixture_id(20),public.fixture_id(59),public.fixture_id(106),public.fixture_id(10));
    raise exception 'Incorrect partner link allowed';
  exception when invalid_parameter_value then null; end;
  perform public.admin_link_native_tournament_account(public.fixture_id(20),public.fixture_id(59),public.fixture_id(107),public.fixture_id(10));
  stats:=public.admin_list_tournament_account_audit_v3(public.fixture_id(20),public.fixture_id(10))->'coverage';
  if stats->>'coveredTeams'<>'3' or stats->>'coveredParticipations'<>'5' or stats->>'needsLink'<>'1'
  then raise exception 'Coverage not updated after explicit link %',stats; end if;
  begin
    perform public.admin_list_tournament_account_audit_v3(public.fixture_id(21),public.fixture_id(10));
    raise exception 'Other club coverage visible';
  exception when sqlstate 'P0002' then null; end;
end $$;
select set_config('request.jwt.claim.sub',public.fixture_id(999)::text,false);
do $$ begin
  begin
    perform public.admin_list_tournament_account_audit_v3(public.fixture_id(20),public.fixture_id(10));
    raise exception 'Non-admin coverage visible';
  exception when insufficient_privilege then null; end;
end $$;
reset role;

-- A confirmed contact can represent an entire team without being a
-- recognized player. An unconfirmed contact must not count.
insert into public.profiles values
  (public.fixture_id(108),'contact@example.test','Contact','Tiers','Contact',null),
  (public.fixture_id(109),'pending@example.test','Contact','Nonconfirme','Pending',null);
insert into auth.users select id,email,case when id=public.fixture_id(108) then now() end
  from public.profiles where id in (public.fixture_id(108),public.fixture_id(109));
insert into public.tournament_teams values
  (public.fixture_id(46),public.fixture_id(20),public.fixture_id(30),'accepted',null),
  (public.fixture_id(47),public.fixture_id(20),public.fixture_id(30),'accepted',null);
insert into public.tournament_team_players(id,team_id,tournament_id,first_name,last_name,email,role,display_order) values
  (public.fixture_id(60),public.fixture_id(46),public.fixture_id(20),'Joueur','Six','contact@example.test','front',0),
  (public.fixture_id(61),public.fixture_id(46),public.fixture_id(20),'Joueur','Sept','unknown@example.test','back',1),
  (public.fixture_id(62),public.fixture_id(47),public.fixture_id(20),'Joueur','Huit','pending@example.test','front',0),
  (public.fixture_id(63),public.fixture_id(47),public.fixture_id(20),'Joueur','Neuf','unknown@example.test','back',1);
set role authenticated;
select set_config('request.jwt.claim.sub',public.fixture_id(1)::text,false);
do $$
declare audit jsonb; stats jsonb;
begin
  if not public.tournament_profile_is_linked_to_team(public.fixture_id(46),public.fixture_id(108))
  then raise exception 'Fixture contact does not have team access'; end if;
  audit:=public.admin_list_tournament_account_audit_v3(public.fixture_id(20),public.fixture_id(10));
  stats:=audit->'coverage';
  if stats->>'totalTeams'<>'6' or stats->>'coveredTeams'<>'4'
    or stats->>'totalParticipations'<>'12' or stats->>'coveredParticipations'<>'5'
  then raise exception 'Team access and player identity must be counted separately %',stats; end if;
  if not exists(select 1 from jsonb_array_elements(audit->'items') a
    where a->>'playerId'=public.fixture_id(60)::text and a->>'status'='probable')
  then raise exception 'Contact-only account incorrectly recognized as player'; end if;
end $$;
reset role;

-- Imported-only tournament: exact confirmed accounts without access are
-- actionable; unconfirmed, wrong-name and already-accessible accounts are not.
insert into public.tournaments values (public.fixture_id(22),public.fixture_id(10));
insert into public.tournament_series values (public.fixture_id(32),public.fixture_id(22),'Import');
insert into public.profiles values
  (public.fixture_id(110),'import@example.test','Import','Prioritaire','Import',null),
  (public.fixture_id(111),'existing@example.test','Import','Accessible','Import',null),
  (public.fixture_id(112),'unconfirmed@example.test','Import','Attente','Import',null),
  (public.fixture_id(113),'different@example.test','Contact','Different','Contact',null);
insert into auth.users select id,email,case when id<>public.fixture_id(112) then now() end
  from public.profiles where id in (public.fixture_id(110),public.fixture_id(111),public.fixture_id(112),public.fixture_id(113));
insert into public.tournament_teams values
  (public.fixture_id(48),public.fixture_id(22),public.fixture_id(32),'accepted',public.fixture_id(111)),
  (public.fixture_id(49),public.fixture_id(22),public.fixture_id(32),'accepted',null);
insert into public.tournament_external_player_identities(id,source,first_name,last_name,first_name_normalized,last_name_normalized,status) values
  (public.fixture_id(201),'errebot','Import','Prioritaire','import','prioritaire','unverified'),
  (public.fixture_id(202),'errebot','Import','Accessible','import','accessible','unverified'),
  (public.fixture_id(203),'errebot','Import','Attente','import','attente','unverified'),
  (public.fixture_id(204),'errebot','Import','Inconnu','import','inconnu','unverified');
insert into public.tournament_team_players(id,team_id,tournament_id,external_identity_id,first_name,last_name,email,role,display_order) values
  (public.fixture_id(64),public.fixture_id(48),public.fixture_id(22),public.fixture_id(201),'Import','Prioritaire','other@example.test','front',0),
  (public.fixture_id(65),public.fixture_id(48),public.fixture_id(22),public.fixture_id(202),'Import','Accessible','existing@example.test','back',1),
  (public.fixture_id(66),public.fixture_id(49),public.fixture_id(22),public.fixture_id(203),'Import','Attente','unconfirmed@example.test','front',0),
  (public.fixture_id(67),public.fixture_id(49),public.fixture_id(22),public.fixture_id(204),'Import','Inconnu','different@example.test','back',1);
set role authenticated;
select set_config('request.jwt.claim.sub',public.fixture_id(1)::text,false);
do $$
declare audit jsonb;
begin
  audit:=public.admin_list_tournament_account_audit_v3(public.fixture_id(22),public.fixture_id(10));
  if audit->'coverage'->>'needsLink'<>'1'
    or (select count(*) from jsonb_array_elements(audit->'items') a
      where a->>'needsLink'='true' and a->>'externalIdentityId'=public.fixture_id(201)::text)<>1
    or (select count(*) from jsonb_array_elements(audit->'items') a where a->>'needsLink'='false')<>3
  then raise exception 'Imported priority filter incorrect %',audit; end if;
end $$;
reset role;
update public.tournament_external_player_identities set status='verified',profile_id=public.fixture_id(110)
  where id=public.fixture_id(201);
set role authenticated;
select set_config('request.jwt.claim.sub',public.fixture_id(1)::text,false);
do $$ begin
  if public.admin_list_tournament_account_audit_v3(public.fixture_id(22),public.fixture_id(10))->'coverage'->>'needsLink'<>'0'
  then raise exception 'Imported priority count not cleared after verification'; end if;
end $$;
reset role;

-- Compare the complete audit before and after the performance migration,
-- including all native/imported fixtures and the coverage counters.
select set_config('request.jwt.claim.sub',public.fixture_id(1)::text,false);
create temp table audit_before_optimization as
  select n,public.admin_list_tournament_account_audit_v3(public.fixture_id(n),public.fixture_id(10)) as payload
  from (values (20),(22)) as fixtures(n);
\ir ../../supabase/migrations/20261210160000_optimize_tournament_account_audit.sql
do $$ begin
  if exists(select 1 from audit_before_optimization b
    where b.payload is distinct from public.admin_list_tournament_account_audit_v3(public.fixture_id(b.n),public.fixture_id(10)))
  then raise exception 'Optimized audit changed results'; end if;
end $$;
drop table audit_before_optimization;

-- A partner may own two accounts, with their secondary email stored on the
-- other player's row. Exclude both confirmed and unconfirmed partner accounts
-- from suggestions and reject explicit manual linking to the wrong player.
\ir ../../supabase/migrations/20261210161000_exclude_partner_duplicate_accounts.sql
insert into public.tournaments values (public.fixture_id(23),public.fixture_id(10));
insert into public.tournament_series values (public.fixture_id(33),public.fixture_id(23),'Partenaires');
insert into public.profiles values
  (public.fixture_id(114),'primary@example.test','Christian','Partenaire','Christian',null),
  (public.fixture_id(115),'secondary@example.test','Christian','Partenaire','Christian 2',null),
  (public.fixture_id(116),'realplayer@example.test','Stef','Joueur','Stef',null);
insert into auth.users select id,email,case when id<>public.fixture_id(115) then now() end
  from public.profiles where id in (public.fixture_id(114),public.fixture_id(115),public.fixture_id(116));
insert into public.tournament_teams values
  (public.fixture_id(70),public.fixture_id(23),public.fixture_id(33),'accepted',public.fixture_id(114));
insert into public.tournament_team_players(id,team_id,tournament_id,first_name,last_name,email,role,display_order) values
  (public.fixture_id(71),public.fixture_id(70),public.fixture_id(23),'Stef','Joueur','secondary@example.test','front',0),
  (public.fixture_id(72),public.fixture_id(70),public.fixture_id(23),'Christian','Partenaire','primary@example.test','back',1);
set role authenticated;
select set_config('request.jwt.claim.sub',public.fixture_id(1)::text,false);
do $$
declare audit jsonb; candidates jsonb;
begin
  candidates:=public.admin_search_native_tournament_account_candidates(public.fixture_id(23),public.fixture_id(71),public.fixture_id(10),'');
  if jsonb_array_length(candidates)<>1 or candidates->0->>'id'<>public.fixture_id(116)::text
  then raise exception 'Wrong partner proposed or correct player excluded %',candidates; end if;
  audit:=public.admin_list_tournament_account_audit_v3(public.fixture_id(23),public.fixture_id(10));
  if audit->'coverage'->>'coveredTeams'<>'1' or audit->'coverage'->>'needsLink'<>'1'
  then raise exception 'Partner exclusion changed team coverage or priority %',audit; end if;
end $$;
reset role;
update auth.users set email_confirmed_at=now() where id=public.fixture_id(115);
set role authenticated;
select set_config('request.jwt.claim.sub',public.fixture_id(1)::text,false);
do $$ begin
  if jsonb_array_length(public.admin_search_native_tournament_account_candidates(public.fixture_id(23),public.fixture_id(71),public.fixture_id(10),'secondary@example.test'))<>0
  then raise exception 'Confirmed duplicate partner suggested'; end if;
  begin
    perform public.admin_link_native_tournament_account(public.fixture_id(23),public.fixture_id(71),public.fixture_id(115),public.fixture_id(10));
    raise exception 'Confirmed duplicate partner linked to wrong player';
  exception when invalid_parameter_value then null; end;
  perform public.admin_link_native_tournament_account(public.fixture_id(23),public.fixture_id(71),public.fixture_id(116),public.fixture_id(10));
  if public.admin_list_tournament_account_audit_v3(public.fixture_id(23),public.fixture_id(10))->'coverage'->>'coveredParticipations'<>'2'
  then raise exception 'Correct player link failed'; end if;
end $$;
reset role;
