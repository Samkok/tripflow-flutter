-- In a trip whose owner has Pro, buddies add places without the free
-- five-place limit (redesign build step 7; flow plan 4.3, "Account,
-- prompts and paywall", point 7).
--
-- The app asks once which of the caller's shared trips have a Pro owner and
-- lets adds to those trips through; places in them don't use the buddy's
-- own free places. The answer is a list of trip ids only: a buddy learns
-- that the owner has Pro (the Plan together page says so), nothing more.
--
-- Pro here is the same test the rest of the server uses: an active
-- user_subscriptions row that has not expired.
--
-- Apply in the SQL editor, then run the checks at the bottom.

begin;

create or replace function public.pro_owner_trip_ids()
returns setof uuid
language sql
stable
security definer
set search_path = public
as $$
  select c.trip_id
  from public.trip_collaborators c
  join public.trips t on t.id = c.trip_id
  where c.user_id = auth.uid()
    and exists (
      select 1
      from public.user_subscriptions s
      where s.user_id = t.user_id
        and s.status = 'active'
        and (s.expires_at is null or s.expires_at > now())
    );
$$;

revoke execute on function public.pro_owner_trip_ids() from public, anon;
grant execute on function public.pro_owner_trip_ids() to authenticated;

commit;

-- Checks (run after applying):
--
--   select proname from pg_proc where proname = 'pro_owner_trip_ids';
--   select has_function_privilege('anon', 'public.pro_owner_trip_ids()', 'execute');          -- false
--   select has_function_privilege('authenticated', 'public.pro_owner_trip_ids()', 'execute'); -- true
