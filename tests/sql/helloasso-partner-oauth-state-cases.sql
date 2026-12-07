-- Ephemeral database only.
begin;
set local role service_role;
do $check$
declare
  club_a uuid := '00000000-0000-0000-0000-000000000001';
  club_b uuid := '00000000-0000-0000-0000-000000000002';
  actor_a uuid := '20000000-0000-0000-0000-000000000001';
  actor_b uuid := '20000000-0000-0000-0000-000000000002';
  valid_hash text := repeat('a',64);
  expired_hash text := repeat('b',64);
  callback text := 'https://example.test/helloasso/callback';
  envelope jsonb := jsonb_build_object('version',1,'keyVersion','ci-v1','nonce','fixture','ciphertext','fixture');
begin
  insert into pilotoki_payment_private.helloasso_oauth_states
    (state_hash,club_id,actor_id,environment,redirect_uri,verifier_envelope)
  values (valid_hash,club_a,actor_a,'sandbox',callback,envelope);

  insert into pilotoki_payment_private.helloasso_oauth_states
    (state_hash,club_id,actor_id,environment,redirect_uri,verifier_envelope,created_at,expires_at)
  values (expired_hash,club_a,actor_a,'sandbox',callback,envelope,
    now()-interval '11 minutes',now()-interval '1 minute');

  if exists (select 1 from pilotoki_payment_private.consume_helloasso_oauth_state(
    valid_hash,actor_b,club_a,'sandbox',callback)) then
    raise exception 'Wrong actor accepted';
  end if;
  if exists (select 1 from pilotoki_payment_private.consume_helloasso_oauth_state(
    valid_hash,actor_a,club_b,'sandbox',callback)) then
    raise exception 'Wrong club accepted';
  end if;
  if exists (select 1 from pilotoki_payment_private.consume_helloasso_oauth_state(
    valid_hash,actor_a,club_a,'production',callback)) then
    raise exception 'Wrong environment accepted';
  end if;
  if exists (select 1 from pilotoki_payment_private.consume_helloasso_oauth_state(
    valid_hash,actor_a,club_a,'sandbox','https://example.test/other')) then
    raise exception 'Wrong redirect accepted';
  end if;
  if exists (select 1 from pilotoki_payment_private.consume_helloasso_oauth_state(
    expired_hash,actor_a,club_a,'sandbox',callback)) then
    raise exception 'Expired authorization accepted';
  end if;
  if exists (select 1 from pilotoki_payment_private.consume_helloasso_oauth_state(
    repeat('c',64),actor_a,club_a,'sandbox',callback)) then
    raise exception 'Unknown authorization accepted';
  end if;
  if (select s.verifier_envelope from pilotoki_payment_private.consume_helloasso_oauth_state(
    valid_hash,actor_a,club_a,'sandbox',callback) s) is distinct from envelope then
    raise exception 'Valid authorization not consumed';
  end if;
  if exists (select 1 from pilotoki_payment_private.consume_helloasso_oauth_state(
    valid_hash,actor_a,club_a,'sandbox',callback)) then
    raise exception 'Authorization replay accepted';
  end if;
end;
$check$;
reset role;

do $check$
declare
  actor text;
  privilege text;
begin
  foreach actor in array array['anon','authenticated'] loop
    if has_function_privilege(actor,
      'pilotoki_payment_private.consume_helloasso_oauth_state(text,uuid,uuid,text,text)','EXECUTE') then
      raise exception 'Unauthorized execution granted to %',actor;
    end if;
    foreach privilege in array array['SELECT','INSERT','UPDATE','DELETE'] loop
      if has_table_privilege(actor,'pilotoki_payment_private.helloasso_oauth_states',privilege) then
        raise exception 'Unauthorized table privilege % for %',privilege,actor;
      end if;
    end loop;
  end loop;
end;
$check$;
rollback;
