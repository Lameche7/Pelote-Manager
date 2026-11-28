-- Draft: tournament audience foundation. Deploy only after integration tests.
begin;
alter table public.tournaments
  add column if not exists audience text not null default 'external'
    check (audience in ('internal','external')),
  add column if not exists network_opening_notification boolean not null default false;
-- Existing tournaments are deliberately not opted into new network broadcasts.
alter table public.tournaments alter column network_opening_notification set default true;

create or replace function pilotoki_private.tournament_member_is_licensed(
  target_member_id uuid, target_club_id uuid
) returns boolean language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.club_members m
    join public.club_member_seasons ms on ms.club_member_id=m.id
    join public.club_seasons s on s.id=ms.club_season_id and s.club_id=m.club_id
    where m.id=target_member_id and m.club_id=target_club_id
      and m.is_active and s.is_active and ms.is_licensed
  );
$$;
revoke all on function pilotoki_private.tournament_member_is_licensed(uuid,uuid) from public,anon,authenticated;

create or replace function pilotoki_private.guard_internal_tournament_player()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare t public.tournaments%rowtype;
begin
  select * into t from public.tournaments where id=new.tournament_id for share;
  if t.audience='internal' and not pilotoki_private.tournament_member_is_licensed(new.member_id,t.club_id) then
    raise exception 'Ce tournoi est réservé aux licenciés du club organisateur.' using errcode='42501';
  end if;
  return new;
end;
$$;
revoke all on function pilotoki_private.guard_internal_tournament_player() from public,anon,authenticated;
drop trigger if exists guard_internal_tournament_player on public.tournament_team_players;
create trigger guard_internal_tournament_player before insert or update of member_id,tournament_id
on public.tournament_team_players for each row execute function pilotoki_private.guard_internal_tournament_player();

create or replace function public.admin_set_tournament_audience(
  target_tournament_id uuid, target_audience text, target_network_notification boolean default null
) returns void language plpgsql security definer set search_path = ''
as $$
declare t public.tournaments%rowtype;
declare platform_allowed boolean;
begin
  select * into t from public.tournaments where id=target_tournament_id for update;
  if not found or auth.uid() is null then raise exception 'Accès interdit' using errcode='42501'; end if;
  platform_allowed := coalesce(pilotoki_private.has_active_platform_lease(auth.uid(),t.club_id),false);
  if not platform_allowed and not coalesce(public.can_administer_club(t.club_id,'tournaments.manage'),false) then
    raise exception 'Accès interdit' using errcode='42501';
  end if;
  if target_audience is null or target_audience not in ('internal','external') then
    raise exception 'Type de tournoi invalide' using errcode='22023';
  end if;
  if t.status not in ('preparation','configuration') then
    raise exception 'Le type de tournoi ne peut plus être modifié après ouverture.';
  end if;
  if target_network_notification is not null and not platform_allowed then
    raise exception 'Réglage réservé au Super Admin' using errcode='42501';
  end if;
  if target_audience='internal' and exists (
    select 1 from public.tournament_team_players p
    where p.tournament_id=t.id and not pilotoki_private.tournament_member_is_licensed(p.member_id,t.club_id)
  ) then raise exception 'Des joueurs non licenciés sont déjà inscrits.'; end if;
  update public.tournaments set audience=target_audience,
    network_opening_notification=coalesce(target_network_notification,t.network_opening_notification)
  where id=t.id;
end;
$$;
revoke all on function public.admin_set_tournament_audience(uuid,text,boolean) from public,anon,authenticated;
grant execute on function public.admin_set_tournament_audience(uuid,text,boolean) to authenticated;
create or replace function public.admin_get_tournament_audience(target_tournament_id uuid)
returns jsonb language plpgsql stable security definer set search_path = ''
as $$
declare t public.tournaments%rowtype;
declare platform_allowed boolean;
begin
  select * into t from public.tournaments where id=target_tournament_id;
  if not found or auth.uid() is null then raise exception 'Accès interdit' using errcode='42501'; end if;
  platform_allowed := coalesce(pilotoki_private.has_active_platform_lease(auth.uid(),t.club_id),false);
  if not platform_allowed and not coalesce(public.can_administer_club(t.club_id,'tournaments.manage'),false) then
    raise exception 'Accès interdit' using errcode='42501';
  end if;
  return jsonb_build_object('audience',t.audience,'network_notification',t.network_opening_notification,
    'can_manage_network',platform_allowed,'editable',t.status in ('preparation','configuration'),
    'opening_sent',exists(select 1 from public.tournament_notification_events e
      where e.tournament_id=t.id and e.event_kind='registrations_opened'));
end;
$$;
revoke all on function public.admin_get_tournament_audience(uuid) from public,anon,authenticated;
grant execute on function public.admin_get_tournament_audience(uuid) to authenticated;

commit;
