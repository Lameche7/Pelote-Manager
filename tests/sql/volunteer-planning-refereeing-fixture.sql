-- Contract fixture for the existing official resolver and eligibility. Keep
-- independent of the volunteer calendar so projection disagreement is testable.
alter table public.reservable_resources add column name text;
create table public.tournament_match_results(match_id uuid primary key references public.tournament_matches(id));
create table public.fixture_referee_slots(match_id uuid not null references public.tournament_matches(id),club_id uuid not null references public.clubs(id),resource_id uuid not null references public.reservable_resources(id),starts_at timestamptz not null,ends_at timestamptz not null);
create function public.refereeing_current_match_slot(target_source_type text,target_match_id uuid)
returns table(club_id uuid,resource_id uuid,starts_at timestamptz,ends_at timestamptz) language sql stable set search_path='' as $$
 select f.club_id,f.resource_id,f.starts_at,f.ends_at from public.fixture_referee_slots f join public.tournament_matches m on m.id=f.match_id join public.tournaments t on t.id=m.tournament_id and t.refereeing_enabled where target_source_type='tournament' and f.match_id=target_match_id;
$$;
create function public.is_verified_tournament_player(actor uuid,target_tournament_id uuid)
returns boolean language sql stable set search_path='' as $$
 select exists(select 1 from public.tournament_teams t join public.tournament_team_players p on p.team_id=t.id join public.tournament_external_player_identities i on i.id=p.external_identity_id where t.tournament_id=target_tournament_id and t.status='accepted' and i.status='verified' and i.profile_id=actor);
$$;
