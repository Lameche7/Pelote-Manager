\set ON_ERROR_STOP on
-- Run after all gates: real refund and receipt RPCs on the synthetic schema.
-- No Stripe or HelloAsso network call.
begin;
select set_config('fixture.refund_club',(select id::text from public.clubs where slug='new-club'),true);
insert into public.club_role_permissions(role_id,permission_key)
select id,'payments.manage' from public.club_roles
where club_id=current_setting('fixture.refund_club')::uuid and key='administrator' on conflict do nothing;
update pilotoki_private.club_module_profiles set modules=modules||'{"tournaments":true,"payments":true,"reservations":true}'
where club_id=current_setting('fixture.refund_club')::uuid;
insert into public.tournaments(id,club_id,status) values
 ('16000000-0000-0000-0000-000000000001',current_setting('fixture.refund_club')::uuid,'registrations_open'),
 ('16000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000001','registrations_open');
insert into public.tournament_teams(id,tournament_id) values
 ('26000000-0000-0000-0000-000000000001','16000000-0000-0000-0000-000000000001'),
 ('26000000-0000-0000-0000-000000000002','16000000-0000-0000-0000-000000000002');
insert into public.tournament_stripe_payment_attempts values
 ('36000000-0000-0000-0000-000000000001',current_setting('fixture.refund_club')::uuid,'16000000-0000-0000-0000-000000000001','26000000-0000-0000-0000-000000000001',true,'paid','pi_synthetic',1000),
 ('36000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000001','16000000-0000-0000-0000-000000000002','26000000-0000-0000-0000-000000000002',true,'paid','pi_other',1000);
insert into public.tournament_manual_receipts(id,club_id,tournament_id,team_id,method,amount_cents) values
 ('46000000-0000-0000-0000-000000000001',current_setting('fixture.refund_club')::uuid,'16000000-0000-0000-0000-000000000001','26000000-0000-0000-0000-000000000001','cash',500);
update pilotoki_private.club_module_profiles set modules=modules||'{"payments":false}'
where club_id=current_setting('fixture.refund_club')::uuid;
set local role authenticated;
set local request.jwt.claim.role='authenticated';
set local request.jwt.claim.sub='00000000-0000-0000-0000-000000000012';
do $test$
declare cid uuid:=current_setting('fixture.refund_club')::uuid;
 t constant uuid:='16000000-0000-0000-0000-000000000001';
 team constant uuid:='26000000-0000-0000-0000-000000000001';
 attempt constant uuid:='36000000-0000-0000-0000-000000000001';
 op uuid:=gen_random_uuid(); rid uuid;
begin
 if public.has_club_permission(cid,'payments.manage') then raise exception 'General payment access enabled'; end if;
 rid:=public.admin_prepare_tournament_stripe_refund_for_club(cid,t,team,attempt,600,'Existing payment',op);
 if rid is null or rid is distinct from public.admin_prepare_tournament_stripe_refund_for_club(cid,t,team,attempt,600,'Existing payment',op) then raise exception 'Refund retry duplicated'; end if;
 begin
   perform public.admin_prepare_tournament_stripe_refund_for_club(cid,t,team,attempt,401,'Excess refund',gen_random_uuid());
   raise exception 'Excess refund allowed';
 exception when invalid_parameter_value then null; end;
 begin
   perform public.admin_prepare_tournament_stripe_refund_for_club(cid,t,team,'36000000-0000-0000-0000-000000000002',100,'Foreign attempt',gen_random_uuid());
   raise exception 'Foreign payment refunded';
 exception when insufficient_privilege then null; end;
 begin
   perform public.admin_update_reservation_settings(24,12,1000,1500,60,30,30,24,2,2,true,'helloasso',30);
   raise exception 'Shared legacy payment configuration accepted';
 exception when insufficient_privilege then
   if sqlerrm<>'Connexion HelloAsso propre au club nécessaire' then raise; end if;
 end;
 perform public.admin_update_reservation_settings(24,12,1000,1500,60,30,30,24,2,2,false,'helloasso',30);
end
$test$;
reset role;
update pilotoki_private.shared_club_onboardings set access_paused=true where club_id=current_setting('fixture.refund_club')::uuid;
set local role authenticated;
do $paused$
declare cid uuid:=current_setting('fixture.refund_club')::uuid;
 t constant uuid:='16000000-0000-0000-0000-000000000001';
 team constant uuid:='26000000-0000-0000-0000-000000000001';
begin
 if public.admin_record_tournament_manual_refund_for_club(cid,t,team,'46000000-0000-0000-0000-000000000001',200,'Existing receipt',gen_random_uuid()) is null then raise exception 'Paused club refund refused'; end if;
 begin
   perform public.admin_record_tournament_manual_receipt_for_club(cid,t,team,'cash',100,gen_random_uuid());
   raise exception 'New receipt accepted while paused';
 exception when insufficient_privilege then null; end;
end
$paused$;
reset role;
delete from public.club_role_permissions where permission_key='payments.manage' and role_id in
 (select id from public.club_roles where club_id=current_setting('fixture.refund_club')::uuid);
set local role authenticated;
do $revoked$
begin
 begin
  perform public.admin_prepare_tournament_stripe_refund_for_club(current_setting('fixture.refund_club')::uuid,'16000000-0000-0000-0000-000000000001','26000000-0000-0000-0000-000000000001','36000000-0000-0000-0000-000000000001',100,'Revoked role',gen_random_uuid());
  raise exception 'Revoked payment permission retained refund access';
 exception when insufficient_privilege then null; end;
end
$revoked$;
reset role;
do $count$
begin
 if (select count(*) from public.tournament_payment_refunds)<>2
   or (select count(*) from public.tournament_manual_receipts)<>1 then raise exception 'Unexpected financial mutations'; end if;
 if has_function_privilege('authenticated','pilotoki_private.can_refund_existing_tournament_payment(uuid)','execute') then raise exception 'Private helper exposed'; end if;
end
$count$;
rollback;
