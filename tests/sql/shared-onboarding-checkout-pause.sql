\set ON_ERROR_STOP on
-- Reduced isolated schema, actual pause RPC and insertion triggers.
begin;
select set_config('fixture.checkout_club',(select id::text from public.clubs where slug='new-club'),true);
update pilotoki_private.club_module_profiles set modules=modules||'{"tournaments":true,"payments":true}'
where club_id=current_setting('fixture.checkout_club')::uuid;
insert into public.tournament_stripe_payment_attempts(id,club_id,status,livemode,amount_cents) values
 ('37000000-0000-0000-0000-000000000001',current_setting('fixture.checkout_club')::uuid,'creating',true,1000),
 ('37000000-0000-0000-0000-000000000002',current_setting('fixture.checkout_club')::uuid,'open',false,1000),
 ('37000000-0000-0000-0000-000000000003',current_setting('fixture.checkout_club')::uuid,'processing',true,1000),
 ('37000000-0000-0000-0000-000000000004','00000000-0000-0000-0000-000000000001','open',true,1000);
insert into public.tournament_stripe_diagnostic_attempts(club_id,status)
values(current_setting('fixture.checkout_club')::uuid,'open');
set local request.jwt.claim.role='service_role';
do $test$
declare cid uuid:=current_setting('fixture.checkout_club')::uuid;
 platform_id constant uuid:='00000000-0000-0000-0000-000000000031';
begin
  if has_function_privilege('authenticated','public.business_get_shared_pause_blocker_count(uuid,uuid)','execute')
    or has_function_privilege('anon','public.business_get_shared_pause_blocker_count(uuid,uuid)','execute') then
    raise exception 'Blocker count exposed';
  end if;
  begin
    perform public.business_get_shared_pause_blocker_count('00000000-0000-0000-0000-000000000032',cid);
    raise exception 'Foreign mapping accepted';
  exception when no_data_found then null; end;
  for i in 1..4 loop
    if public.business_get_shared_pause_blocker_count(platform_id,cid)<>5-i then
      raise exception 'Wrong unresolved checkout count';
    end if;
    begin
      perform public.business_set_shared_access_state(platform_id,cid,0,true);
      raise exception 'Pause accepted with unresolved checkout';
    exception when object_not_in_prerequisite_state then
      if sqlerrm<>'Sessions Stripe à régulariser avant la suspension' then raise; end if;
    end;
    if public.business_get_shared_access_state(platform_id,cid)<>'{"paused":false,"revision":0}'::jsonb then
      raise exception 'Failed pause changed state'; end if;
    if i=1 then update public.tournament_stripe_payment_attempts set status='expired'
      where id='37000000-0000-0000-0000-000000000001';
    elsif i=2 then update public.tournament_stripe_payment_attempts set status='expired'
      where id='37000000-0000-0000-0000-000000000002';
    elsif i=3 then update public.tournament_stripe_payment_attempts set status='paid',stripe_payment_intent_id='pi_fixture'
      where id='37000000-0000-0000-0000-000000000003';
    else update public.tournament_stripe_diagnostic_attempts set status='expired' where club_id=cid;
    end if;
  end loop;
  if public.business_get_shared_pause_blocker_count(platform_id,cid)<>0 then
    raise exception 'Settled sessions counted as blockers'; end if;
  if public.business_set_shared_access_state(platform_id,cid,0,true)<>'{"paused":true,"revision":1}'::jsonb then
    raise exception 'Settled attempts still block pause'; end if;
  begin
    insert into public.tournament_stripe_payment_attempts(id,club_id,status,livemode,amount_cents)
    values(gen_random_uuid(),cid,'creating',true,1000);
    raise exception 'New attempt allowed during pause';
  exception when insufficient_privilege then null; end;
  begin
    insert into public.tournament_stripe_diagnostic_attempts(club_id,status) values(cid,'creating');
    raise exception 'New diagnostic allowed during pause';
  exception when insufficient_privilege then null; end;
  update public.tournament_stripe_payment_attempts set status='paid',stripe_payment_intent_id='pi_latefixture'
    where id='37000000-0000-0000-0000-000000000001';
  if not found then raise exception 'Late settlement refused'; end if;
  if public.business_set_shared_access_state(platform_id,cid,1,false)<>'{"paused":false,"revision":2}'::jsonb then
    raise exception 'Resume failed'; end if;
  insert into public.tournament_stripe_diagnostic_attempts(club_id,status) values(cid,'creating');
end
$test$;
rollback;
