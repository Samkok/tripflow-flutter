-- Follow-up to 20261215090000_trip_day_plans.sql.
--
-- can_edit_trip answered for any trip and any user, and the public (anon)
-- key could call it: Supabase grants new functions to anon by default, and
-- "REVOKE ... FROM public" does not remove that grant (found 2026-12-15 by
-- calling it with the anon key: 200 instead of "permission denied").
--
-- The day-plan policies only ever ask about the caller
-- (can_edit_trip(trip_id, auth.uid())), so the function now answers only
-- about the caller, and only signed-in users may call it.

CREATE OR REPLACE FUNCTION public.can_edit_trip(p_trip_id uuid, p_user_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT p_user_id IS NOT NULL
     AND p_user_id = auth.uid()
     AND EXISTS (
       SELECT 1 FROM public.trips
        WHERE id = p_trip_id AND user_id = p_user_id
       UNION ALL
       SELECT 1 FROM public.trip_collaborators
        WHERE trip_id = p_trip_id AND user_id = p_user_id
          AND permission = 'write'
     );
$$;

REVOKE ALL ON FUNCTION public.can_edit_trip(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.can_edit_trip(uuid, uuid) TO authenticated;
