begin;
-- Execute RPCs as the actual browser role, not the database owner.
set local role authenticated;
do $$
declare
  a constant uuid := '00000000-0000-0000-0000-000000000001';
  b constant uuid := '00000000-0000-0000-0000-000000000002';
  admin_a constant uuid := '20000000-0000-0000-0000-000000000001';
  admin_b constant uuid := '20000000-0000-0000-0000-000000000002';
  player_a constant uuid := '20000000-0000-0000-0000-000000000003';
  player_b constant uuid := '20000000-0000-0000-0000-000000000004';
  outside_user constant uuid := '20000000-0000-0000-0000-000000000006';
  tour_a constant uuid := '50000000-0000-0000-0000-000000000001';
  tour_b constant uuid := '50000000-0000-0000-0000-000000000002';
  event_a uuid;
  event_b uuid;
  grant_a uuid;
  grant_b uuid;
  grant_outside uuid;
  workspace jsonb;
begin
  perform set_config('request.jwt.claim.sub',player_a::text,true);
  if public.my_volunteer_access() <> '[]'::jsonb then raise exception 'Undesignated player has access'; end if;
  begin
    perform public.admin_volunteer_workspace(a);
    raise exception 'Player can access admin workspace' using errcode='XX000';
  exception when insufficient_privilege then null; end;
  begin
    perform public.admin_set_volunteer_grant(a, player_a, null, null, array['Bar']);
    raise exception 'Player can self-designate' using errcode='XX000';
  exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub',admin_a::text,true);
  workspace := public.admin_volunteer_workspace(a);
  if workspace->'candidates' @> jsonb_build_array(jsonb_build_object('id',player_b))
    or workspace->'tournaments' @> jsonb_build_array(jsonb_build_object('id',tour_b)) then
    raise exception 'Foreign club leaked'; end if;
  begin
    perform public.admin_volunteer_workspace(b);
    raise exception 'Foreign workspace exposed' using errcode='XX000';
  exception when insufficient_privilege then null; end;
  begin
    perform public.admin_create_volunteer_event(a,tour_b,'wrong',current_date,current_date+1);
    raise exception 'Foreign tournament accepted' using errcode='XX000';
  exception when insufficient_privilege then null; end;
  event_a := public.admin_create_volunteer_event(a,tour_a,'Finales A',current_date,current_date+2);
  grant_a := public.admin_set_volunteer_grant(a,player_a,null,null,array['Bar','Cuisine']);
  if public.admin_set_volunteer_grant(a,player_a,null,null,array['Bar']) <> grant_a then raise exception 'Duplicate grant'; end if;
  grant_outside := public.admin_set_volunteer_grant(a,null,'outside@test.local',event_a,array['Accueil']);
  begin
    perform public.admin_set_volunteer_grant(a,player_b,null,null,array['Bar']);
    raise exception 'Unrelated profile ID accepted' using errcode='XX000';
  exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub',admin_b::text,true);
  event_b := public.admin_create_volunteer_event(b,tour_b,'Finales B',current_date,current_date+2);
  grant_b := public.admin_set_volunteer_grant(b,player_b,null,event_b,array['Arbitrage']);
  begin
    perform public.admin_set_volunteer_grant(b,player_b,null,event_a,array['Bar']);
    raise exception 'Cross-club event accepted' using errcode='XX000';
  exception when insufficient_privilege then null; end;
  begin
    perform public.admin_revoke_volunteer_grant(b,grant_a);
    raise exception 'Cross-club revocation accepted' using errcode='XX000';
  exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub',player_a::text,true);
  if jsonb_array_length(public.my_volunteer_access()) <> 1 or not public.my_volunteer_access() @> jsonb_build_array(jsonb_build_object('club_id',a,'posts',array['Bar'])) then raise exception 'Incorrect personal access'; end if;
  perform set_config('request.jwt.claim.sub',outside_user::text,true);
  if not public.my_volunteer_access() @> jsonb_build_array(jsonb_build_object('event_id',event_a,'club_id',a)) then raise exception 'Unlicensed account missing'; end if;
  begin
    perform public.admin_revoke_volunteer_grant(a,grant_a);
    raise exception 'Volunteer has administrative rights' using errcode='XX000';
  exception when insufficient_privilege then null; end;
  begin
    perform 1 from volunteer_private.access_grants;
    raise exception 'Private table is exposed' using errcode='XX000';
  exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub',admin_a::text,true);
  perform public.admin_revoke_volunteer_grant(a,grant_outside);
  perform set_config('request.jwt.claim.sub',outside_user::text,true);
  if public.my_volunteer_access() <> '[]'::jsonb then raise exception 'Revoked account still sees access'; end if;
  perform set_config('request.jwt.claim.sub',player_b::text,true);
  if not public.my_volunteer_access() @> jsonb_build_array(jsonb_build_object('club_id',b,'id',grant_b)) then raise exception 'Unrelated club affected'; end if;
end $$;
reset role;
-- Expiration without requiring a cron job. Seed past event directly as fixture owner.
update volunteer_private.events set starts_on=current_date-2, ends_on=current_date-1 where title='Finales B';
set local role authenticated;
select set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000004',true);
do $$ begin if public.my_volunteer_access() <> '[]'::jsonb then raise exception 'Expired volunteer grant is still active'; end if; end $$;
reset role;
set local role anon;
do $$ begin
  begin perform public.my_volunteer_access(); raise exception 'Anonymous invocation accepted' using errcode='XX000';
  exception when insufficient_privilege then null; end;
end $$;
rollback;
