-- CI only; communication records are transactional and no push webhook is installed.
begin;
select set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000002',true);
do $check$
declare
 c uuid := '00000000-0000-0000-0000-000000000002';
 s uuid := '70000000-0000-0000-0000-000000000002';
 admin_b uuid := '20000000-0000-0000-0000-000000000002';
 player_b uuid := '20000000-0000-0000-0000-000000000004';
 member_b uuid := '40000000-0000-0000-0000-000000000004';
 member_a uuid := '40000000-0000-0000-0000-000000000003';
 t uuid; ti uuid; tp uuid; tl uuid; td uuid; ts uuid; team uuid;
 n integer;
begin
 insert into public.club_role_permissions values ('10000000-0000-0000-0000-000000000002','tournaments.manage') on conflict do nothing;
 insert into public.club_member_seasons(club_member_id,club_season_id,is_licensed) values(member_b,s,true);
 insert into public.tournaments(club_id,season_id,name,status,starts_on,ends_on,registration_opens_at,registration_closes_at)
 values(c,s,'Audience external CI','preparation',current_date+2,current_date+8,now()-interval '1 hour',now()+interval '1 day') returning id into t;
 if not exists(select 1 from public.tournaments where id=t and audience='external' and network_opening_notification and audience_opening_managed) then raise exception 'Wrong defaults'; end if;
 begin
  perform public.admin_set_tournament_audience(t,'external',false);
  raise exception 'Local administrator changed network policy';
 exception when insufficient_privilege then null; end;
 update public.tournaments set status='registrations_open' where id=t;
 select count(*) into n from public.profiles;
 if pilotoki_private.publish_tournament_audience_opening(t)<>n then raise exception 'Network audience incomplete'; end if;
 if pilotoki_private.publish_tournament_audience_opening(t)<>0 then raise exception 'Duplicate notification'; end if;
 insert into public.tournaments(club_id,season_id,name,status,starts_on,ends_on,registration_opens_at,registration_closes_at)
 values(c,s,'Audience internal CI','preparation',current_date+2,current_date+8,now()-interval '1 hour',now()+interval '1 day') returning id into ti;
 perform public.admin_set_tournament_audience(ti,'internal',null);
 update public.tournaments set status='registrations_open' where id=ti;
 if pilotoki_private.publish_tournament_audience_opening(ti)<>1 then raise exception 'Internal audience incorrect'; end if;
 if not exists(select 1 from public.communication_deliveries d join public.tournament_notification_events e on e.communication_id=d.communication_id where e.tournament_id=ti and d.profile_id_at_publication=player_b) then raise exception 'Licensed player omitted'; end if;
 insert into public.tournament_series(tournament_id,name,capacity,enabled) values(ti,'CI',8,true) returning id into ts;
 insert into public.tournament_teams(tournament_id,series_id,status,contact_email,contact_phone) values(ti,ts,'pending','audience@example.test','0600000001') returning id into team;
 begin
  insert into public.tournament_team_players(team_id,tournament_id,member_id,role,first_name,last_name,display_order) values(team,ti,member_a,'front','CI','Outside',0);
  raise exception 'External player accepted';
 exception when insufficient_privilege then null; end;
 insert into public.tournament_team_players(team_id,tournament_id,member_id,role,first_name,last_name,display_order) values(team,ti,member_b,'front','CI','Inside',0);
 insert into public.tournaments(club_id,season_id,name,status,starts_on,ends_on,registration_opens_at,registration_closes_at)
 values(c,s,'Audience private CI','registrations_open',current_date+2,current_date+8,now()-interval '1 hour',now()+interval '1 day') returning id into tp;
 perform public.admin_set_tournament_registration_access(tp,'locked','Audience-CI-code',null);
 if pilotoki_private.publish_tournament_audience_opening(tp)<>0 then raise exception 'Private opening broadcast'; end if;
 perform public.admin_set_tournament_registration_access(tp,'temporary',null,now()+interval '1 hour');
 update pilotoki_private.tournament_registration_access set opens_public_at=now()-interval '1 second' where tournament_id=tp;
 if pilotoki_private.publish_tournament_audience_opening(tp)<>n then raise exception 'Public opening not broadcast'; end if;
 insert into public.tournaments(club_id,season_id,name,status,starts_on,ends_on,registration_opens_at,registration_closes_at,audience_opening_managed)
 values(c,s,'Legacy CI','registrations_open',current_date+2,current_date+8,now()-interval '1 hour',now()+interval '1 day',false) returning id into tl;
 if pilotoki_private.publish_tournament_audience_opening(tl)<>0 then raise exception 'Retroactive broadcast'; end if;
 perform set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000003',true);
 if pilotoki_private.tournament_visible_to_current_actor(ti) or not pilotoki_private.tournament_visible_to_current_actor(t) then raise exception 'Outsider visibility incorrect'; end if;
 perform set_config('request.jwt.claim.sub',player_b::text,true);
 if not pilotoki_private.tournament_visible_to_current_actor(ti) then raise exception 'Licensed member visibility denied'; end if;
 if has_function_privilege('authenticated','pilotoki_private.publish_tournament_audience_opening(uuid)','EXECUTE') then raise exception 'Publisher exposed'; end if;
end $check$;
rollback;
