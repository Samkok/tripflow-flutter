# 5 free places, and cleaner analytics (2026-11-29)

Follows `pro-to-add-places-2026-11-10.md`.

## The rule

The free plan holds **5 places** the person added themselves, across all
their trips. Removing a place frees its slot. Past 5, adding needs VoyZa Pro
(the store trial counts as Pro). The rule still follows the person adding,
not the trip's owner, and places handed over from a member who left do not
count.

Counted as adds: search, nearby (one decision for the whole batch, all or
nothing), paste a link, a place without a trip, copying places to another
day, and duplicating a trip with its places. Not counted: creating trips,
moving, reordering, optimizing, the one free copy of a shared trip.

Why: since 2026-11-10 the paywall came on the first add, so nobody saw a
planned route before paying, and the sample trip (the only free way to see
Optimize) was removed with onboarding on 2026-11-28.

Code: `SubscriptionLimitService.freePlaceAllowance`, `freePlacesLeft`,
`freePlacesLeftProvider` (the add-place sheet shows "N of 5 free places
left"). The Terms (in the app and on the website) say the same in words.

## The paywall after Optimize

Once per person, about 2 seconds after an Optimize by someone without Pro, a
paywall they can close: "Plan your whole trip like this"
(`PaywallTrigger.firstOptimize`). It waits for the checklist celebration if
that lands on the same Optimize. Flag: `OnboardingMilestone.optimizeUpsell`.

## Analytics

- **Test devices** label every event `traffic_type = internal`, which Google
  Analytics' Internal Traffic data filter can drop
  (`TestTrafficService`). A device counts when it is a debug or profile
  build, an iOS install with a sandbox receipt (TestFlight, App Review,
  Xcode), a Firebase Test Lab device (Google Play pre-launch reports), has a
  store sandbox entitlement, or was switched by hand (long-press the version
  line at the bottom of Settings). Sticky once detected.
- **Screen names**: tabs, pushed screens and sheets name themselves
  (`AnalyticsService.tab / enter / leave`), so reports stop showing only
  `FlutterViewController` and `MainActivity`.
- **New events**: `paywall_closed` (source, seconds), `plan_selected`,
  `purchase_cancelled`, `purchase_failed` (store error name),
  `checklist_step_tapped`, `search_no_results`, `add_place_closed` (places
  added, segment), `error_shown` (screen only, never the message text).
  `paywall_viewed` gains the source `first_optimize`.
- **Getting a trip**: `add_trip_menu_opened` (has_trips 0/1) when the Trips
  tab's floating Add trip button opens its menu; `create_trip_tapped` and
  `copy_trip_tapped` with `source` = `add_trip_menu`, `empty_list` (the
  "Plan your first trip" box), `map_sheet` (Create a trip in the map's
  Show on the map sheet) or `checklist`. `trip_created` repeats the source
  of the button that opened the form (copies keep `source = copy`), so each
  door can be followed from tap to created trip.
- **Clearing a route**: `route_cleared` with `kind` = `day` (an optimized
  day route) or `point_to_point` (a route from a place's sheet: from your
  location, or From / To). The Clear route button now sits in the map's
  button column, not in the route summary.
- None of the new events reach advertisers (`adsEventFor` maps a fixed
  list).
