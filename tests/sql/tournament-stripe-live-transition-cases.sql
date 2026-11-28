-- Exercise the trusted callback with fictitious accounts only.
begin;
do $check$
declare
  b uuid := '00000000-0000-0000-0000-000000000002';
  actor uuid := '20000000-0000-0000-0000-000000000001';
  state text := repeat('e',64);
  next_state text := repeat('f',64);
  downgrade_state text := repeat('d',64);
begin
  insert into public.club_stripe_connections(club_id,stripe_account_id,livemode,charges_enabled,verified_at)
  values(b,'acct_SandboxTransitionCI',false,true,now())
  on conflict(club_id) do update set stripe_account_id=excluded.stripe_account_id,livemode=false,charges_enabled=true;
  insert into public.tournament_stripe_oauth_states(state_hash,club_id,actor_id,livemode,consumed_at)
  values(state,b,actor,true,now()),(next_state,b,actor,true,now()),(downgrade_state,b,actor,false,now());
  perform public.complete_tournament_stripe_oauth(state,actor,b,true,'acct_LiveTransitionCI',true);
  if not exists(select 1 from public.club_stripe_connections where club_id=b and livemode and stripe_account_id='acct_LiveTransitionCI') then
    raise exception 'Sandbox-to-live transition failed';
  end if;
  begin
    perform public.complete_tournament_stripe_oauth(next_state,actor,b,true,'acct_OtherLiveCI',true);
    raise exception 'Live account replaced' using errcode='XX000';
  exception when invalid_parameter_value then null; end;
  begin
    perform public.complete_tournament_stripe_oauth(downgrade_state,actor,b,false,'acct_SandboxTransitionCI',true);
    raise exception 'Live connection downgraded' using errcode='XX000';
  exception when invalid_parameter_value then null; end;
  if has_function_privilege('authenticated','public.complete_tournament_stripe_oauth(text,uuid,uuid,boolean,text,boolean)','EXECUTE') then
    raise exception 'Trusted completion exposed';
  end if;
end $check$;
rollback;
