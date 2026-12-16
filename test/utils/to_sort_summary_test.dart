import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:voyza/utils/to_sort_summary.dart';

void main() {
  // Kyoto: the planned days around Gion and Kyoto Station; Ginkaku-ji,
  // the Philosopher's Path and Nanzen-ji together in the north-east.
  const onDays = [
    LatLng(35.0037, 135.7788), // Gion
    LatLng(34.9858, 135.7588), // Kyoto Station
    LatLng(34.9671, 135.7727), // Fushimi Inari
  ];
  const northEast = [
    LatLng(35.0270, 135.7982), // Ginkaku-ji
    LatLng(35.0220, 135.7945), // Philosopher's Path
    LatLng(35.0114, 135.7944), // Nanzen-ji
  ];
  const names = ['Ginkaku-ji', "the Philosopher's Path", 'Nanzen-ji'];

  test('names: up to three, then a count', () {
    expect(joinPlaceNames(['A']), 'A');
    expect(joinPlaceNames(['A', 'B']), 'A and B');
    expect(joinPlaceNames(['A', 'B', 'C']), 'A, B and C');
    expect(joinPlaceNames(['A', 'B', 'C', 'D', 'E']), 'A, B, C and 2 more');
  });

  test('a group apart from the days says where it is', () {
    expect(
      toSortSummary(names: names, toSort: northEast, onDays: onDays),
      "Ginkaku-ji, the Philosopher's Path and Nanzen-ji sit together in "
      'the north-east, away from the other days.',
    );
  });

  test('places spread out, or next to a planned day, only say "no day"', () {
    expect(
      toSortSummary(
        names: const ['Ginkaku-ji', 'Fushimi Inari'],
        toSort: const [LatLng(35.0270, 135.7982), LatLng(34.9671, 135.7727)],
        onDays: onDays,
      ),
      'Ginkaku-ji and Fushimi Inari are on no day yet.',
    );
    expect(
      toSortSummary(
        names: const ['Yasaka Shrine', 'Kennin-ji'],
        toSort: const [LatLng(35.0036, 135.7785), LatLng(35.0005, 135.7737)],
        onDays: onDays,
      ),
      'Yasaka Shrine and Kennin-ji are on no day yet.',
    );
    expect(
      toSortSummary(
          names: const ['Ginkaku-ji'],
          toSort: const [LatLng(35.0270, 135.7982)],
          onDays: onDays),
      'Ginkaku-ji is on no day yet.',
    );
  });

  test('compass points', () {
    expect(compassPoint(0), 'north');
    expect(compassPoint(44), 'north-east');
    expect(compassPoint(180), 'south');
    expect(compassPoint(350), 'north');
    expect(compassPoint(-90), 'west');
  });
}
