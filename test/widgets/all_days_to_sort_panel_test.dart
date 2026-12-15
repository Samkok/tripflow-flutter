import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:voyza/core/theme.dart';
import 'package:voyza/models/location_model.dart';
import 'package:voyza/providers/all_days_route_provider.dart';
import 'package:voyza/providers/trip_provider.dart';
import 'package:voyza/widgets/all_days_to_sort_panel.dart';

final _days = [for (var i = 0; i < 4; i++) DateTime(2027, 4, 14 + i)];

LocationModel _place(String id, String name, LatLng at, {DateTime? day}) =>
    LocationModel(
      id: id,
      name: name,
      address: 'Kyoto',
      coordinates: at,
      addedAt: DateTime(2027, 3, 1),
      scheduledDate: day,
      tripId: 't1',
    );

Future<void> _pump(WidgetTester tester, {required bool dayFourEmpty}) async {
  final toSort = [
    _place('a', 'Ginkaku-ji', const LatLng(35.0270, 135.7982)),
    _place('b', "the Philosopher's Path", const LatLng(35.0220, 135.7945)),
    _place('c', 'Nanzen-ji', const LatLng(35.0114, 135.7944)),
  ];
  final onDays = {
    _days[0]: [
      _place('d', 'Gion', const LatLng(35.0037, 135.7788), day: _days[0])
    ],
    _days[1]: [
      _place('e', 'Kyoto Station', const LatLng(34.9858, 135.7588),
          day: _days[1])
    ],
    _days[2]: [
      _place('f', 'Fushimi Inari', const LatLng(34.9671, 135.7727),
          day: _days[2])
    ],
    if (!dayFourEmpty)
      _days[3]: [
        _place('g', 'Arashiyama', const LatLng(35.0094, 135.6668),
            day: _days[3])
      ],
  };
  await tester.pumpWidget(ProviderScope(
    overrides: [
      unscheduledPlacesProvider.overrideWithValue(toSort),
      allDayStopsProvider.overrideWithValue(onDays),
      tripDayLegendProvider.overrideWithValue([
        for (var i = 0; i < 4; i++)
          DayLegendEntry(
            day: _days[i],
            number: i + 1,
            color: kDayRouteColors[i],
            label: 'Day ${i + 1}',
            stops: onDays[_days[i]]?.length ?? 0,
            visible: true,
          ),
      ]),
    ],
    child: MaterialApp(
      theme: AppTheme.lightTheme,
      home: const Scaffold(
        body: Padding(padding: EdgeInsets.all(20), child: AllDaysToSortPanel()),
      ),
    ),
  ));
}

void main() {
  testWidgets('board App-21: places to sort, the empty day, both ways',
      (tester) async {
    await _pump(tester, dayFourEmpty: true);
    expect(find.text('3 PLACES TO SORT'), findsOneWidget);
    expect(find.text('DAY 4 IS EMPTY'), findsOneWidget);
    expect(
        find.text("Ginkaku-ji, the Philosopher's Path and Nanzen-ji sit "
            'together in the north-east, away from the other days.'),
        findsOneWidget);
    expect(find.text('PUT ON DAY 4'), findsOneWidget);
    expect(find.text('SORT INTO DAYS'), findsOneWidget);
  });

  testWidgets('no empty day: only SORT INTO DAYS', (tester) async {
    await _pump(tester, dayFourEmpty: false);
    expect(find.text('3 PLACES TO SORT'), findsOneWidget);
    expect(find.byKey(const ValueKey('sheet-empty-day-badge')), findsNothing);
    expect(find.byKey(const ValueKey('sheet-put-on-empty-day')), findsNothing);
    expect(find.text('SORT INTO DAYS'), findsOneWidget);
  });
}
