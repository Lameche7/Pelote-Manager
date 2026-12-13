-- Home discovery is independent of the public URL's club context.
-- Resolve the local club exactly as the public branding does, while keeping
-- the existing audience policy and allowing only external tournaments from other clubs.
create or replace function public.list_home_tournaments(target_slug text default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  home_club_id uuid;
  home_slug text;
begin
  select c.id, c.slug into home_club_id, home_slug
  from public.clubs c
  where nullif(btrim(target_slug), '') is null or c.slug = nullif(btrim(target_slug), '')
  order by c.created_at, c.id
  limit 1;

  -- Never treat an unknown explicit club as a global or default context.
  if home_club_id is null then
    return jsonb_build_object('club_slug', null, 'tournaments', '[]'::jsonb);
  end if;

  return jsonb_build_object(
    'club_slug', home_slug,
    'tournaments', (
      select coalesce(jsonb_agg(
        entry.value || jsonb_build_object(
          'organizer_slug', c.slug,
          'organizer_name', c.name,
          'is_home_club', t.club_id = home_club_id
        ) order by entry.ordinality
      ), '[]'::jsonb)
      from jsonb_array_elements(public.list_public_tournaments()) with ordinality as entry(value, ordinality)
      join public.tournaments t on t.id = (entry.value->>'id')::uuid
      join public.clubs c on c.id = t.club_id
      where (t.club_id = home_club_id or t.audience = 'external')
        and pilotoki_private.tournament_visible_to_current_actor(t.id)
    )
  );
end;
$function$;

revoke all on function public.list_home_tournaments(text) from public, anon, authenticated;
grant execute on function public.list_home_tournaments(text) to anon, authenticated;
