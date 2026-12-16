import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:voyza/models/day_route_summary.dart';
import 'package:voyza/repositories/day_route_summary_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final day = DateTime(2027, 4, 10);
  const s = DayRouteSummary(key: 'k1', travelSeconds: 600, distanceMeters: 900);

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('a saved day\'s numbers are watched and kept across launches', () async {
    final store = DayRouteSummaryStore();
    final seen = <Map<String, DayRouteSummary>>[];
    final sub = store.watch('trip').listen(seen.add);
    await store.save('trip', day, s);
    await Future<void>.delayed(Duration.zero);
    expect(seen.last['2027-04-10']?.key, 'k1');
    await sub.cancel();

    final next = await DayRouteSummaryStore().watch('trip').first;
    expect(next['2027-04-10']?.travelSeconds, 600);
    expect(next['2027-04-10']?.distanceMeters, 900);
  });

  test('the same numbers again write nothing', () async {
    final store = DayRouteSummaryStore();
    await store.save('trip', day, s);
    var emits = 0;
    final sub = store.watch('trip').listen((_) => emits++);
    await Future<void>.delayed(Duration.zero);
    final before = emits;
    await store.save(
        'trip',
        day,
        const DayRouteSummary(
            key: 'k1', travelSeconds: 600, distanceMeters: 900));
    await Future<void>.delayed(Duration.zero);
    expect(emits, before);
    await store.save(
        'trip',
        day,
        const DayRouteSummary(
            key: 'k2', travelSeconds: 660, distanceMeters: 950));
    await Future<void>.delayed(Duration.zero);
    expect(emits, before + 1);
    // The same travel catching another bus is new numbers too.
    await store.save(
        'trip',
        day,
        const DayRouteSummary(
            key: 'k2',
            travelSeconds: 660,
            distanceMeters: 950,
            legSeconds: [660],
            legArrives: ['b'],
            legDeparts: ['2027-04-10T01:45:00.000Z'],
            legWalkSeconds: [360]));
    await Future<void>.delayed(Duration.zero);
    expect(emits, before + 2);
    await sub.cancel();
  });
}
