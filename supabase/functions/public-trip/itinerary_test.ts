import { assertEquals } from "https://deno.land/std@0.168.0/testing/asserts.ts";
import { buildItinerary } from "./itinerary.ts";

Deno.test("a dated trip: day numbers and dates from the trip start", () => {
  const it = buildItinerary(
    { name: "Kyoto", start_date: "2026-12-18", dates_tbd: false },
    [
      { name: "Fushimi Inari", scheduled_date: "2026-12-18T00:00:00+00:00" },
      { name: "Kiyomizu-dera", scheduled_date: "2026-12-18T00:00:00+00:00" },
      { name: "Arashiyama", scheduled_date: "2026-12-20T00:00:00+00:00" },
      { name: "Nishiki Market", scheduled_date: null },
    ],
  );
  assertEquals(it.place_count, 4);
  assertEquals(it.day_count, 2);
  assertEquals(it.days, [
    { label: "Day 1 · Fri 18 Dec", places: ["Fushimi Inari", "Kiyomizu-dera"] },
    { label: "Day 3 · Sun 20 Dec", places: ["Arashiyama"] },
    { label: "Not on a day yet", places: ["Nishiki Market"] },
  ]);
});

Deno.test("an undated trip never shows the 2100 anchor", () => {
  const it = buildItinerary(
    { name: "Lisbon", start_date: "2100-01-01", dates_tbd: true },
    [
      { name: "Belém Tower", scheduled_date: "2100-01-02T00:00:00+00:00" },
      { name: "Alfama", scheduled_date: "2100-01-01T00:00:00+00:00" },
    ],
  );
  assertEquals(it.days.map((d) => d.label), ["Day 1", "Day 2"]);
  assertEquals(it.days[0].places, ["Alfama"]);
  assertEquals(JSON.stringify(it).includes("2100"), false);
});

Deno.test("no places at all", () => {
  const it = buildItinerary({ name: "Seoul", start_date: null }, []);
  assertEquals(it, { name: "Seoul", place_count: 0, day_count: 0, days: [] });
});
