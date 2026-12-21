\set ON_ERROR_STOP on
-- Isolated business CI, after calendar gate. Actual cleanup and diagnostic
-- functions on reduced tables; no network or notification transmission.
create table public.push_subscriptions(id uuid primary key default gen_random_uuid(),profile_id uuid,is_active boolean);
create table public.communication_deliveries(id uuid primary key,club_id uuid references public.clubs(id),communication_id uuid,profile_id_at_publication uuid);
create table public.push_delivery_attempts(id uuid primary key default gen_random_uuid(),communication_id uuid,delivery_id uuid references public.communication_deliveries(id),status text,sent_at timestamptz,last_attempt_at timestamptz);
\ir ../../supabase/onboarding/13_business_shared_maintenance_gate.draft.sql
\ir ../../supabase/onboarding/13_business_shared_maintenance_gate.draft.sql
begin;
update pilotoki_private.club_module_profiles set modules=modules||'{"reservations":true,"communication":true}' where club_id=(select id from public.clubs where slug='new-club');
insert into public.reservable_resources(id,club_id) values
 ('12000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000001'),
 ('12000000-0000-0000-0000-000000000002',(select id from public.clubs where slug='new-club'));
insert into public.reservations(id,resource_id,starts_at,ends_at,status) values
 ('22000000-0000-0000-0000-000000000001','12000000-0000-0000-0000-000000000001',now()-interval '2 hours',now()-interval '1 hour','pending'),
 ('22000000-0000-0000-0000-000000000002','12000000-0000-0000-0000-000000000002',now()-interval '2 hours',now()-interval '1 hour','pending'),
 ('22000000-0000-0000-0000-000000000003','12000000-0000-0000-0000-000000000002',now()+interval '1 hour',now()+interval '2 hours','pending');
insert into public.calendar_occupations(id,resource_id,reservation_id,starts_at,ends_at)
select gen_random_uuid(),resource_id,id,starts_at,ends_at from public.reservations where resource_id in ('12000000-0000-0000-0000-000000000001','12000000-0000-0000-0000-000000000002');
insert into public.push_subscriptions(profile_id,is_active) values
 ('00000000-0000-0000-0000-000000000011',true),('00000000-0000-0000-0000-000000000012',true);
insert into public.communication_deliveries values
 ('32000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000001','42000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000011'),
 ('32000000-0000-0000-0000-000000000002',(select id from public.clubs where slug='new-club'),'42000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000012');
insert into public.push_delivery_attempts(communication_id,delivery_id,status,sent_at,last_attempt_at) values
 ('42000000-0000-0000-0000-000000000001','32000000-0000-0000-0000-000000000001','sent',now(),now()),
 ('42000000-0000-0000-0000-000000000002','32000000-0000-0000-0000-000000000002','failed',null,now());
set constraints all immediate;
do $acl$
begin
 if has_function_privilege('anon','public.expire_past_pending_reservations()','execute')
 or has_function_privilege('anon','public.admin_get_push_health()','execute') then raise exception 'Anonymous global maintenance allowed'; end if;
end
$acl$;
set local role authenticated;
set local request.jwt.claim.role='authenticated';
set local request.jwt.claim.sub='00000000-0000-0000-0000-000000000011';
do $test$
begin
 if public.expire_past_pending_reservations()<>1 then raise exception 'Wrong local expiry count'; end if;
 if not exists(select 1 from public.admin_get_push_health() h where h.active_subscriptions=1 and h.profiles_with_push=1 and h.sent_last_24h=1 and h.failed_last_24h=0) then raise exception 'Legacy diagnostic not scoped'; end if;
end
$test$;
reset role;
do $test$
begin
 if (select status from public.reservations where id='22000000-0000-0000-0000-000000000002')<>'pending' or exists(select 1 from public.calendar_occupations where reservation_id='22000000-0000-0000-0000-000000000002' and cancelled_at is not null) then raise exception 'Foreign reservation changed'; end if;
end
$test$;
set local role authenticated;
set local request.jwt.claim.sub='00000000-0000-0000-0000-000000000012';
do $test$
begin
 if not exists(select 1 from public.admin_get_push_health() h where h.active_subscriptions=1 and h.profiles_with_push=1 and h.sent_last_24h=0 and h.failed_last_24h=1) then raise exception 'New diagnostic not scoped'; end if;
 if public.expire_past_pending_reservations()<>1 then raise exception 'New local expiry failed'; end if;
end
$test$;
reset role;
do $test$
begin
 if (select count(*) from public.reservations where id in ('22000000-0000-0000-0000-000000000001','22000000-0000-0000-0000-000000000002') and status='expired')<>2
 or (select status from public.reservations where id='22000000-0000-0000-0000-000000000003')<>'pending'
 or (select count(*) from public.calendar_occupations where reservation_id in ('22000000-0000-0000-0000-000000000001','22000000-0000-0000-0000-000000000002') and cancelled_at is not null)<>2 then raise exception 'Expiry changed wrong rows'; end if;
end
$test$;
-- Trusted server may clean up all clubs, even when a module was disabled.
update public.reservations set starts_at=now()-interval '1 hour',ends_at=now() where id='22000000-0000-0000-0000-000000000003';
update pilotoki_private.club_module_profiles set modules=modules||'{"reservations":false}' where club_id=(select id from public.clubs where slug='new-club');
set local role service_role;
set local request.jwt.claim.role='service_role';
set local request.jwt.claim.sub='';
do $test$
begin
 if public.expire_past_pending_reservations()<>1 then raise exception 'Trusted cleanup failed'; end if;
end
$test$;
reset role;
rollback;
