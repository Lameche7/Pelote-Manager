-- Isolated regression of home discovery using a minimal public catalog
-- and a stub of the existing audience policy.
begin;
create role anon nologin;
create role authenticated nologin;
create schema pilotoki_private;
create table public.clubs (
  id uuid primary key,
  slug text not null unique,
  name text not null,
  created_at timestamptz not null
);
create table public.tournaments (
  id uuid primary key,
  club_id uuid not null references public.clubs(id),
  audience text not null,
  name text not null,
  status text not null
);
insert into public.clubs values
 ('00000000-0000-0000-0000-000000000001','lourdes','Lourdes','2026-07-01'),
 ('00000000-0000-0000-0000-000000000002','morlaas','Morlaas','2026-11-01');
insert into public.tournaments values
 ('10000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000001','external','Lourdes','planning_published'),
 ('10000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000002','external','Morlaas Trinquet','registrations_open'),
 ('10000000-0000-0000-0000-000000000003','00000000-0000-0000-0000-000000000002','external','Morlaas Mur','registrations_open'),
 ('10000000-0000-0000-0000-000000000004','00000000-0000-0000-0000-000000000001','internal','Lourdes prive','registrations_open'),
 ('10000000-0000-0000-0000-000000000005','00000000-0000-0000-0000-000000000002','internal','Morlaas prive','registrations_open'),
 ('10000000-0000-0000-0000-000000000006','00000000-0000-0000-0000-000000000002','external','Morlaas brouillon','preparation');

create function pilotoki_private.tournament_visible_to_current_actor(target uuid)
returns boolean language sql stable security definer set search_path='' as $$
 select exists (select 1 from public.tournaments t where t.id=target
   and (t.audience='external' or current_setting('test.authorized',true)='yes'));
$$;
create function public.list_public_tournaments()
returns jsonb language sql stable security definer set search_path='' as $$
 select coalesce(jsonb_agg(jsonb_build_object('id',t.id,'name',t.name) order by t.id),'[]'::jsonb)
 from public.tournaments t where t.status <> 'preparation'
 and pilotoki_private.tournament_visible_to_current_actor(t.id);
$$;
\ir ../../supabase/migrations/20261213190000_home_network_tournament_discovery.sql

set local role anon;
do $test$
declare
  default_feed jsonb := public.list_home_tournaments();
  lourdes_feed jsonb := public.list_home_tournaments('lourdes');
  morlaas_feed jsonb := public.list_home_tournaments('morlaas');
  invalid_feed jsonb := public.list_home_tournaments('invalid');
begin
  if default_feed is distinct from lourdes_feed then
    raise exception 'Default and explicit Lourdes feeds differ';
  end if;
  if default_feed->>'club_slug' is distinct from 'lourdes'
    or jsonb_array_length(default_feed->'tournaments') <> 3
    or jsonb_array_length(morlaas_feed->'tournaments') <> 3 then
    raise exception 'Public tournaments missing or private/draft tournaments exposed';
  end if;
  if (select count(*) from jsonb_array_elements(lourdes_feed->'tournaments') x
      where (x->>'is_home_club')::boolean and x->>'organizer_slug'='lourdes') <> 1
    or (select count(*) from jsonb_array_elements(lourdes_feed->'tournaments') x
      where not (x->>'is_home_club')::boolean and x->>'organizer_slug'='morlaas') <> 2
    or (select count(*) from jsonb_array_elements(morlaas_feed->'tournaments') x
      where (x->>'is_home_club')::boolean and x->>'organizer_slug'='morlaas') <> 2 then
    raise exception 'Local/network classification or organizer slug incorrect';
  end if;
  if jsonb_array_length(invalid_feed->'tournaments') <> 0 then
    raise exception 'Unknown club must not fall back to global context';
  end if;
end;
$test$;

reset role;
set local role authenticated;
select set_config('test.authorized','yes',true);
do $test$
declare
  feed jsonb := public.list_home_tournaments('lourdes');
begin
  if jsonb_array_length(feed->'tournaments') <> 4
    or not exists(select 1 from jsonb_array_elements(feed->'tournaments') x
      where x->>'name'='Lourdes prive' and (x->>'is_home_club')::boolean)
    or exists(select 1 from jsonb_array_elements(feed->'tournaments') x
      where x->>'name'='Morlaas prive') then
    raise exception 'Internal tournament leaked across clubs or was hidden from authorized local actor';
  end if;
end;
$test$;
reset role;
do $test$
begin
  if not has_function_privilege('anon','public.list_home_tournaments(text)','EXECUTE')
    or not has_function_privilege('authenticated','public.list_home_tournaments(text)','EXECUTE')
    or exists (select 1 from pg_proc p, lateral aclexplode(p.proacl) a
      where p.oid='public.list_home_tournaments(text)'::regprocedure
      and a.grantee=0 and a.privilege_type='EXECUTE') then
    raise exception 'Unexpected execution grants';
  end if;
end;
$test$;
rollback;
