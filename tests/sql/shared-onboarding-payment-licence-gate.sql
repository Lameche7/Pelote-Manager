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
    ('public.prepare_tournament_stripe_checkout(uuid,uuid,boolean)','  perform pilotoki_private.require_shared_tournament_payments(tournament_row.club_id);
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
