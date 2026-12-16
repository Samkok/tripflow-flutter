// The itinerary the website's /t/ page shows, as plain data: one entry per
// day in date order, then the places not on a day yet. Pure, so it is
// tested without a database (itinerary_test.ts).
//
// An undated trip sits on the 2100-01-01 anchor (trips.dates_tbd); its days
// are labelled "Day 1", "Day 2" and never show the anchor's dates.

const MONTHS = [
  "Jan", "Feb", "Mar", "Apr", "May", "Jun",
  "Jul", "Aug", "Sep", "Oct", "Nov", "Dec",
];
const WEEKDAYS = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];

export type TripRow = {
  name: string;
  start_date: string | null;
  dates_tbd?: boolean | null;
};

export type StopRow = {
  name: string;
  scheduled_date: string | null;
};

export type Itinerary = {
  name: string;
  place_count: number;
  day_count: number;
  days: { label: string; places: string[] }[];
};

/** "2026-12-18" for any date or timestamp string, read in UTC. */
function ymd(v: string): string {
  return new Date(v).toISOString().slice(0, 10);
}

function utcDays(a: string, b: string): number {
  return Math.round(
    (Date.parse(`${b}T00:00:00Z`) - Date.parse(`${a}T00:00:00Z`)) / 86400000,
  );
}

export function buildItinerary(trip: TripRow, stops: StopRow[]): Itinerary {
  const byDay = new Map<string, string[]>();
  const loose: string[] = [];
  for (const s of stops) {
    if (!s.scheduled_date) {
      loose.push(s.name);
      continue;
    }
    const day = ymd(s.scheduled_date);
    if (!byDay.has(day)) byDay.set(day, []);
    byDay.get(day)!.push(s.name);
  }

  const dated = !trip.dates_tbd && !!trip.start_date;
  const start = trip.start_date ? ymd(trip.start_date) : null;
  const keys = [...byDay.keys()].sort();
  const days = keys.map((key, i) => {
    const n = dated && start ? utcDays(start, key) + 1 : i + 1;
    let label = n >= 1 ? `Day ${n}` : `Day ${i + 1}`;
    if (dated) {
      const d = new Date(`${key}T00:00:00Z`);
      label += ` · ${WEEKDAYS[d.getUTCDay()]} ${d.getUTCDate()} ${
        MONTHS[d.getUTCMonth()]
      }`;
    }
    return { label, places: byDay.get(key)! };
  });
  if (loose.length > 0) days.push({ label: "Not on a day yet", places: loose });

  return {
    name: trip.name,
    place_count: stops.length,
    day_count: keys.length,
    days,
  };
}
