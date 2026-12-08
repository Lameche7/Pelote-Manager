-- Experimental checkout persistence. Never apply to production directly.
alter table pilotoki_payment_private.helloasso_tournament_attempts
  add column checkout_redirect_url text;

-- A successful provider response can be stored once. Repeating the exact
-- same result is harmless; a different identifier or URL is never accepted.
create function pilotoki_payment_private.save_helloasso_tournament_checkout(
  target_attempt uuid, target_environment text, target_organization text,
  target_intent bigint, target_url text
) returns boolean language plpgsql security invoker set search_path = ''
as $$
declare
  attempt_row pilotoki_payment_private.helloasso_tournament_attempts%rowtype;
begin
  if target_attempt is null or target_environment is null
    or target_environment not in ('production','sandbox')
    or target_organization is null or target_intent is null or target_intent<=0
    or target_intent>9007199254740991 or target_url is null
    or length(target_url)>4096 or target_url ~ '[[:space:][:cntrl:]]'
    or position(chr(92) in target_url)>0
    or not (case when target_environment='production'
      then target_url ~ '^https://(www[.])?helloasso[.]com/'
      else target_url ~ '^https://(www[.])?helloasso-sandbox[.]com/' end)
  then return false; end if;
  select * into attempt_row
    from pilotoki_payment_private.helloasso_tournament_attempts
    where id=target_attempt and environment=target_environment
      and organization_slug=target_organization for update;
  if not found then return false; end if;
  if attempt_row.checkout_intent_id is not null then
    return coalesce(attempt_row.checkout_intent_id=target_intent
      and attempt_row.checkout_redirect_url=target_url
      and attempt_row.status='open',false);
  end if;
  if attempt_row.status<>'creating' then return false; end if;
  update pilotoki_payment_private.helloasso_tournament_attempts
    set checkout_intent_id=target_intent,checkout_redirect_url=target_url,status='open'
    where id=target_attempt;
  return true;
exception when unique_violation then return false;
end;
$$;

-- An ambiguous provider result keeps the registration locked against another
-- payment until reconciliation. It never marks an attempt as failed/expired.
create function pilotoki_payment_private.mark_helloasso_checkout_uncertain(
  target_attempt uuid, target_environment text, target_organization text
) returns boolean language plpgsql security invoker set search_path = ''
as $$
begin
  update pilotoki_payment_private.helloasso_tournament_attempts
    set status='uncertain'
    where id=target_attempt and environment=target_environment
      and organization_slug=target_organization and status in ('creating','uncertain')
      and checkout_intent_id is null;
  return found;
end;
$$;

create function pilotoki_payment_private.guard_helloasso_checkout_redirect()
returns trigger language plpgsql security invoker set search_path = ''
as $$
begin
  if tg_op='UPDATE' and old.checkout_redirect_url is not null
    and new.checkout_redirect_url is distinct from old.checkout_redirect_url
  then raise exception 'Immutable checkout redirect' using errcode='23514'; end if;
  if new.checkout_redirect_url is not null and (
    new.checkout_intent_id is null or length(new.checkout_redirect_url)>4096
    or new.checkout_redirect_url ~ '[[:space:][:cntrl:]]'
    or position(chr(92) in new.checkout_redirect_url)>0
    or not (case when new.environment='production'
      then new.checkout_redirect_url ~ '^https://(www[.])?helloasso[.]com/'
      else new.checkout_redirect_url ~ '^https://(www[.])?helloasso-sandbox[.]com/' end)
  ) then raise exception 'Invalid checkout redirect' using errcode='23514'; end if;
  return new;
end;
$$;
create trigger guard_helloasso_checkout_redirect
before insert or update on pilotoki_payment_private.helloasso_tournament_attempts
for each row execute function pilotoki_payment_private.guard_helloasso_checkout_redirect();

revoke all on function pilotoki_payment_private.save_helloasso_tournament_checkout(uuid,text,text,bigint,text) from public,anon,authenticated;
revoke all on function pilotoki_payment_private.mark_helloasso_checkout_uncertain(uuid,text,text) from public,anon,authenticated;
revoke all on function pilotoki_payment_private.guard_helloasso_checkout_redirect() from public,anon,authenticated;
grant execute on function pilotoki_payment_private.save_helloasso_tournament_checkout(uuid,text,text,bigint,text) to service_role;
grant execute on function pilotoki_payment_private.mark_helloasso_checkout_uncertain(uuid,text,text) to service_role;
grant execute on function pilotoki_payment_private.guard_helloasso_checkout_redirect() to service_role;
