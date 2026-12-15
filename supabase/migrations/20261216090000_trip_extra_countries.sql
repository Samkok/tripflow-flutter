-- Redesign step 5 (docs/redesign/flow-proposal-2026-12-14.md, 4.3 "Add a
-- place", rule 5): a place in another country asks "Add anyway?" and adds
-- that country to the trip. trips.country_code stays the trip's main
-- country (its flag, the country searches lean to); the others go here.
--
-- The app writes this column through its unknown-column guard (trips
-- inserts and updates drop a column the server does not have yet), so a
-- build that knows it is safe before this runs; until then the added
-- country is simply not saved and the question comes again.
--
-- Updates go through the existing trips policies (the owner); a buddy's
-- "Add anyway" adds the place and leaves the trip's countries as they are.

ALTER TABLE public.trips
  ADD COLUMN IF NOT EXISTS extra_country_codes text[] NOT NULL DEFAULT '{}';

COMMENT ON COLUMN public.trips.extra_country_codes IS
  'ISO 3166-1 alpha-2 codes of the other countries the trip goes to, '
  'upper-case; added when a place in another country is added anyway. '
  'country_code stays the main country.';
