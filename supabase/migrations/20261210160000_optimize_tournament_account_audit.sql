begin;

-- Cache one candidate evaluation per active native participation. A lateral
-- scalar subquery can be flattened and reevaluated for each JSON field.
create or replace function public.admin_list_tournament_account_audit_v2(
  target_tournament_id uuid, target_club_id uuid default null
) returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  current_club uuid := pilotoki_private.require_tournament_account_audit_scope(target_tournament_id,target_club_id);
  imported jsonb;
  native jsonb;
begin
  imported := case when target_club_id is null then public.admin_list_tournament_account_audit(target_tournament_id)
    else public.admin_list_tournament_account_audit_for_club(current_club,target_tournament_id) end;

  -- Imported identities may participate in several teams. Flag a confirmed,
  -- exact-name candidate only if at least one active participation lacks access.
  select coalesce(jsonb_agg(imported_row.item || jsonb_build_object(
    'needsLink', imported_row.item->>'status' is distinct from 'recognized'
      and exists (
        select 1
        from jsonb_array_elements(coalesce(imported_row.item->'candidates','[]'::jsonb)) candidate
        join public.profiles pr on pr.id=(candidate->>'id')::uuid
        join auth.users u on u.id=pr.id
        where u.email_confirmed_at is not null
          and nullif(btrim(u.email),'') is not null
          and lower(btrim(u.email))=lower(btrim(pr.email))
          and nullif(public.normalize_member_identity(imported_row.item->>'firstName'),'') is not null
          and nullif(public.normalize_member_identity(imported_row.item->>'lastName'),'') is not null
          and public.normalize_member_identity(candidate->>'firstName')=public.normalize_member_identity(imported_row.item->>'firstName')
          and public.normalize_member_identity(candidate->>'lastName')=public.normalize_member_identity(imported_row.item->>'lastName')
          and exists (
            select 1
            from public.tournament_team_players p
            join public.tournament_teams t on t.id=p.team_id and t.tournament_id=p.tournament_id
            where p.external_identity_id=(imported_row.item->>'externalIdentityId')::uuid
              and p.tournament_id=target_tournament_id and t.status in ('pending','accepted')
              and not public.tournament_profile_is_linked_to_team(t.id,pr.id)
          )
      )
  ) order by imported_row.ordinality),'[]'::jsonb)
  into imported
  from jsonb_array_elements(coalesce(imported,'[]'::jsonb)) with ordinality as imported_row(item,ordinality);

  with native_candidates as materialized (
    select p.id, pilotoki_private.native_tournament_account_candidates(target_tournament_id,p.id,current_club) as items
    from public.tournament_team_players p
    join public.tournament_teams t on t.id=p.team_id and t.tournament_id=p.tournament_id
    where p.tournament_id=target_tournament_id and t.status in ('pending','accepted')
      and p.external_identity_id is null
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'playerId',p.id, 'externalIdentityId',null, 'firstName',p.first_name, 'lastName',p.last_name,
    'sharedEmail', exists(select 1 from public.tournament_team_players peer
      where peer.team_id=p.team_id and peer.id<>p.id and nullif(btrim(p.email),'') is not null
        and lower(btrim(peer.email))=lower(btrim(p.email))),
    'needsLink', not coalesce((c.items->0->>'recognized')::boolean,false)
      and exists(select 1 from jsonb_array_elements(c.items) candidate
        where coalesce((candidate->>'exactName')::boolean,false)
          and coalesce((candidate->>'emailConfirmed')::boolean,false)
          and not coalesce((candidate->>'hasTeamAccess')::boolean,false)),
    'status',case
      when coalesce((c.items->0->>'recognized')::boolean,false) then 'recognized'
      when coalesce((c.items->0->>'strongMatch')::boolean,false)
        and not coalesce((c.items->0->>'emailConfirmed')::boolean,false)
        and jsonb_array_length(c.items)=1 then 'pending_confirmation'
      when jsonb_array_length(c.items)>0 then 'probable'
      else 'unmatched' end,
    'linkedProfile',case when coalesce((c.items->0->>'recognized')::boolean,false) then c.items->0 else null end,
    'participations',jsonb_build_array(jsonb_build_object('teamId',t.id,'seriesName',s.name,
      'role',p.role,'partnerName',coalesce(nullif(other.nickname,''),concat_ws(' ',other.first_name,other.last_name)))),
    'candidates',c.items
  ) order by public.normalize_member_identity(p.last_name),public.normalize_member_identity(p.first_name),p.id),'[]'::jsonb)
  into native
  from public.tournament_team_players p
  join public.tournament_teams t on t.id=p.team_id and t.tournament_id=p.tournament_id
  join public.tournament_series s on s.id=t.series_id and s.tournament_id=t.tournament_id
  left join lateral (select o.first_name,o.last_name,o.nickname from public.tournament_team_players o
    where o.team_id=t.id and o.id<>p.id order by o.display_order,o.id limit 1) other on true
  join native_candidates c on c.id=p.id
  where p.tournament_id=target_tournament_id and t.status in ('pending','accepted')
    and p.external_identity_id is null;
  return coalesce(imported,'[]'::jsonb) || native;
end;
$$;
revoke all on function public.admin_list_tournament_account_audit_v2(uuid,uuid) from public, anon, authenticated;
grant execute on function public.admin_list_tournament_account_audit_v2(uuid,uuid) to authenticated;

commit;
