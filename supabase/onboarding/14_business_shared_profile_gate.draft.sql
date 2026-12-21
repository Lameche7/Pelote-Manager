-- BUSINESS only; install after 10/13. Protect shared user identity fields
-- regardless of club administrator status. The reviewed linking workflows
-- already set the transaction-local flags after checking the identity/club.
begin;
create or replace function public.protect_profile_member_link()
returns trigger language plpgsql security definer set search_path=''
as $guard$
begin
  if coalesce(auth.role(),'')='authenticated' then
    if tg_op='INSERT' then
      if new.member_id is not null then
        raise exception 'Member links must be managed through link_profile_to_member' using errcode='42501';
      end if;
    elsif new.member_id is distinct from old.member_id
      and coalesce(current_setting('app.allow_profile_member_link',true),'off')<>'on' then
      raise exception 'Member links must be managed through link_profile_to_member' using errcode='42501';
    end if;
  end if;
  return new;
end
$guard$;
create or replace function public.protect_profile_sport_player_link()
returns trigger language plpgsql set search_path=''
as $guard$
begin
  if auth.uid() is not null then
    if tg_op='INSERT' then
      if new.sport_player_id is not null then
        raise exception 'Sport player links must be managed through a dedicated workflow' using errcode='42501';
      end if;
    elsif new.sport_player_id is distinct from old.sport_player_id
      and coalesce(current_setting('app.allow_profile_sport_player_link',true),'off')<>'on' then
      raise exception 'Sport player links must be managed through a dedicated workflow' using errcode='42501';
    end if;
  end if;
  return new;
end
$guard$;
create or replace function public.protect_profile_membership()
returns trigger language plpgsql security definer set search_path=''
as $guard$
begin
  if coalesce(auth.role(),'')='authenticated' then
    if tg_op='INSERT' then
      if new.membership_status is distinct from 'pending'::public.membership_status
        or new.membership_valid_until is not null or new.membership_validated_at is not null
        or new.membership_validated_by is not null then
        raise exception 'Le statut de licence ne peut pas être modifié directement' using errcode='42501';
      end if;
    elsif new.membership_status is distinct from old.membership_status
      or new.membership_valid_until is distinct from old.membership_valid_until
      or new.membership_validated_at is distinct from old.membership_validated_at
      or new.membership_validated_by is distinct from old.membership_validated_by then
      raise exception 'Le statut de licence ne peut pas être modifié directement' using errcode='42501';
    end if;
  end if;
  return new;
end
$guard$;
-- Existing UPDATE-only link triggers missed the initial profile INSERT.
drop trigger if exists protect_profile_member_link on public.profiles;
create trigger protect_profile_member_link before insert or update of member_id
on public.profiles for each row execute function public.protect_profile_member_link();
drop trigger if exists protect_profile_sport_player_link on public.profiles;
create trigger protect_profile_sport_player_link before insert or update of sport_player_id
on public.profiles for each row execute function public.protect_profile_sport_player_link();
-- Keep the existing membership and role triggers, ACLs and self-profile RLS.
commit;
