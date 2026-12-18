-- Existing notifications must preserve their routes, visibility and ordering
-- after installing the volunteer module. All IDs are synthetic.
begin;
create temporary table expected_routes(id uuid primary key, title text, url text);
insert into expected_routes values
 ('ab000000-0000-0000-0000-000000000001','Championship','/mon-espace/championnats?match=ac000000-0000-0000-0000-000000000001'),
 ('ab000000-0000-0000-0000-000000000002','Payment','/reservations/paiement-part?paymentId=ac000000-0000-0000-0000-000000000001'),
 ('ab000000-0000-0000-0000-000000000003','Permanent slot','/mon-espace/creneaux-permanents'),
 ('ab000000-0000-0000-0000-000000000004','Reschedule','/mon-espace/tournois'),
 ('ab000000-0000-0000-0000-000000000005','Admin','/admin/tournois'),
 ('ab000000-0000-0000-0000-000000000006','Match','/mon-espace/tournois?match=ac000000-0000-0000-0000-000000000001'),
 ('ab000000-0000-0000-0000-000000000007','Planning','/mon-espace/tournois'),
 ('ab000000-0000-0000-0000-000000000008','Registration','/tournois/ac000000-0000-0000-0000-000000000001#inscription'),
 ('ab000000-0000-0000-0000-000000000009','Créneau libéré · Démo','/reservations'),
 ('ab000000-0000-0000-0000-000000000010','Other',null);
insert into public.club_communications(id,club_id,title,body,status,published_at)
 select id,'00000000-0000-0000-0000-000000000001',title,'Synthetic', 'published',now() from expected_routes;
insert into public.communication_deliveries(communication_id,club_id,profile_id_at_publication)
 select id,'00000000-0000-0000-0000-000000000001','20000000-0000-0000-0000-000000000003' from expected_routes;
insert into public.championship_match_reminder_events(communication_id,match_id) values ('ab000000-0000-0000-0000-000000000001','ac000000-0000-0000-0000-000000000001');
insert into public.reservation_payment_notification_events(communication_id,payment_id) values ('ab000000-0000-0000-0000-000000000002','ac000000-0000-0000-0000-000000000001');
insert into public.permanent_slot_reminder_events(communication_id,occurrence_id) values ('ab000000-0000-0000-0000-000000000003','ac000000-0000-0000-0000-000000000001');
insert into public.tournament_reschedule_notification_events(communication_id,request_id) values ('ab000000-0000-0000-0000-000000000004','ac000000-0000-0000-0000-000000000001');
insert into public.tournament_admin_reminder_events(communication_id,tournament_id) values ('ab000000-0000-0000-0000-000000000005','ac000000-0000-0000-0000-000000000001');
insert into public.tournament_match_reminder_events(communication_id,match_id) values ('ab000000-0000-0000-0000-000000000006','ac000000-0000-0000-0000-000000000001');
insert into public.tournament_notification_events(communication_id,event_kind,tournament_id) values
 ('ab000000-0000-0000-0000-000000000007','planning_published','ac000000-0000-0000-0000-000000000001'),
 ('ab000000-0000-0000-0000-000000000008','registrations_open','ac000000-0000-0000-0000-000000000001');
grant select on expected_routes to authenticated;
set local role authenticated;
do $$
begin
  perform set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000003',true);
  if (select count(*) from public.list_my_notifications_v2())<>10
    or exists(select 1 from expected_routes e left join public.list_my_notifications_v2() n on n.communication_id=e.id where n.communication_id is null or n.action_url is distinct from e.url or not n.is_active)
  then raise exception 'Existing notification routes or visibility changed'; end if;
  perform set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000004',true);
  if exists(select 1 from public.list_my_notifications_v2()) then raise exception 'Existing notification confidentiality changed'; end if;
end $$;
reset role;
rollback;
