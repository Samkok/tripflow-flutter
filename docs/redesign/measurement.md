# Measuring the plan (build step 1)

Added 2026-12-15 on branch `redesign/ux-flow`. Event names are sent to Google Analytics through `lib/services/analytics_service.dart`; no place or trip names are ever sent.

## New events

| Event | When | Parameters |
|---|---|---|
| `stop_done` | Stops are ticked done | `count`, `on_trip_day` (1 when it happens on one of the trip's own days), `source` (card, sheet, select, arrival, here: the "I'm here" button on today's next stop) |
| `stop_undone` | A done tick is taken back | `count` |
| `leg_opened` | The travel sheet between two stops opens | `source` (map, list, directions) |
| `leg_mode_changed` | One leg's travel mode is changed | `mode` (walk, transit, drive, bike, moto) |
| `leg_route_changed` | Another route option is picked for one leg | |
| `directions_opened` | Directions are handed to a maps app (build step 6) | `source` (place_sheet, leg_sheet, go, stamp), `app` (google, apple), `from` (me, stop) |
| `stamp_shown` | A stop on today is marked and the stamp lands (build step 6) | `done`, `total` (the day's stops, skipped ones left out), `source` (here, card, sheet, arrival) |
| `reminders_offered` | The "Remind me on the morning of each day?" sheet opens after a route, once per trip (build step 6) | |
| `reminders_answered` | Morning reminders are turned on or off for a trip, or the offer is declined | `answer` (on, not_now, blocked: the phone's notifications are off, off), `source` (offer, menu) |
| `notification_opened` | A notification is tapped and opens a trip | `type` (trip_reminder, trip_nudge, collaborator_added, location_added, trip_rollover) |
| `buddy_invited` | A buddy is added or invited | `permission` (write, read), `result` (added, invited) |
| `share_door_opened` | One of Share's three doors is opened on the trip page (build step 7) | `door` (plan_together, send_copy, export) |
| `invite_link_sent` | The owner sends a Plan together invite link (build step 7) | `permission` (write, read: what whoever joins can do) |
| `invite_link_opened` | An invite link opens the join sheet in the app | `signed_in` (0 when the person still has to sign in) |
| `invite_link_joined` | Someone joins a trip through an invite link | `result` (joined, already: the owner, or already on the trip) |
| `map_trip_switched` | The map starts showing another trip | `source` (open_on_map, switch_sheet, trip_page, no_trip, other) |
| `trip_exported` | The trip is exported | `format` (pdf, csv); route cards keep their own events (Export's route card opens the map's card picker) |
| `trip_day_opened` | The app is opened on one of a trip's days, once per trip per day | `day_number` |
| `traveller_activated` | See below, once per install | |
| `on_trip_traveller` | See below, once per trip | |
| `stop_held` | A stop is held in place or let go (build step 4) | `kind` (first, last, time, none), `screen` |
| `trip_card_action` | The one button on a trip card is tapped (build step 8) | `action` (add_place, sort_into_days, optimize_day, open_map, recap); Go there counts as `directions_opened` with `source` trip_card |
| `celebrations_switched` | The Celebrations switch on the You tab is turned on or off (build step 8) | `on` (1 or 0) |
| `trip_ready_door` | A door on the trip-ready sheet is picked; the sheet itself still counts as `plan_card_shown` (build step 8) | `door` (share_plan, plan_together, export) |
| `recap_shared` | Share recap on the recap page; the page itself counts as `trip_recap_shown`, now for guests too (build step 8) | `source` (trip_card, auto) |

## The two travellers

**Activated traveller.** The install's first route (a successful Optimize) came in its first app session. Counted on the phone: the session counter the review prompt already keeps, and a flag for the first route. Event: `traveller_activated`.

**On-trip traveller.** The app was opened on two or more of one trip's own days, and a stop of that trip was marked done on one of them. Counted on the phone: the days each running trip was opened on, and the done tick. Event: `on_trip_traveller`.

Undated trips have no trip days, so they never count toward the second one.

## Wording fixed in the same step

- After the first place: "First place saved! Add one more, then Optimize puts them in order" (Optimize needs two places, the old toast said "Add 2 more").
- "Remove from trip" no longer points to the old "Add Locations to Trip" picker; it says to pick "No trip" in the map's trip switcher.
- Lifecycle emails: "Save two or more places", the first five places and Optimize are free, Pro adds unlimited places. The email function must be deployed for this to reach anyone.
