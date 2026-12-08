begin;
do $$
declare
  fn record;
  role_name text;
begin
  if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='pilotoki_payment_private'
      and has_function_privilege('pilotoki_ha_sandbox_user',p.oid,'EXECUTE'))<>18
  then raise exception 'Unexpected user grant count'; end if;
  for fn in select p.oid,p.prosecdef,p.proconfig from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='pilotoki_payment_private'
      and has_function_privilege('pilotoki_ha_sandbox_user',p.oid,'EXECUTE')
  loop
    if not fn.prosecdef or not ('search_path=""'=any(fn.proconfig))
    then raise exception 'Unsafe entry configuration: %',fn.oid::regprocedure; end if;
    foreach role_name in array array['anon','authenticated','service_role','pilotoki_ha_sandbox_webhook','pilotoki_ha_sandbox_maintenance'] loop
      if has_function_privilege(role_name,fn.oid,'EXECUTE')
      then raise exception 'User service privilege leaked: %',role_name; end if;
    end loop;
  end loop;
end;
$$;
-- Freeze the reviewed owner mapping. No administrator-owned wrapper,
-- login-capable owner, inherited membership or RLS bypass may reappear.
do $audit$
declare
  entry record;
  owner_row record;
  owner_count integer;
begin
  for entry in select * from (values
    ('return','return'),('prepare','prepare'),('save','checkout_write'),
    ('uncertain','checkout_write'),('recovery','recovery'),
    ('checkout_key','checkout_key'),('inspection_key','checkout_key'),
    ('refund_outcome','refund_outcome'),('prepare_refund','refund_prepare'),
    ('claim_refund','refund_prepare'),('refund_sources','refund_read'),
    ('refund_history','refund_read'),('refund_key','refund_key'),
    ('preferences','preferences'),('select','preferences'),('clear','preferences'),
    ('route','route'),('dispatch','route')
  ) as expected(fn,suffix)
  loop
    select count(*) into owner_count from pg_proc p
      join pg_namespace n on n.oid=p.pronamespace
      join pg_roles r on r.oid=p.proowner
      where n.nspname='pilotoki_payment_private'
        and p.proname='user_sandbox_ha_'||entry.fn
        and r.rolname='pilotoki_ha_user_'||entry.suffix||'_owner';
    if owner_count<>1 then raise exception 'Unexpected sandbox function owner: %',entry.fn; end if;
  end loop;
  for owner_row in select * from pg_roles where rolname like 'pilotoki_ha_user_%_owner'
  loop
    if owner_row.rolcanlogin or owner_row.rolsuper or owner_row.rolinherit
      or owner_row.rolcreaterole or owner_row.rolcreatedb or owner_row.rolreplication
      or owner_row.rolbypassrls
      or exists(select 1 from pg_auth_members m where m.member=owner_row.oid)
      or pg_has_role('pilotoki_ha_sandbox_user',owner_row.oid,'MEMBER')
      or pg_has_role('pilotoki_ha_sandbox_webhook',owner_row.oid,'MEMBER')
      or pg_has_role('pilotoki_ha_sandbox_maintenance',owner_row.oid,'MEMBER')
    then raise exception 'Unsafe sandbox owner role: %',owner_row.rolname; end if;
    if owner_row.rolname not in ('pilotoki_ha_user_checkout_key_owner','pilotoki_ha_user_refund_key_owner')
      and has_column_privilege(owner_row.oid,'pilotoki_payment_private.helloasso_credentials','ciphertext','SELECT')
    then raise exception 'Unexpected encrypted credential access: %',owner_row.rolname; end if;
    if has_column_privilege(owner_row.oid,'pilotoki_payment_private.helloasso_credentials','ciphertext','UPDATE')
      or has_column_privilege(owner_row.oid,'pilotoki_payment_private.helloasso_tournament_attempts','amount_cents','UPDATE')
      or has_column_privilege(owner_row.oid,'pilotoki_payment_private.helloasso_tournament_attempts','payment_id','UPDATE')
      or has_column_privilege(owner_row.oid,'pilotoki_payment_private.helloasso_tournament_refunds','amount_cents','UPDATE')
    then raise exception 'Unexpected financial write privilege: %',owner_row.rolname; end if;
  end loop;
end;
$audit$;
set local role pilotoki_ha_sandbox_user;
do $$
declare
  missing uuid := gen_random_uuid();
begin
  if pilotoki_payment_private.user_sandbox_ha_route(missing,missing) is not null
    or pilotoki_payment_private.user_sandbox_ha_dispatch(missing,missing) is not null
    or pilotoki_payment_private.user_sandbox_ha_return(missing,missing) is not null
    or pilotoki_payment_private.user_sandbox_ha_preferences(missing,missing) is not null
    or pilotoki_payment_private.user_sandbox_ha_recovery(missing,missing) is not null
    or pilotoki_payment_private.user_sandbox_ha_refund_sources(missing,missing,missing,missing) is not null
    or pilotoki_payment_private.user_sandbox_ha_refund_history(missing,missing,missing,missing) is not null
  then raise exception 'Unknown actor or transaction exposed'; end if;
  if pilotoki_payment_private.user_sandbox_ha_select(missing,missing)
    or pilotoki_payment_private.user_sandbox_ha_clear(missing,missing)
    or pilotoki_payment_private.user_sandbox_ha_save(missing,'fixture',1,'https://www.helloasso-sandbox.com/checkout/1')
    or pilotoki_payment_private.user_sandbox_ha_uncertain(missing,'fixture')
    or pilotoki_payment_private.user_sandbox_ha_refund_outcome(missing,missing,missing,'pending')
  then raise exception 'Unknown transaction accepted'; end if;
  -- A technical user must not be able to assume either background role.
  if pg_has_role(current_user,'pilotoki_ha_sandbox_webhook','MEMBER')
    or pg_has_role(current_user,'pilotoki_ha_sandbox_maintenance','MEMBER')
  then raise exception 'Background role membership exposed'; end if;
  -- No direct write or read of the payment ledger, even in sandbox.
  if has_table_privilege(current_user,'pilotoki_payment_private.helloasso_tournament_attempts','SELECT,INSERT,UPDATE,DELETE')
    or has_table_privilege(current_user,'pilotoki_payment_private.helloasso_tournament_refunds','SELECT,INSERT,UPDATE,DELETE')
    or has_table_privilege(current_user,'pilotoki_payment_private.helloasso_tournament_verification_queue','SELECT,INSERT,UPDATE,DELETE')
  then raise exception 'Direct payment ledger privilege exposed'; end if;
  if has_table_privilege(current_user,'pilotoki_payment_private.helloasso_credentials','SELECT')
    or has_function_privilege(current_user,'pilotoki_payment_private.prepare_helloasso_tournament_checkout(uuid,uuid,text)','EXECUTE')
    or has_function_privilege(current_user,'pilotoki_payment_private.confirm_sandbox_ha_payment(uuid,uuid,uuid,text,bigint,bigint,bigint,integer,bigint,uuid)','EXECUTE')
  then raise exception 'Underlying privilege exposed'; end if;
end;
$$;
-- Exercise successful calls through the restricted owners, not just missing IDs.
reset role;
select set_config('pilotoki.test_user_tour',gen_random_uuid()::text,true);
select set_config('pilotoki.test_user_team',gen_random_uuid()::text,true);
select set_config('pilotoki.test_user_team2',gen_random_uuid()::text,true);
select set_config('pilotoki.test_user_team3',gen_random_uuid()::text,true);
select set_config('pilotoki.test_user_attempt',gen_random_uuid()::text,true);
select set_config('pilotoki.test_user_attempt2',gen_random_uuid()::text,true);
do $$
declare
  club uuid:='00000000-0000-0000-0000-000000000002';
  actor uuid:='20000000-0000-0000-0000-000000000004';
  tour uuid:=current_setting('pilotoki.test_user_tour')::uuid;
  team uuid:=current_setting('pilotoki.test_user_team')::uuid;
  cred uuid;
  slug text;
begin
  insert into public.tournaments(id,club_id) values(tour,club);
  insert into public.tournament_teams(id,tournament_id,submitted_by,registration_price_cents)
    values(team,tour,actor,3000),
          (current_setting('pilotoki.test_user_team2')::uuid,tour,actor,3000),
          (current_setting('pilotoki.test_user_team3')::uuid,tour,actor,3000);
  select credential_ref,organization_slug into cred,slug
    from pilotoki_payment_private.helloasso_connections where club_id=club and environment='sandbox';
  if not found then
    cred:=gen_random_uuid();
    slug:='ci-user-boundary';
    insert into pilotoki_payment_private.helloasso_connections
      (club_id,environment,organization_slug,credential_ref,verified_at,charges_enabled,cash_in_compliance)
      values(club,'sandbox',slug,cred,now(),true,'eligible');
  else
    update pilotoki_payment_private.helloasso_connections
      set verified_at=now(),disconnected_at=null,charges_enabled=true,cash_in_compliance='eligible'
      where credential_ref=cred;
  end if;
  perform set_config('pilotoki.test_user_slug',slug,true);
  insert into pilotoki_payment_private.helloasso_credentials
    (credential_ref,key_version,nonce,ciphertext,access_expires_at,refresh_expires_at)
    values(cred,'ci-v1',repeat('A',16),repeat('B',32),now()+interval '20 minutes',now()+interval '1 day')
    on conflict (credential_ref) do update set
      key_version=excluded.key_version,nonce=excluded.nonce,ciphertext=excluded.ciphertext,
      access_expires_at=excluded.access_expires_at,refresh_expires_at=excluded.refresh_expires_at,
      reconnect_required=false,refresh_claim=null,refresh_started_at=null;
  insert into pilotoki_payment_private.activity_preferences(club_id,environment,activity,provider)
    values(club,'sandbox','tournament','helloasso')
    on conflict (club_id,environment,activity) do update set provider=excluded.provider;
  perform set_config('pilotoki.test_user_cred',cred::text,true);
  insert into pilotoki_payment_private.helloasso_tournament_attempts
    (id,club_id,tournament_id,team_id,environment,organization_slug,credential_ref,amount_cents)
    values(current_setting('pilotoki.test_user_attempt')::uuid,club,tour,team,'sandbox',slug,cred,3000),
          (current_setting('pilotoki.test_user_attempt2')::uuid,club,tour,current_setting('pilotoki.test_user_team2')::uuid,'sandbox',slug,cred,3000);
end;
$$;
set local role pilotoki_ha_sandbox_user;
do $$
declare
  actor uuid:='20000000-0000-0000-0000-000000000004';
  team uuid:=current_setting('pilotoki.test_user_team')::uuid;
  attempt uuid:=current_setting('pilotoki.test_user_attempt')::uuid;
  uncertain_attempt uuid:=current_setting('pilotoki.test_user_attempt2')::uuid;
  url text:='https://www.helloasso-sandbox.com/checkout/998799';
  club uuid:='00000000-0000-0000-0000-000000000002';
  new_team uuid:=current_setting('pilotoki.test_user_team3')::uuid;
  cred uuid:=current_setting('pilotoki.test_user_cred')::uuid;
  slug text:=current_setting('pilotoki.test_user_slug');
  prepared jsonb;
  repeated jsonb;
  new_attempt uuid;
begin
  begin
    perform pilotoki_payment_private.user_sandbox_ha_prepare(gen_random_uuid(),new_team);
    raise exception 'Another player could prepare checkout';
  exception when insufficient_privilege then null;
  end;
  if pilotoki_payment_private.user_sandbox_ha_route(actor,new_team) is distinct from '{"route":"helloasso","action":"start"}'::jsonb
    or pilotoki_payment_private.user_sandbox_ha_dispatch(actor,new_team) is distinct from '{"route":"helloasso","action":"start"}'::jsonb
    or pilotoki_payment_private.user_sandbox_ha_dispatch(gen_random_uuid(),new_team) is not null
  then raise exception 'Restricted initial route failed'; end if;
  prepared:=pilotoki_payment_private.user_sandbox_ha_prepare(actor,new_team);
  new_attempt:=(prepared->>'attempt_id')::uuid;
  if new_attempt is null or prepared->>'action' is distinct from 'create'
    or prepared->>'club_id' is distinct from club::text
    or prepared->>'team_id' is distinct from new_team::text
    or prepared->>'environment' is distinct from 'sandbox'
    or prepared->>'amount_cents' is distinct from '3000'
  then raise exception 'Restricted checkout preparation failed: %',prepared; end if;
  if pilotoki_payment_private.user_sandbox_ha_route(actor,new_team) is distinct from '{"route":"helloasso","action":"review"}'::jsonb
    or pilotoki_payment_private.user_sandbox_ha_dispatch(actor,new_team) is distinct from '{"route":"helloasso","action":"review"}'::jsonb
  then raise exception 'Restricted existing payment route failed'; end if;
  repeated:=pilotoki_payment_private.user_sandbox_ha_prepare(actor,new_team);
  if repeated->>'action' is distinct from 'reconcile'
    or repeated->>'attempt_id' is distinct from new_attempt::text
  then raise exception 'Restricted checkout preparation duplicated attempt'; end if;
  if pilotoki_payment_private.user_sandbox_ha_checkout_key(new_attempt,club,slug,cred)
    is distinct from jsonb_build_object('key_version','ci-v1','nonce',repeat('A',16),'ciphertext',repeat('B',32))
  then raise exception 'Restricted checkout credential lookup failed'; end if;
  if pilotoki_payment_private.user_sandbox_ha_checkout_key(new_attempt,gen_random_uuid(),slug,cred) is not null
    or pilotoki_payment_private.user_sandbox_ha_checkout_key(new_attempt,club,slug,gen_random_uuid()) is not null
  then raise exception 'Restricted checkout credential scope leak'; end if;
  if pilotoki_payment_private.user_sandbox_ha_return(actor,attempt)->>'status' is distinct from 'pending_verification'
    or pilotoki_payment_private.user_sandbox_ha_recovery(actor,team)->>'attempt_id' is distinct from attempt::text
    or pilotoki_payment_private.user_sandbox_ha_return(gen_random_uuid(),attempt) is not null
    or pilotoki_payment_private.user_sandbox_ha_recovery(gen_random_uuid(),team) is not null
  then raise exception 'Restricted return or recovery scope failed'; end if;
  if pilotoki_payment_private.user_sandbox_ha_save(attempt,'wrong-club',998799,url)
  then raise exception 'Wrong beneficiary accepted'; end if;
  if not pilotoki_payment_private.user_sandbox_ha_save(attempt,current_setting('pilotoki.test_user_slug'),998799,url)
    or not pilotoki_payment_private.user_sandbox_ha_save(attempt,current_setting('pilotoki.test_user_slug'),998799,url)
  then raise exception 'Restricted checkout persistence failed'; end if;
  if pilotoki_payment_private.user_sandbox_ha_save(attempt,current_setting('pilotoki.test_user_slug'),998798,url)
    or pilotoki_payment_private.user_sandbox_ha_uncertain(attempt,current_setting('pilotoki.test_user_slug'))
  then raise exception 'Persisted checkout changed'; end if;
  if not pilotoki_payment_private.user_sandbox_ha_uncertain(uncertain_attempt,current_setting('pilotoki.test_user_slug'))
    or pilotoki_payment_private.user_sandbox_ha_save(uncertain_attempt,current_setting('pilotoki.test_user_slug'),998797,url)
  then raise exception 'Restricted uncertain transition failed'; end if;
  if pilotoki_payment_private.user_sandbox_ha_return(actor,attempt)->>'status' is distinct from 'pending_verification'
    or pilotoki_payment_private.user_sandbox_ha_recovery(actor,team)->>'status' is distinct from 'open'
  then raise exception 'Checkout response incorrectly confirmed or lost'; end if;
end;
$$;
-- Authorized settings and fail-closed routing through the actual user wrappers.
reset role;
insert into public.club_role_permissions(role_id,permission_key)
  values ('10000000-0000-0000-0000-000000000001','payments.manage') on conflict do nothing;
-- A disposable, short-lived lease gives this actor access to the second club.
insert into pilotoki_private.platform_admin_leases(business_user_id,club_id,expires_at)
  values ('20000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000002',now()+interval '2 minutes')
  on conflict (business_user_id) do update set club_id=excluded.club_id,created_at=now(),expires_at=excluded.expires_at,revoked_at=null;
select set_config('pilotoki.test_user_team4',gen_random_uuid()::text,true);
insert into public.tournament_teams(id,tournament_id,submitted_by,registration_price_cents)
  values(current_setting('pilotoki.test_user_team4')::uuid,current_setting('pilotoki.test_user_tour')::uuid,'20000000-0000-0000-0000-000000000004',3000);
insert into pilotoki_payment_private.activity_preferences(club_id,environment,activity,provider)
  values('00000000-0000-0000-0000-000000000002','production','tournament','helloasso')
  on conflict(club_id,environment,activity) do update set provider=excluded.provider;
set local role pilotoki_ha_sandbox_user;
do $$
declare
  admin_actor uuid:='20000000-0000-0000-0000-000000000001';
  player uuid:='20000000-0000-0000-0000-000000000004';
  club uuid:='00000000-0000-0000-0000-000000000002';
  team uuid:=current_setting('pilotoki.test_user_team4')::uuid;
  existing_team uuid:=current_setting('pilotoki.test_user_team3')::uuid;
begin
  if pilotoki_payment_private.user_sandbox_ha_preferences(admin_actor,club)->>'tournament' is distinct from 'helloasso'
    or pilotoki_payment_private.user_sandbox_ha_preferences(gen_random_uuid(),club) is not null
    or pilotoki_payment_private.user_sandbox_ha_clear(gen_random_uuid(),club)
  then raise exception 'Restricted preference authorization failed'; end if;
  if not pilotoki_payment_private.user_sandbox_ha_clear(admin_actor,club)
    or pilotoki_payment_private.user_sandbox_ha_preferences(admin_actor,club) ? 'tournament'
  then raise exception 'Restricted preference clear failed'; end if;
  if pilotoki_payment_private.user_sandbox_ha_dispatch(player,team) is distinct from '{"route":"blocked"}'::jsonb
    or pilotoki_payment_private.user_sandbox_ha_dispatch(player,existing_team) is distinct from '{"route":"helloasso","action":"review"}'::jsonb
  then raise exception 'Production preference guard or historical routing failed'; end if;
  if not pilotoki_payment_private.user_sandbox_ha_select(admin_actor,club)
    or pilotoki_payment_private.user_sandbox_ha_preferences(admin_actor,club)->>'tournament' is distinct from 'helloasso'
    or pilotoki_payment_private.user_sandbox_ha_dispatch(player,team) is distinct from '{"route":"helloasso","action":"start"}'::jsonb
  then raise exception 'Restricted preference activation failed'; end if;
end;
$$;
-- Full synthetic refund lifecycle through restricted user-facing wrappers.
reset role;
update pilotoki_payment_private.helloasso_connections set refunds_enabled=true
  where credential_ref=current_setting('pilotoki.test_user_cred')::uuid;
update pilotoki_payment_private.helloasso_tournament_attempts
  set status='paid',order_id=998782,payment_id=998783,paid_at=clock_timestamp()
  where id=current_setting('pilotoki.test_user_attempt')::uuid;
set local role pilotoki_ha_sandbox_user;
do $$
declare
  actor uuid:='20000000-0000-0000-0000-000000000001';
  club uuid:='00000000-0000-0000-0000-000000000002';
  tour uuid:=current_setting('pilotoki.test_user_tour')::uuid;
  team uuid:=current_setting('pilotoki.test_user_team')::uuid;
  attempt uuid:=current_setting('pilotoki.test_user_attempt')::uuid;
  refund uuid;
  submission uuid;
  result jsonb;
begin
  if pilotoki_payment_private.user_sandbox_ha_refund_sources(actor,club,tour,team)
    is distinct from jsonb_build_array(jsonb_build_object('attempt_id',attempt,'amount_cents',3000,'environment','sandbox'))
    or pilotoki_payment_private.user_sandbox_ha_refund_history(actor,club,tour,team) is distinct from '[]'::jsonb
  then raise exception 'Restricted refund read failed'; end if;
  if pilotoki_payment_private.user_sandbox_ha_prepare_refund(gen_random_uuid(),club,tour,team,attempt) is not null
    or pilotoki_payment_private.user_sandbox_ha_prepare_refund(actor,club,tour,gen_random_uuid(),attempt) is not null
  then raise exception 'Restricted refund authorization failed'; end if;
  result:=pilotoki_payment_private.user_sandbox_ha_prepare_refund(actor,club,tour,team,attempt);
  refund:=(result->>'refund_id')::uuid;
  if refund is null or result->>'action' is distinct from 'prepared' or result->>'amount_cents' is distinct from '3000'
  then raise exception 'Restricted refund preparation failed: %',result; end if;
  result:=pilotoki_payment_private.user_sandbox_ha_prepare_refund(actor,club,tour,team,attempt);
  if result->>'action' is distinct from 'reconcile' or result->>'refund_id' is distinct from refund::text
    or pilotoki_payment_private.user_sandbox_ha_refund_sources(actor,club,tour,team) is distinct from '[]'::jsonb
  then raise exception 'Restricted duplicate refund preparation'; end if;
  result:=pilotoki_payment_private.user_sandbox_ha_claim_refund(refund,actor,club);
  submission:=(result->>'submission_id')::uuid;
  if submission is null or result->>'amount_cents' is distinct from '3000'
    or pilotoki_payment_private.user_sandbox_ha_claim_refund(refund,actor,club) is not null
  then raise exception 'Restricted one-shot refund claim failed'; end if;
  if pilotoki_payment_private.user_sandbox_ha_refund_key(refund,submission,actor,club)
    is distinct from jsonb_build_object('key_version','ci-v1','nonce',repeat('A',16),'ciphertext',repeat('B',32))
    or pilotoki_payment_private.user_sandbox_ha_refund_key(refund,gen_random_uuid(),actor,club) is not null
    or pilotoki_payment_private.user_sandbox_ha_refund_key(refund,submission,gen_random_uuid(),club) is not null
  then raise exception 'Restricted refund credential scope failed'; end if;
  if pilotoki_payment_private.user_sandbox_ha_refund_outcome(refund,submission,club,'succeeded')
    or pilotoki_payment_private.user_sandbox_ha_refund_outcome(refund,gen_random_uuid(),club,'uncertain')
  then raise exception 'Unauthorized refund outcome accepted'; end if;
  if not pilotoki_payment_private.user_sandbox_ha_refund_outcome(refund,submission,club,'uncertain')
    or not pilotoki_payment_private.user_sandbox_ha_refund_outcome(refund,submission,club,'uncertain')
  then raise exception 'Restricted refund outcome persistence failed'; end if;
  if pilotoki_payment_private.user_sandbox_ha_refund_key(refund,submission,actor,club) is not null
    or pilotoki_payment_private.user_sandbox_ha_claim_refund(refund,actor,club) is not null
    or pilotoki_payment_private.user_sandbox_ha_refund_history(actor,club,tour,team)->0->>'status' is distinct from 'uncertain'
  then raise exception 'Ambiguous refund could be retried or history lost'; end if;
end;
$$;
reset role;
do $$
begin
  if not exists(select 1 from pilotoki_payment_private.helloasso_tournament_attempts
    where id=current_setting('pilotoki.test_user_attempt')::uuid and status='paid' and amount_cents=3000)
  then raise exception 'Refund submission modified original payment'; end if;
end;
$$;
rollback;
