-- BUSINESS only; install after 03/07. Do not route newly onboarded
-- clubs through the legacy global HelloAsso organization.
begin;
create or replace function pilotoki_private.legacy_helloasso_club_allowed(target_club_id uuid)
returns boolean language sql stable set search_path=''
as $gate$
  select target_club_id is not null
    and exists(select 1 from public.clubs where id=target_club_id)
    and not exists(select 1 from pilotoki_private.shared_club_onboardings where club_id=target_club_id);
$gate$;
create or replace function pilotoki_private.require_legacy_helloasso_club(target_club_id uuid)
returns void language plpgsql stable set search_path=''
as $gate$
begin
  if not pilotoki_private.legacy_helloasso_club_allowed(target_club_id) then
    raise exception 'Connexion HelloAsso propre au club nécessaire' using errcode='42501';
  end if;
end;
$gate$;
create or replace function pilotoki_private.require_legacy_helloasso_resource(target_resource_id uuid)
returns void language plpgsql stable set search_path=''
as $gate$
declare cid uuid;
begin
  select r.club_id into cid from public.reservable_resources r where r.id=target_resource_id;
  perform pilotoki_private.require_legacy_helloasso_club(cid);
end;
$gate$;
create or replace function pilotoki_private.require_shared_tournament_payments(target_club_id uuid)
returns void language plpgsql stable set search_path=''
as $gate$
begin
  if not (
    pilotoki_private.shared_club_module_enabled(target_club_id,'tournaments')
    and pilotoki_private.shared_club_module_enabled(target_club_id,'payments')
  ) then raise exception 'Paiements de tournoi désactivés' using errcode='42501'; end if;
end;
$gate$;
revoke all on function pilotoki_private.legacy_helloasso_club_allowed(uuid),
  pilotoki_private.require_legacy_helloasso_club(uuid),
  pilotoki_private.require_legacy_helloasso_resource(uuid),
  pilotoki_private.require_shared_tournament_payments(uuid)
  from public,anon,authenticated,service_role;
-- The two SECURITY INVOKER Stripe RPCs are restricted to service_role.
-- Grant only their private predicate to that existing trusted role.
grant execute on function pilotoki_private.require_shared_tournament_payments(uuid) to service_role;
-- That predicate calls the existing private module helper as invoker.
grant execute on function pilotoki_private.shared_club_module_enabled(uuid,text) to service_role;
-- service_role already has schema USAGE, module-profile SELECT and BYPASSRLS
-- in the hosted database. Restrict additional mapping access to club_id.
grant select(club_id,access_paused) on pilotoki_private.shared_club_onboardings to service_role;

-- Serialise provider attempt creation and reuse against the pause transition.
-- Existing clubs have no shared mapping; their behavior remains unchanged.
create or replace function pilotoki_private.lock_shared_checkout_club(target_club_id uuid)
returns void language plpgsql security definer set search_path=''
as $gate$
begin
  perform 1 from pilotoki_private.shared_club_onboardings
    where club_id=target_club_id for share;
  if found then
    perform pilotoki_private.require_shared_tournament_payments(target_club_id);
  end if;
end
$gate$;
revoke all on function pilotoki_private.lock_shared_checkout_club(uuid)
  from public,anon,authenticated,service_role;
grant execute on function pilotoki_private.lock_shared_checkout_club(uuid) to service_role;

-- Gate new attempts, not settlement of existing payments or refunds.
create or replace function pilotoki_private.guard_shared_stripe_attempt_insert()
returns trigger language plpgsql security definer set search_path=''
as $gate$
begin
  perform pilotoki_private.lock_shared_checkout_club(new.club_id);
  return new;
end
$gate$;
revoke all on function pilotoki_private.guard_shared_stripe_attempt_insert()
  from public,anon,authenticated,service_role;
drop trigger if exists shared_stripe_attempt_insert on public.tournament_stripe_payment_attempts;
create trigger shared_stripe_attempt_insert before insert
on public.tournament_stripe_payment_attempts for each row
execute function pilotoki_private.guard_shared_stripe_attempt_insert();
drop trigger if exists shared_stripe_diagnostic_insert on public.tournament_stripe_diagnostic_attempts;
create trigger shared_stripe_diagnostic_insert before insert
on public.tournament_stripe_diagnostic_attempts for each row
execute function pilotoki_private.guard_shared_stripe_attempt_insert();

-- Refunds are a narrowly scoped exception for existing obligations, not
-- a grant of general payments access. Preserve the existing verified lease
-- path in the refund RPCs. A revoked or foreign role never qualifies.
create or replace function pilotoki_private.can_refund_existing_tournament_payment(target_club_id uuid)
returns boolean language sql stable set search_path=''
as $gate$
  select public.can_administer_club(target_club_id,'payments.manage')
    or (
      auth.uid() is not null
      and exists(select 1 from pilotoki_private.shared_club_onboardings o where o.club_id=target_club_id)
      and exists(
        select 1 from public.club_memberships m
        join public.club_roles r on r.id=m.role_id and r.club_id=m.club_id
        join public.club_role_permissions g on g.role_id=r.id
        where m.club_id=target_club_id and m.profile_id=auth.uid()
          and g.permission_key='payments.manage'
      )
    );
$gate$;
revoke all on function pilotoki_private.can_refund_existing_tournament_payment(uuid)
  from public,anon,authenticated,service_role;

-- Preserve existing auth, ownership, provider checks, security mode and ACLs.
-- Fail the entire installation if a reviewed signature/anchor has drifted.
do $patch$
declare
  item record;
  fn oid;
  definition text;
  source_body text;
begin
  for item in select * from (values
    ('public.start_my_licence_request_for_club(uuid,jsonb)','  if actor_id is null then','  if not pilotoki_private.shared_club_module_enabled(target_club_id,''licences'') then raise exception ''Licences désactivées'' using errcode=''42501''; end if;
  if actor_id is null then',true),
    ('public.prepare_my_licence_payment(uuid)','  -- Payment and document submission are independent.','  perform pilotoki_private.require_legacy_helloasso_club(request_row.club_id);
  -- Payment and document submission are independent.',true),
    ('public.admin_save_licence_campaign(uuid,boolean,integer,integer,timestamptz,timestamptz,text,text)',' if target_is_open then update public.licence_campaigns',' if target_is_open then perform pilotoki_private.require_legacy_helloasso_club(club_id_value); end if;
 if target_is_open then update public.licence_campaigns',true),
    ('public.admin_save_licence_campaign(uuid,boolean,integer,integer,timestamptz,timestamptz,text,text,text)','  if target_is_open then
    update public.licence_campaigns','  if target_is_open then perform pilotoki_private.require_legacy_helloasso_club(club_id_value); end if;
  if target_is_open then
    update public.licence_campaigns',true),
    ('public.prepare_tournament_stripe_checkout(uuid,uuid,boolean)','  if expected_livemode and exists(select 1 from public.tournament_payment_refunds','  perform pilotoki_private.lock_shared_checkout_club(tournament_row.club_id);
  if expected_livemode and exists(select 1 from public.tournament_payment_refunds',false),
    ('public.begin_tournament_stripe_oauth(uuid,text,boolean)','  if target_state_hash is null','  perform pilotoki_private.require_shared_tournament_payments(target_club_id);
  if target_state_hash is null',true),
    ('public.complete_tournament_stripe_oauth(text,uuid,uuid,boolean,text,boolean)','  if target_account_id is null','  perform pilotoki_private.require_shared_tournament_payments(target_club_id);
  if target_account_id is null',false),
    ('public.admin_set_tournament_stripe_policy_for_club(uuid,boolean)','  if new_enabled and not exists','  if new_enabled then perform pilotoki_private.require_shared_tournament_payments(target_club_id); end if;
  if new_enabled and not exists',true),
    ('public.reserve_for_payment(uuid,timestamptz,text,text,text)','  perform public.assert_not_tournament_finals_slot','  perform pilotoki_private.require_legacy_helloasso_resource(target_resource_id);
  perform public.assert_not_tournament_finals_slot',true),
    ('public.reserve_for_split_payment(uuid,timestamptz,uuid[])','  perform public.assert_not_tournament_finals_slot','  perform pilotoki_private.require_legacy_helloasso_resource(target_resource_id);
  perform public.assert_not_tournament_finals_slot',true),
    ('public.reserve_my_championship_match_for_payment(uuid,uuid,timestamptz)','  context := public.get_my_championship_reservation_context','  perform pilotoki_private.require_legacy_helloasso_resource(target_resource_id);
  context := public.get_my_championship_reservation_context',true),
    ('public.get_payment_for_checkout(uuid)','    and payment.payment_context=''reservation''','    and payment.payment_context=''reservation''
    and pilotoki_private.legacy_helloasso_club_allowed(resource.club_id)',true),
    ('public.get_payment_for_checkout(uuid)','    and payment.payment_context=''licence''','    and payment.payment_context=''licence''
    and pilotoki_private.legacy_helloasso_club_allowed(request.club_id)',true),
    ('public.simulate_licence_payment(uuid,text)','    and campaign.payment_mode = ''test''','    and campaign.payment_mode = ''test''
    and pilotoki_private.legacy_helloasso_club_allowed(request.club_id)',true)
,
    ('public.admin_prepare_tournament_stripe_refund_for_club(uuid,uuid,uuid,uuid,integer,text,uuid)','public.can_administer_club(target_club_id,''payments.manage'')','pilotoki_private.can_refund_existing_tournament_payment(target_club_id)',true),
    ('public.admin_record_tournament_manual_refund_for_club(uuid,uuid,uuid,uuid,integer,text,uuid)','public.can_administer_club(target_club_id,''payments.manage'')','pilotoki_private.can_refund_existing_tournament_payment(target_club_id)',true),
    ('public.admin_record_tournament_manual_receipt_for_club(uuid,uuid,uuid,text,integer,uuid)','  select * into tournament_row from public.tournaments','  perform pilotoki_private.require_shared_tournament_payments(target_club_id);
  select * into tournament_row from public.tournaments',true),
    ('public.admin_update_reservation_settings(integer,integer,integer,integer,integer,integer,integer,integer,integer,integer,boolean,text,integer)','  update public.club_reservation_settings','  if new_online_payment_enabled then
    perform pilotoki_private.require_legacy_helloasso_club(target_club_id);
  end if;
  update public.club_reservation_settings',true)
,
    ('public.get_my_tournament_stripe_payment(uuid)','  if not available and payment.id is null','  if not (pilotoki_private.shared_club_module_enabled(tournament_row.club_id,''tournaments'')
    and pilotoki_private.shared_club_module_enabled(tournament_row.club_id,''payments'')) then
    available:=false;
    manual_methods:=array[]::text[];
  end if;
  if not available and payment.id is null',true)
  ) v(signature,anchor,replacement,is_definer) loop
    fn:=to_regprocedure(item.signature);
    if fn is null then raise exception 'Missing RPC: %',item.signature; end if;
    select pg_get_functiondef(p.oid),replace(p.prosrc,chr(13),'')
      into definition,source_body from pg_proc p where p.oid=fn and p.prosecdef=item.is_definer;
    if not found or (not item.is_definer and (has_function_privilege('anon',fn,'execute') or has_function_privilege('authenticated',fn,'execute'))) then
      raise exception 'Unexpected RPC security: %',item.signature;
    end if;
    if position(item.replacement in source_body)>0 then continue; end if;
    if cardinality(string_to_array(source_body,item.anchor))<>2 then
      raise exception 'Unexpected RPC anchor: %',item.signature;
    end if;
    execute replace(replace(definition,chr(13),''),item.anchor,item.replacement);
  end loop;
end
$patch$;
commit;
