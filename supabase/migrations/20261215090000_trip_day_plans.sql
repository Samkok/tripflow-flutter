-- One saved, shared order per trip day (flow plan, build step 2).
--
-- A day's visit order, whether it is a route (numbers, line, travel times
-- after Optimize or "Keep my order"), and the choices it was made with:
-- start and end of the day, start time, travel style, max walk, travel
-- mode per leg, and held stops (build step 4). Every member sees the same
-- row; owners and members who can edit change it; Undo restores the
-- previous order.
--
-- Only our own data is stored. Google's route lines and travel times are
-- NOT kept on the server (Google Maps Platform terms restrict caching
-- Routes content); each phone fetches them when it shows the day.
--
-- Places are NOT changed: a place added to a day that is not in
-- stop_order yet joins at the end; ids in stop_order that left the day
-- are ignored. So a build that cannot reach this table still saves places.

CREATE TABLE IF NOT EXISTS public.trip_day_plans (
  trip_id uuid NOT NULL REFERENCES public.trips(id) ON DELETE CASCADE,
  -- Calendar day of the trip (undated trips use their anchor dates).
  day date NOT NULL,
  -- Location ids in visit order.
  stop_order uuid[] NOT NULL DEFAULT '{}',
  -- True once the day is a route: numbers, the line and travel times.
  routed boolean NOT NULL DEFAULT false,
  -- Where the day starts and ends: a location id, 'current_location', or
  -- null (let Optimize decide).
  start_ref text,
  end_ref text,
  -- Start time in minutes since midnight; null = the app's default.
  start_minute smallint CHECK (start_minute BETWEEN 0 AND 1439),
  -- The trip's travel style when the order was saved: 'auto' | 'walk' |
  -- 'drive'; null = auto.
  travel_style text,
  max_walk_m integer CHECK (max_walk_m > 0),
  -- {"<from location id>><to location id>": "walk" | "transit" | ...}
  leg_modes jsonb NOT NULL DEFAULT '{}'::jsonb,
  -- Held stops (build step 4): {"<location id>": {"kind": "first" | "last"
  -- | "time", "minute": 1170}}
  holds jsonb NOT NULL DEFAULT '{}'::jsonb,
  -- The order and route state before the last change, for Undo.
  previous_order uuid[],
  previous_routed boolean,
  -- Who changed the order last ("Reordered by Mia · Undo").
  updated_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (trip_id, day),
  CHECK (jsonb_typeof(leg_modes) = 'object'),
  CHECK (jsonb_typeof(holds) = 'object')
);

COMMENT ON TABLE public.trip_day_plans IS
  'Saved, shared visit order and route choices per trip day. No Google route content is stored here.';

-- Who may change a trip's plan: the owner and members with write access.
CREATE OR REPLACE FUNCTION public.can_edit_trip(p_trip_id uuid, p_user_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.trips
     WHERE id = p_trip_id AND user_id = p_user_id
    UNION ALL
    SELECT 1 FROM public.trip_collaborators
     WHERE trip_id = p_trip_id AND user_id = p_user_id AND permission = 'write'
  );
$$;

REVOKE ALL ON FUNCTION public.can_edit_trip(uuid, uuid) FROM public;
GRANT EXECUTE ON FUNCTION public.can_edit_trip(uuid, uuid) TO authenticated;

-- The server stamps who changed the order and when; a client cannot sign
-- a change as someone else. Moving the days (set_trip_dates) keeps the
-- last person who changed the order.
CREATE OR REPLACE FUNCTION public.trip_day_plans_stamp()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
  IF TG_OP = 'INSERT'
     OR NEW.stop_order IS DISTINCT FROM OLD.stop_order
     OR NEW.routed IS DISTINCT FROM OLD.routed
     OR NEW.holds IS DISTINCT FROM OLD.holds THEN
    NEW.updated_by := auth.uid();
  ELSE
    NEW.updated_by := OLD.updated_by;
  END IF;
  NEW.updated_at := now();
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trip_day_plans_stamp ON public.trip_day_plans;
CREATE TRIGGER trip_day_plans_stamp
  BEFORE INSERT OR UPDATE ON public.trip_day_plans
  FOR EACH ROW EXECUTE FUNCTION public.trip_day_plans_stamp();

ALTER TABLE public.trip_day_plans ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Members see the trip's day plans" ON public.trip_day_plans;
CREATE POLICY "Members see the trip's day plans"
ON public.trip_day_plans
FOR SELECT TO authenticated
USING (public.is_trip_member(trip_id, auth.uid()));

DROP POLICY IF EXISTS "Editors add day plans" ON public.trip_day_plans;
CREATE POLICY "Editors add day plans"
ON public.trip_day_plans
FOR INSERT TO authenticated
WITH CHECK (public.can_edit_trip(trip_id, auth.uid()));

DROP POLICY IF EXISTS "Editors change day plans" ON public.trip_day_plans;
CREATE POLICY "Editors change day plans"
ON public.trip_day_plans
FOR UPDATE TO authenticated
USING (public.can_edit_trip(trip_id, auth.uid()))
WITH CHECK (public.can_edit_trip(trip_id, auth.uid()));

DROP POLICY IF EXISTS "Editors remove day plans" ON public.trip_day_plans;
CREATE POLICY "Editors remove day plans"
ON public.trip_day_plans
FOR DELETE TO authenticated
USING (public.can_edit_trip(trip_id, auth.uid()));

GRANT SELECT, INSERT, UPDATE, DELETE ON public.trip_day_plans TO authenticated;
REVOKE ALL ON public.trip_day_plans FROM anon;

-- Live updates for buddies. RLS-filtered realtime needs the full old row
-- (see the locations and collaborators tables).
ALTER TABLE public.trip_day_plans REPLICA IDENTITY FULL;
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_publication_tables
     WHERE pubname = 'supabase_realtime'
       AND schemaname = 'public' AND tablename = 'trip_day_plans'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.trip_day_plans;
  END IF;
END $$;

-- Setting or clearing a trip's dates shifts every stop (set_trip_dates);
-- the day plans shift with them, or an undated trip's saved order would
-- stay behind on the anchor dates. Same function as 20260915090000 with
-- the day-plan shift added (same two-pass parking: the primary key is
-- checked row by row).
CREATE OR REPLACE FUNCTION public.set_trip_dates(p_trip_id uuid, p_start_date date)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user uuid := auth.uid();
  v_trip trips%ROWTYPE;
  v_old_start date;
  v_old_end date;
  v_delta integer;
  v_park constant integer := 100000;
BEGIN
  IF v_user IS NULL THEN
    RAISE EXCEPTION 'not_authenticated';
  END IF;
  IF p_start_date IS NULL THEN
    RAISE EXCEPTION 'bad_request';
  END IF;

  SELECT * INTO v_trip FROM trips WHERE id = p_trip_id AND user_id = v_user;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'not_owner';
  END IF;

  v_old_start := coalesce(
    (v_trip.start_date AT TIME ZONE 'UTC')::date,
    (SELECT min((l.scheduled_date AT TIME ZONE 'UTC')::date)
       FROM locations l WHERE l.trip_id = p_trip_id AND l.scheduled_date IS NOT NULL),
    p_start_date);
  v_old_end := coalesce(
    (v_trip.end_date AT TIME ZONE 'UTC')::date,
    (SELECT max((coalesce(l.scheduled_end_date, l.scheduled_date) AT TIME ZONE 'UTC')::date)
       FROM locations l WHERE l.trip_id = p_trip_id AND l.scheduled_date IS NOT NULL),
    v_old_start);
  IF v_old_end < v_old_start THEN
    v_old_end := v_old_start;
  END IF;

  v_delta := p_start_date - v_old_start;

  IF v_delta <> 0 THEN
    UPDATE locations
       SET scheduled_date     = scheduled_date + make_interval(days => v_delta + v_park),
           scheduled_end_date = scheduled_end_date + make_interval(days => v_delta + v_park)
     WHERE trip_id = p_trip_id AND scheduled_date IS NOT NULL;
    UPDATE locations
       SET scheduled_date     = scheduled_date - make_interval(days => v_park),
           scheduled_end_date = scheduled_end_date - make_interval(days => v_park)
     WHERE trip_id = p_trip_id AND scheduled_date IS NOT NULL;

    UPDATE trip_day_plans
       SET day = day + (v_delta + v_park)
     WHERE trip_id = p_trip_id;
    UPDATE trip_day_plans
       SET day = day - v_park
     WHERE trip_id = p_trip_id;
  END IF;

  UPDATE trips
     SET start_date = (p_start_date::timestamp) AT TIME ZONE 'UTC',
         end_date   = ((p_start_date + (v_old_end - v_old_start))::timestamp) AT TIME ZONE 'UTC',
         dates_tbd  = false,
         updated_at = now()
   WHERE id = p_trip_id;
END;
$$;

REVOKE ALL ON FUNCTION public.set_trip_dates(uuid, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_trip_dates(uuid, date) TO authenticated;
