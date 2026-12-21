\set ON_ERROR_STOP on
-- Isolated contract test: real provider predicates, representative booking
-- entry point, RPC doubles for the other anchors. No provider traffic.
create function public.start_my_licence_request_for_club(uuid,jsonb) returns text language sql security definer as $double$
 select $anchor$  if actor_id is null then$anchor$::text;
$double$;

create function public.prepare_my_licence_payment(uuid) returns text language sql security definer as $double$
 select $anchor$  -- Payment and document submission are independent.$anchor$::text;
$double$;

create function public.admin_save_licence_campaign(uuid,boolean,integer,integer,timestamptz,timestamptz,text,text) returns text language sql security definer as $double$
 select $anchor$ if target_is_open then update public.licence_campaigns$anchor$::text;
$double$;

create function public.admin_save_licence_campaign(uuid,boolean,integer,integer,timestamptz,timestamptz,text,text,text) returns text language sql security definer as $double$
 select $anchor$  if target_is_open then
    update public.licence_campaigns$anchor$::text;
$double$;

create function public.prepare_tournament_stripe_checkout(uuid,uuid,boolean) returns text language sql security invoker as $double$
 select $anchor$  if expected_livemode and exists(select 1 from public.tournament_payment_refunds$anchor$::text;
$double$;
revoke all on function public.prepare_tournament_stripe_checkout(uuid,uuid,boolean) from public,anon,authenticated;
grant execute on function public.prepare_tournament_stripe_checkout(uuid,uuid,boolean) to service_role;
create function public.begin_tournament_stripe_oauth(uuid,text,boolean) returns text language sql security definer as $double$
 select $anchor$  if target_state_hash is null$anchor$::text;
$double$;

create function public.complete_tournament_stripe_oauth(text,uuid,uuid,boolean,text,boolean) returns text language sql security invoker as $double$
 select $anchor$  if target_account_id is null$anchor$::text;
$double$;
revoke all on function public.complete_tournament_stripe_oauth(text,uuid,uuid,boolean,text,boolean) from public,anon,authenticated;
grant execute on function public.complete_tournament_stripe_oauth(text,uuid,uuid,boolean,text,boolean) to service_role;
create function public.admin_set_tournament_stripe_policy_for_club(uuid,boolean) returns text language sql security definer as $double$
 select $anchor$  if new_enabled and not exists$anchor$::text;
$double$;

create function public.reserve_for_split_payment(uuid,timestamptz,uuid[]) returns text language sql security definer as $double$
 select $anchor$  perform public.assert_not_tournament_finals_slot$anchor$::text;
$double$;

create function public.reserve_my_championship_match_for_payment(uuid,uuid,timestamptz) returns text language sql security definer as $double$
 select $anchor$  context := public.get_my_championship_reservation_context$anchor$::text;
$double$;

create function public.get_payment_for_checkout(uuid) returns text language sql security definer as $double$
 select $anchor$    and payment.payment_context='reservation'
    and payment.payment_context='licence'$anchor$::text;
$double$;

create function public.simulate_licence_payment(uuid,text) returns text language sql security definer as $double$
 select $anchor$    and campaign.payment_mode = 'test'$anchor$::text;
$double$;

create function public.assert_not_tournament_finals_slot(uuid,timestamptz)
returns void language plpgsql as $stub$begin return; end;$stub$;
-- Existing reservation fixture signature; add the payment entry anchor.
create or replace function public.reserve_for_payment(target_resource_id uuid,target_starts_at timestamptz,guest_name text,guest_email text,guest_phone text)
returns boolean language plpgsql security definer set search_path='' as $double$
begin
  perform public.assert_not_tournament_finals_slot(target_resource_id,target_starts_at);
  return true;
end;
$double$;
-- Actual reviewed refund and manual receipt functions, with reduced tables.
create table public.tournament_teams(id uuid primary key,tournament_id uuid references public.tournaments(id),status text not null default 'accepted',registration_price_cents integer not null default 5000);
create table public.tournament_stripe_payment_attempts(id uuid primary key,club_id uuid,tournament_id uuid,team_id uuid,livemode boolean,status text,stripe_payment_intent_id text,amount_cents integer);
create table public.tournament_stripe_diagnostic_attempts(id uuid primary key default gen_random_uuid(),club_id uuid not null,status text not null);
create table public.tournament_manual_receipts(id uuid primary key default gen_random_uuid(),club_id uuid,tournament_id uuid,team_id uuid,method text,amount_cents integer,recorded_by uuid,request_id uuid unique);
create table public.tournament_payment_refunds(id uuid primary key default gen_random_uuid(),club_id uuid,tournament_id uuid,team_id uuid,stripe_attempt_id uuid,manual_receipt_id uuid,amount_cents integer,reason text,requested_by uuid,request_id uuid unique,status text,confirmed_at timestamptz);
alter table public.club_payment_policies add column cash_enabled boolean not null default false,add column cheque_enabled boolean not null default false,add column bank_transfer_enabled boolean not null default false;
alter table public.club_reservation_settings
  add column licensee_advance_hours integer,add column public_advance_hours integer,
  add column licensee_price_cents integer,add column public_price_cents integer,
  add column default_duration_minutes integer,add column booking_step_minutes integer,
  add column minimum_notice_minutes integer,add column cancellation_notice_hours integer,
  add column licensee_max_active_reservations integer,add column public_max_active_reservations integer,
  add column payment_mode text,add column split_payment_timeout_minutes integer,
  add column updated_at timestamptz,add column updated_by uuid;
CREATE OR REPLACE FUNCTION public.admin_prepare_tournament_stripe_refund_for_club(target_club_id uuid, target_tournament_id uuid, target_team_id uuid, target_attempt_id uuid, refund_cents integer, refund_reason text, operation_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  payment public.tournament_stripe_payment_attempts%rowtype;
  existing public.tournament_payment_refunds%rowtype;
  used_cents bigint;
  refund_id uuid;
begin
  if auth.uid() is null or target_club_id is null or not coalesce(
    public.can_administer_club(target_club_id,'payments.manage')
    or pilotoki_private.has_active_platform_lease(auth.uid(),target_club_id),false
  ) then raise exception 'Access denied' using errcode='42501'; end if;
  if operation_id is null or refund_cents is null or refund_cents<=0
    or refund_reason is null or length(btrim(refund_reason)) not between 1 and 500
    then raise exception 'Invalid refund' using errcode='22023'; end if;
  perform 1 from public.tournament_teams t join public.tournaments tr on tr.id=t.tournament_id
    where t.id=target_team_id and tr.id=target_tournament_id and tr.club_id=target_club_id for update of t;
  if not found then raise exception 'Registration not found' using errcode='42501'; end if;
  select * into payment from public.tournament_stripe_payment_attempts
    where id=target_attempt_id and club_id=target_club_id
      and tournament_id=target_tournament_id and team_id=target_team_id
      and livemode and status='paid' and stripe_payment_intent_id is not null for update;
  if not found then raise exception 'Confirmed live payment not found' using errcode='42501'; end if;
  select * into existing from public.tournament_payment_refunds where request_id=operation_id;
  if found then
    if row(existing.club_id,existing.tournament_id,existing.team_id,existing.stripe_attempt_id,existing.amount_cents,existing.reason)
      is distinct from row(target_club_id,target_tournament_id,target_team_id,target_attempt_id,refund_cents,btrim(refund_reason))
      then raise exception 'Refund request mismatch' using errcode='22023'; end if;
    return existing.id;
  end if;
  select coalesce(sum(amount_cents),0) into used_cents from public.tournament_payment_refunds
    where stripe_attempt_id=payment.id and status in ('requested','pending','succeeded');
  if used_cents+refund_cents>payment.amount_cents then
    raise exception 'Refund exceeds original payment' using errcode='22023'; end if;
  insert into public.tournament_payment_refunds(
    club_id,tournament_id,team_id,stripe_attempt_id,amount_cents,reason,requested_by,request_id,status
  ) values(target_club_id,target_tournament_id,target_team_id,target_attempt_id,
    refund_cents,btrim(refund_reason),auth.uid(),operation_id,'requested')
  returning id into refund_id;
  return refund_id;
end;
$function$;
CREATE OR REPLACE FUNCTION public.admin_record_tournament_manual_receipt_for_club(target_club_id uuid, target_tournament_id uuid, target_team_id uuid, payment_method text, received_cents integer, operation_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  tournament_row public.tournaments%rowtype;
  team_row public.tournament_teams%rowtype;
  policy_row public.club_payment_policies%rowtype;
  existing public.tournament_manual_receipts%rowtype;
  receipt_id uuid;
  total_received bigint;
begin
  if auth.uid() is null or target_club_id is null or not coalesce(
    public.can_administer_club(target_club_id,'payments.manage')
    or pilotoki_private.has_active_platform_lease(auth.uid(),target_club_id),false
  ) then raise exception 'Access denied' using errcode='42501'; end if;
  select * into tournament_row from public.tournaments
    where id=target_tournament_id and club_id=target_club_id;
  if not found then raise exception 'Tournament not found' using errcode='42501'; end if;
  select * into team_row from public.tournament_teams
    where id=target_team_id and tournament_id=target_tournament_id for update;
  if not found then raise exception 'Team not found' using errcode='42501'; end if;
  if operation_id is null or received_cents is null or received_cents<=0
    or payment_method is null or payment_method not in ('cash','cheque','bank_transfer')
    then raise exception 'Invalid receipt' using errcode='22023'; end if;
  select * into existing from public.tournament_manual_receipts where request_id=operation_id;
  if found then
    if row(existing.club_id,existing.tournament_id,existing.team_id,existing.method,existing.amount_cents)
      is distinct from row(target_club_id,target_tournament_id,target_team_id,payment_method,received_cents)
      then raise exception 'Receipt request mismatch' using errcode='22023'; end if;
    return existing.id;
  end if;
  if exists(select 1 from public.tournament_payment_refunds
    where team_id=target_team_id and club_id=target_club_id
      and tournament_id=target_tournament_id and status in ('requested','pending','succeeded')) then
    raise exception 'Refunded registration requires reconciliation' using errcode='22023';
  end if;
  -- Require explicitly saved policy, and lock it while recording the receipt.
  select * into policy_row from public.club_payment_policies where club_id=target_club_id for share;
  if not found or not coalesce(case payment_method
    when 'cash' then policy_row.cash_enabled
    when 'cheque' then policy_row.cheque_enabled
    when 'bank_transfer' then policy_row.bank_transfer_enabled end,false)
    then raise exception 'Payment method disabled' using errcode='22023'; end if;
  if team_row.status not in ('pending','accepted') then
    raise exception 'Registration inactive' using errcode='22023';
  end if;
  if exists(select 1 from public.tournament_stripe_payment_attempts p
    where p.team_id=target_team_id and p.livemode and p.status in ('creating','open','processing','disputed'))
    then raise exception 'Stripe payment must be reconciled first' using errcode='22023'; end if;
  select coalesce((select sum(amount_cents) from public.tournament_manual_receipts where team_id=target_team_id),0)
    +coalesce((select sum(amount_cents) from public.tournament_stripe_payment_attempts
       where team_id=target_team_id and livemode and status='paid'),0) into total_received;
  if total_received+received_cents>team_row.registration_price_cents
    then raise exception 'Receipt exceeds outstanding registration fee' using errcode='22023'; end if;
  insert into public.tournament_manual_receipts(club_id,tournament_id,team_id,method,amount_cents,recorded_by,request_id)
    values(target_club_id,target_tournament_id,target_team_id,payment_method,received_cents,auth.uid(),operation_id)
    returning id into receipt_id;
  return receipt_id;
end;
$function$;
CREATE OR REPLACE FUNCTION public.admin_record_tournament_manual_refund_for_club(target_club_id uuid, target_tournament_id uuid, target_team_id uuid, target_receipt_id uuid, refund_cents integer, refund_reason text, operation_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  receipt public.tournament_manual_receipts%rowtype;
  existing public.tournament_payment_refunds%rowtype;
  used_cents bigint;
  refund_id uuid;
begin
  if auth.uid() is null or target_club_id is null or not coalesce(
    public.can_administer_club(target_club_id,'payments.manage')
    or pilotoki_private.has_active_platform_lease(auth.uid(),target_club_id),false
  ) then raise exception 'Access denied' using errcode='42501'; end if;
  if operation_id is null or refund_cents is null or refund_cents<=0
    or refund_reason is null or length(btrim(refund_reason)) not between 1 and 500
    then raise exception 'Invalid refund' using errcode='22023'; end if;
  perform 1 from public.tournament_teams t join public.tournaments tr on tr.id=t.tournament_id
    where t.id=target_team_id and tr.id=target_tournament_id and tr.club_id=target_club_id for update of t;
  if not found then raise exception 'Registration not found' using errcode='42501'; end if;
  select * into receipt from public.tournament_manual_receipts
    where id=target_receipt_id and club_id=target_club_id
      and tournament_id=target_tournament_id and team_id=target_team_id for update;
  if not found then raise exception 'Receipt not found' using errcode='42501'; end if;
  select * into existing from public.tournament_payment_refunds where request_id=operation_id;
  if found then
    if row(existing.club_id,existing.tournament_id,existing.team_id,existing.manual_receipt_id,existing.amount_cents,existing.reason)
      is distinct from row(target_club_id,target_tournament_id,target_team_id,target_receipt_id,refund_cents,btrim(refund_reason))
      then raise exception 'Refund request mismatch' using errcode='22023'; end if;
    return existing.id;
  end if;
  select coalesce(sum(amount_cents),0) into used_cents from public.tournament_payment_refunds
    where manual_receipt_id=receipt.id and status in ('requested','pending','succeeded');
  if used_cents+refund_cents>receipt.amount_cents then
    raise exception 'Refund exceeds original receipt' using errcode='22023';
  end if;
  insert into public.tournament_payment_refunds(
    club_id,tournament_id,team_id,manual_receipt_id,amount_cents,reason,requested_by,
    request_id,status,confirmed_at
  ) values(target_club_id,target_tournament_id,target_team_id,target_receipt_id,
    refund_cents,btrim(refund_reason),auth.uid(),operation_id,'succeeded',now())
  returning id into refund_id;
  return refund_id;
end;
$function$;
CREATE OR REPLACE FUNCTION public.admin_update_reservation_settings(new_licensee_advance_hours integer, new_public_advance_hours integer, new_licensee_price_cents integer, new_public_price_cents integer, new_default_duration_minutes integer, new_booking_step_minutes integer, new_minimum_notice_minutes integer, new_cancellation_notice_hours integer, new_licensee_max_active_reservations integer, new_public_max_active_reservations integer, new_online_payment_enabled boolean, new_payment_mode text, new_split_payment_timeout_minutes integer)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  target_club_id uuid := public.admin_current_club_id();
begin
  if target_club_id is null
    or not public.has_club_permission(target_club_id, 'reservations.manage')
  then
    raise exception 'Accès administrateur requis' using errcode = '42501';
  end if;

  if new_licensee_advance_hours < 0
    or new_public_advance_hours < 0
    or new_licensee_price_cents < 0
    or new_public_price_cents < 0
    or new_default_duration_minutes <= 0
    or new_booking_step_minutes <= 0
    or new_minimum_notice_minutes < 0
    or new_cancellation_notice_hours < 0
    or new_licensee_max_active_reservations <= 0
    or new_public_max_active_reservations <= 0
    or new_payment_mode not in ('test', 'helloasso')
    or new_split_payment_timeout_minutes <= 0
  then
    raise exception 'Les paramètres de réservation sont invalides'
      using errcode = '22023';
  end if;

  update public.club_reservation_settings
  set
    licensee_advance_hours = new_licensee_advance_hours,
    public_advance_hours = new_public_advance_hours,
    licensee_price_cents = new_licensee_price_cents,
    public_price_cents = new_public_price_cents,
    default_duration_minutes = new_default_duration_minutes,
    booking_step_minutes = new_booking_step_minutes,
    minimum_notice_minutes = new_minimum_notice_minutes,
    cancellation_notice_hours = new_cancellation_notice_hours,
    licensee_max_active_reservations = new_licensee_max_active_reservations,
    public_max_active_reservations = new_public_max_active_reservations,
    online_payment_enabled = new_online_payment_enabled,
    payment_mode = new_payment_mode,
    split_payment_timeout_minutes = new_split_payment_timeout_minutes,
    updated_at = now(),
    updated_by = auth.uid()
  where club_id = target_club_id;
end;
$function$;
revoke all on function public.admin_prepare_tournament_stripe_refund_for_club(uuid,uuid,uuid,uuid,integer,text,uuid) from public,anon;
grant execute on function public.admin_prepare_tournament_stripe_refund_for_club(uuid,uuid,uuid,uuid,integer,text,uuid) to authenticated,service_role;
revoke all on function public.admin_record_tournament_manual_refund_for_club(uuid,uuid,uuid,uuid,integer,text,uuid) from public,anon;
grant execute on function public.admin_record_tournament_manual_refund_for_club(uuid,uuid,uuid,uuid,integer,text,uuid) to authenticated,service_role;
revoke all on function public.admin_record_tournament_manual_receipt_for_club(uuid,uuid,uuid,text,integer,uuid) from public,anon;
grant execute on function public.admin_record_tournament_manual_receipt_for_club(uuid,uuid,uuid,text,integer,uuid) to authenticated,service_role;
revoke all on function public.admin_update_reservation_settings(integer,integer,integer,integer,integer,integer,integer,integer,integer,integer,boolean,text,integer) from public,anon;
grant execute on function public.admin_update_reservation_settings(integer,integer,integer,integer,integer,integer,integer,integer,integer,integer,boolean,text,integer) to authenticated,service_role;
-- Executable reduced player-payment response with the actual guard anchor.
create function public.get_my_tournament_stripe_payment(target_team_id uuid) returns jsonb
language plpgsql security definer set search_path='' as $fixture$
declare
  tournament_row record;
  payment record;
  available boolean:=true;
  manual_received bigint:=0;
  manual_methods text[]:=array['cash'];
begin
  if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
  select t.* into tournament_row from public.tournaments t where t.id=target_team_id;
  if not found then return null; end if;
  select target_team_id id into payment;
  if not available and payment.id is null then return null; end if;
  return jsonb_build_object('can_pay',available,'manual_methods',to_jsonb(manual_methods),'received_cents',1000);
end
$fixture$;
revoke all on function public.get_my_tournament_stripe_payment(uuid) from public,anon;
grant execute on function public.get_my_tournament_stripe_payment(uuid) to authenticated,service_role;
\ir ../../supabase/onboarding/08_business_shared_payment_licence_gate.draft.sql
\ir ../../supabase/onboarding/08_business_shared_payment_licence_gate.draft.sql
begin;
do $test$
declare
  cid uuid:=(select id from public.clubs where slug='new-club');
  legacy constant uuid:='00000000-0000-0000-0000-000000000001';
  other uuid:=(select id from public.clubs where slug='pending-club');
  r uuid:=gen_random_uuid(); old_r uuid:=gen_random_uuid();
  original jsonb:=(select modules from pilotoki_private.club_module_profiles where club_id=cid);
  item record;
begin
  insert into public.reservable_resources values(r,cid),(old_r,legacy);
  if not pilotoki_private.legacy_helloasso_club_allowed(legacy)
    or pilotoki_private.legacy_helloasso_club_allowed(cid)
    or pilotoki_private.legacy_helloasso_club_allowed(other)
    or pilotoki_private.legacy_helloasso_club_allowed(null)
    or pilotoki_private.legacy_helloasso_club_allowed(gen_random_uuid()) then
    raise exception 'Global HelloAsso routing not isolated';
  end if;
  update pilotoki_private.club_module_profiles set modules=original||'{"tournaments":true,"payments":false,"licences":true}' where club_id=cid;
  begin perform pilotoki_private.require_shared_tournament_payments(cid); raise exception 'Disabled Stripe allowed'; exception when insufficient_privilege then null; end;
  update pilotoki_private.club_module_profiles set modules=original||'{"tournaments":false,"payments":true,"licences":true}' where club_id=cid;
  begin perform pilotoki_private.require_shared_tournament_payments(cid); raise exception 'Stripe allowed without tournaments'; exception when insufficient_privilege then null; end;
  update pilotoki_private.club_module_profiles set modules=original||'{"tournaments":true,"payments":true,"licences":true}' where club_id=cid;
  perform pilotoki_private.require_shared_tournament_payments(cid);
  perform pilotoki_private.require_shared_tournament_payments(legacy);
  begin perform pilotoki_private.require_legacy_helloasso_club(cid); raise exception 'Enabled modules bypassed HelloAsso isolation'; exception when insufficient_privilege then null; end;
  begin perform public.reserve_for_payment(r,now(),null,null,null); raise exception 'New club paid booking allowed'; exception when insufficient_privilege then null; end;
  if not public.reserve_for_payment(old_r,now(),null,null,null) then raise exception 'Legacy paid booking refused'; end if;
  if has_function_privilege('authenticated','pilotoki_private.legacy_helloasso_club_allowed(uuid)','execute')
    or has_function_privilege('anon','pilotoki_private.require_shared_tournament_payments(uuid)','execute')
    or not has_function_privilege('service_role','pilotoki_private.require_shared_tournament_payments(uuid)','execute') then raise exception 'Incorrect private helper grants'; end if;
  for item in select * from (values
    ('public.start_my_licence_request_for_club(uuid,jsonb)','  if not pilotoki_private.shared_club_module_enabled(target_club_id,''licences'') then raise exception ''Licences désactivées'' using errcode=''42501''; end if;
  if actor_id is null then',true),
    ('public.prepare_my_licence_payment(uuid)','  perform pilotoki_private.require_legacy_helloasso_club(request_row.club_id);
  -- Payment and document submission are independent.',true),
    ('public.admin_save_licence_campaign(uuid,boolean,integer,integer,timestamptz,timestamptz,text,text)',' if target_is_open then perform pilotoki_private.require_legacy_helloasso_club(club_id_value); end if;
 if target_is_open then update public.licence_campaigns',true),
    ('public.admin_save_licence_campaign(uuid,boolean,integer,integer,timestamptz,timestamptz,text,text,text)','  if target_is_open then perform pilotoki_private.require_legacy_helloasso_club(club_id_value); end if;
  if target_is_open then
    update public.licence_campaigns',true),
    ('public.prepare_tournament_stripe_checkout(uuid,uuid,boolean)','  perform pilotoki_private.lock_shared_checkout_club(tournament_row.club_id);
  if expected_livemode and exists(select 1 from public.tournament_payment_refunds',false),
    ('public.begin_tournament_stripe_oauth(uuid,text,boolean)','  perform pilotoki_private.require_shared_tournament_payments(target_club_id);
  if target_state_hash is null',true),
    ('public.complete_tournament_stripe_oauth(text,uuid,uuid,boolean,text,boolean)','  perform pilotoki_private.require_shared_tournament_payments(target_club_id);
  if target_account_id is null',false),
    ('public.admin_set_tournament_stripe_policy_for_club(uuid,boolean)','  if new_enabled then perform pilotoki_private.require_shared_tournament_payments(target_club_id); end if;
  if new_enabled and not exists',true),
    ('public.reserve_for_payment(uuid,timestamptz,text,text,text)','  perform pilotoki_private.require_legacy_helloasso_resource(target_resource_id);
  perform public.assert_not_tournament_finals_slot',true),
    ('public.reserve_for_split_payment(uuid,timestamptz,uuid[])','  perform pilotoki_private.require_legacy_helloasso_resource(target_resource_id);
  perform public.assert_not_tournament_finals_slot',true),
    ('public.reserve_my_championship_match_for_payment(uuid,uuid,timestamptz)','  perform pilotoki_private.require_legacy_helloasso_resource(target_resource_id);
  context := public.get_my_championship_reservation_context',true),
    ('public.get_payment_for_checkout(uuid)','    and payment.payment_context=''reservation''
    and pilotoki_private.legacy_helloasso_club_allowed(resource.club_id)',true),
    ('public.get_payment_for_checkout(uuid)','    and payment.payment_context=''licence''
    and pilotoki_private.legacy_helloasso_club_allowed(request.club_id)',true),
    ('public.simulate_licence_payment(uuid,text)','    and campaign.payment_mode = ''test''
    and pilotoki_private.legacy_helloasso_club_allowed(request.club_id)',true)
  ) v(signature,replacement,is_definer) loop
    if position(item.replacement in (select prosrc from pg_proc where oid=to_regprocedure(item.signature)))=0
      or not exists(select 1 from pg_proc where oid=to_regprocedure(item.signature) and prosecdef=item.is_definer) then
      raise exception 'Guard not installed: %',item.signature;
    end if;
  end loop;
end
$test$;
rollback;

-- Match the hosted trusted-role privileges in this disposable database.
alter role service_role bypassrls;
grant usage on schema pilotoki_private to service_role;
grant select on pilotoki_private.club_module_profiles to service_role;
begin;
select set_config('fixture.stripe_club',(select id::text from public.clubs where slug='new-club'),true);
update pilotoki_private.club_module_profiles set modules=modules||'{"tournaments":true,"payments":true}'
where club_id=current_setting('fixture.stripe_club')::uuid;
set local role service_role;
select pilotoki_private.require_shared_tournament_payments(current_setting('fixture.stripe_club')::uuid);
reset role;
update pilotoki_private.club_module_profiles set modules=modules||'{"payments":false}'
where club_id=current_setting('fixture.stripe_club')::uuid;
set local role service_role;
do $service_test$
begin
  begin
    perform pilotoki_private.require_shared_tournament_payments(current_setting('fixture.stripe_club')::uuid);
    raise exception 'Disabled checkout allowed under service_role';
  exception when insufficient_privilege then
    if sqlerrm<>'Paiements de tournoi désactivés' then raise; end if;
  end;
end
$service_test$;
reset role;
rollback;

begin;
do $payment_display$
declare
 cid uuid:=(select id from public.clubs where slug='new-club');
 tid uuid:=gen_random_uuid(); state jsonb;
begin
 insert into public.tournaments values(tid,cid,'registrations_open',now()-interval '1 hour',now()+interval '1 hour');
 perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000012',true);
 update pilotoki_private.club_module_profiles set modules=modules||'{"tournaments":true,"payments":true}' where club_id=cid;
 state:=public.get_my_tournament_stripe_payment(tid);
 if state->'can_pay'<>'true'::jsonb or state->'manual_methods'<>'["cash"]'::jsonb then raise exception 'Enabled options missing'; end if;
 update pilotoki_private.club_module_profiles set modules=modules||'{"payments":false}' where club_id=cid;
 state:=public.get_my_tournament_stripe_payment(tid);
 if state->'can_pay'<>'false'::jsonb or state->'manual_methods'<>'[]'::jsonb or state->>'received_cents'<>'1000' then raise exception 'Payment history or options incorrect'; end if;
 update pilotoki_private.club_module_profiles set modules=modules||'{"payments":true}' where club_id=cid;
 update pilotoki_private.shared_club_onboardings set access_paused=true where club_id=cid;
 state:=public.get_my_tournament_stripe_payment(tid);
 if state->'can_pay'<>'false'::jsonb or state->'manual_methods'<>'[]'::jsonb or state->>'received_cents'<>'1000' then raise exception 'Paused payment options or history incorrect'; end if;
end
$payment_display$;
rollback;
