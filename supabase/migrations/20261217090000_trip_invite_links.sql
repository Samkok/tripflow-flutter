-- Invite links for "Plan together" (redesign build step 7; flow plan 4.3,
-- "Plan together and share", points 2 and 3).
--
-- The owner sends https://voyza.xtremon.com/j/<token>. Whoever opens it
-- sees what the trip is (preview_trip_invite, works signed out), signs in,
-- and joins as an editor or a viewer (accept_trip_invite). One live link
-- per trip and role; turning links off (revoke_trip_invite_link) stops the
-- links already sent, and the next ask makes new ones. People who joined
-- stay.
--
-- Joining needs an account but no verified email: unlike an email invite,
-- nobody can claim someone else's place, because only the people the owner
-- sent the link to have it.
--
-- Joining inserts a trip_collaborators row like an email invite does, so
-- the owner's "collaborator_added" notification and the live member list
-- work unchanged.
--
-- Apply in the SQL editor, then run the checks at the bottom.

begin;

create table if not exists public.trip_invite_links (
  token       text primary key,
  trip_id     uuid not null references public.trips(id) on delete cascade,
  permission  text not null check (permission in ('read', 'write')),
  created_by  uuid not null references auth.users(id) on delete cascade,
  created_at  timestamptz not null default now(),
  revoked_at  timestamptz,
  joins       integer not null default 0
);

-- One live link per trip and role.
create unique index if not exists trip_invite_links_live
  on public.trip_invite_links (trip_id, permission)
  where revoked_at is null;

-- Reached only through the functions below.
alter table public.trip_invite_links enable row level security;
revoke all on public.trip_invite_links from anon, authenticated;

-- The trip's live link for one role; made on first ask. Owner only.
create or replace function public.get_trip_invite_link(
  p_trip_id uuid,
  p_permission text
)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_caller uuid := auth.uid();
  v_token text;
begin
  if v_caller is null then
    raise exception 'not_authenticated';
  end if;
  if p_permission not in ('read', 'write') then
    raise exception 'invalid_permission';
  end if;
  if not exists (
    select 1 from public.trips t where t.id = p_trip_id and t.user_id = v_caller
  ) then
    raise exception 'not_owner';
  end if;

  select l.token into v_token
  from public.trip_invite_links l
  where l.trip_id = p_trip_id
    and l.permission = p_permission
    and l.revoked_at is null;
  if v_token is not null then
    return v_token;
  end if;

  -- 20 hex characters from a random uuid (80 bits).
  v_token := substr(md5(gen_random_uuid()::text || clock_timestamp()::text), 1, 20);
  insert into public.trip_invite_links (token, trip_id, permission, created_by)
  values (v_token, p_trip_id, p_permission, v_caller)
  on conflict (trip_id, permission) where revoked_at is null do nothing;

  -- A second tap at the same moment may have made one first.
  select l.token into v_token
  from public.trip_invite_links l
  where l.trip_id = p_trip_id
    and l.permission = p_permission
    and l.revoked_at is null;
  return v_token;
end;
$$;

-- Turns the trip's links off (both roles). Owner only.
create or replace function public.revoke_trip_invite_link(p_trip_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is null then
    raise exception 'not_authenticated';
  end if;
  if not exists (
    select 1 from public.trips t where t.id = p_trip_id and t.user_id = auth.uid()
  ) then
    raise exception 'not_owner';
  end if;
  update public.trip_invite_links
     set revoked_at = now()
   where trip_id = p_trip_id and revoked_at is null;
end;
$$;

-- What an invite is for, before joining: the trip's name, the owner's
-- first name, the role, the country, the dates (none for an undated trip),
-- how many places and how many people. Works signed out (the web page and
-- the app's join sheet). No rows when the link is off or never existed.
create or replace function public.preview_trip_invite(p_token text)
returns table (
  trip_name text,
  permission text,
  owner_first_name text,
  country_code text,
  start_date date,
  end_date date,
  dates_tbd boolean,
  place_count integer,
  member_count integer
)
language sql
stable
security definer
set search_path = public
as $$
  select t.name,
         l.permission,
         up.first_name,
         t.country_code,
         case when coalesce(t.dates_tbd, false) then null else t.start_date::date end,
         case when coalesce(t.dates_tbd, false) then null else t.end_date::date end,
         coalesce(t.dates_tbd, false),
         (select count(*)::int from public.locations loc where loc.trip_id = t.id),
         1 + (select count(*)::int from public.trip_collaborators c where c.trip_id = t.id)
  from public.trip_invite_links l
  join public.trips t on t.id = l.trip_id
  left join public.user_profiles up on up.user_id = t.user_id
  where l.token = lower(trim(p_token))
    and l.revoked_at is null;
$$;

-- Joins the trip behind the link. Returns the trip and whether anything
-- changed: the owner opening their own link, or someone already on the
-- trip, gets the trip back (an edit link still lifts a viewer to editor).
create or replace function public.accept_trip_invite(p_token text)
returns table (trip_id uuid, joined boolean)
language plpgsql
security definer
set search_path = public
as $$
-- trip_id is also this function's output column; in the queries below the
-- name means the table's column.
#variable_conflict use_column
declare
  v_caller uuid := auth.uid();
  v_link public.trip_invite_links%rowtype;
  v_owner uuid;
  v_member public.trip_collaborators%rowtype;
  v_email text;
begin
  if v_caller is null then
    raise exception 'not_authenticated';
  end if;

  select * into v_link
  from public.trip_invite_links l
  where l.token = lower(trim(p_token)) and l.revoked_at is null;
  if not found then
    raise exception 'invalid_link';
  end if;

  select t.user_id into v_owner from public.trips t where t.id = v_link.trip_id;
  if v_owner is null then
    raise exception 'invalid_link';
  end if;
  if v_owner = v_caller then
    return query select v_link.trip_id, false;
    return;
  end if;

  select * into v_member
  from public.trip_collaborators c
  where c.trip_id = v_link.trip_id and c.user_id = v_caller;
  if found then
    if v_member.permission = 'read' and v_link.permission = 'write' then
      update public.trip_collaborators
         set permission = 'write', updated_at = now()
       where id = v_member.id;
      return query select v_link.trip_id, true;
      return;
    end if;
    return query select v_link.trip_id, false;
    return;
  end if;

  select lower(u.email) into v_email from auth.users u where u.id = v_caller;

  insert into public.trip_collaborators (trip_id, user_id, email, permission, invited_by)
  values (v_link.trip_id, v_caller, coalesce(v_email, ''), v_link.permission, v_link.created_by)
  on conflict (trip_id, user_id) do nothing;

  update public.trip_invite_links set joins = joins + 1 where token = v_link.token;

  return query select v_link.trip_id, true;
end;
$$;

revoke execute on function public.get_trip_invite_link(uuid, text) from public, anon;
revoke execute on function public.revoke_trip_invite_link(uuid) from public, anon;
revoke execute on function public.accept_trip_invite(text) from public, anon;
grant execute on function public.get_trip_invite_link(uuid, text) to authenticated;
grant execute on function public.revoke_trip_invite_link(uuid) to authenticated;
grant execute on function public.accept_trip_invite(text) to authenticated;
-- The preview is for the signed-out page and join sheet too.
grant execute on function public.preview_trip_invite(text) to anon, authenticated;

commit;

-- Checks (run after applying):
--
-- 1. The table and its functions exist:
--   select to_regclass('public.trip_invite_links');
--   select proname from pg_proc
--    where proname in ('get_trip_invite_link', 'revoke_trip_invite_link',
--                      'preview_trip_invite', 'accept_trip_invite');
--
-- 2. Signed-out callers can preview but not make, turn off or accept:
--   select has_function_privilege('anon', 'public.preview_trip_invite(text)', 'execute');      -- true
--   select has_function_privilege('anon', 'public.accept_trip_invite(text)', 'execute');       -- false
--   select has_function_privilege('anon', 'public.get_trip_invite_link(uuid,text)', 'execute'); -- false
--
-- 3. Nobody reads the table directly:
--   select has_table_privilege('anon', 'public.trip_invite_links', 'select');          -- false
--   select has_table_privilege('authenticated', 'public.trip_invite_links', 'select'); -- false
