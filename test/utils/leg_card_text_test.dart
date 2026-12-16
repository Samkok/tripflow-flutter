import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:voyza/models/location_model.dart';
import 'package:voyza/utils/leg_card_text.dart';

LocationModel _stop(String id, {bool done = false}) => LocationModel(
      id: id,
      name: id,
      address: 'Lisbon',
      coordinates: const LatLng(38.71, -9.14),
      addedAt: DateTime(2027, 3, 1),
      isDone: done,
    );

void main() {
  group('legStopsEyebrow', () {
    final day = [
      _stop('start'),
      _stop('a'),
      _stop('b', done: true),
      _stop('c')
    ];

    test('the start is THE START, the rest count up as on the map', () {
      expect(
          legStopsEyebrow(
              ordered: day,
              startLocationId: 'start',
              fromId: 'start',
              toId: 'a',
              dayNumber: 1),
          'THE START TO STOP 1 · DAY 1');
      // The done stop has no number, so 'c' is stop 2.
      expect(
          legStopsEyebrow(
              ordered: day,
              startLocationId: 'start',
              fromId: 'a',
              toId: 'c',
              dayNumber: 3),
          'STOP 1 TO STOP 2 · DAY 3');
    });

    test('the phone is YOUR LOCATION', () {
      expect(
          legStopsEyebrow(
              ordered: day,
              startLocationId: 'start',
              fromId: 'current_location',
              toId: 'start'),
          'YOUR LOCATION TO THE START');
    });

    test('an end without a number drops the stops part', () {
      expect(
          legStopsEyebrow(
              ordered: day,
              startLocationId: 'start',
              fromId: 'a',
              toId: 'b',
              dayNumber: 2),
          'DAY 2');
      expect(
          legStopsEyebrow(
              ordered: const [], startLocationId: null, fromId: 'x', toId: 'y'),
          '');
    });
  });

  test('capsDuration', () {
    expect(capsDuration(const Duration(seconds: 20)), '1 MIN');
    expect(capsDuration(const Duration(minutes: 14)), '14 MIN');
    expect(capsDuration(const Duration(minutes: 60)), '1 H');
    expect(capsDuration(const Duration(minutes: 65)), '1 H 5 MIN');
  });

  test('legModeTitle', () {
    expect(legModeTitle('walk', null), 'WALK');
    expect(legModeTitle('drive', null), 'DRIVE');
    expect(legModeTitle('two_wheeler', null), 'MOTORBIKE');
    expect(legModeTitle('direct', null), 'NO ROUTE');
    expect(legModeTitle('transit', null), 'TRANSIT');
    expect(
        legModeTitle('transit', [
          {'vehicleType': 'BUS', 'lineShort': '206'}
        ]),
        'BUS 206');
    expect(
        legModeTitle('transit', [
          {'vehicleType': 'SUBWAY', 'lineShort': ''}
        ]),
        'METRO');
    expect(
        legModeTitle('transit', [
          {'vehicleType': 'BUS', 'lineShort': '206'},
          {'vehicleType': 'TRAM', 'lineShort': '28'},
        ]),
        '2 RIDES');
  });

  test('vehicleWord', () {
    expect(vehicleWord('HEAVY_RAIL'), 'TRAIN');
    expect(vehicleWord('GONDOLA_LIFT'), 'CABLE CAR');
    expect(vehicleWord(null), 'RIDE');
  });

  test('legTransitLine', () {
    final one = [
      {'lineShort': '206', 'stopCount': 6, 'headwaySeconds': 480}
    ];
    expect(legTransitLine(one, leaves: '4:52 PM'),
        'Leaves 4:52 PM · 6 stops · every 8 min');
    // A probe made for now has no "leaves".
    expect(legTransitLine(one), '6 stops · every 8 min');
    expect(
        legTransitLine([
          {'lineShort': '1', 'stopCount': 1}
        ]),
        '1 stop');
    expect(
        legTransitLine([
          {'lineShort': '206'},
          {'lineShort': '5'},
        ], leaves: '9:14 AM'),
        '206 › 5 · leaves 9:14 AM');
    expect(legTransitLine([{}]), '');
  });

  test('legDistanceLine', () {
    expect(legDistanceLine(2400, 'Av. Infante Dom Henrique'),
        '2.4 km · Av. Infante Dom Henrique');
    expect(legDistanceLine(800, null), '800 m');
    expect(legDistanceLine(1100, '  '), '1.1 km');
  });

  group('legListSteps', () {
    test('walk, ride, walk in order, minutes rounded up to 1', () {
      final steps = legListSteps([
        {'mode': 'WALK', 'durationSeconds': 200},
        {'mode': 'TRANSIT', 'durationSeconds': 20, 'lineShort': '206'},
        {'mode': 'WALK', 'durationSeconds': 90},
      ]);
      expect(steps.map((s) => s.kind),
          [LegStepKind.walk, LegStepKind.ride, LegStepKind.walk]);
      expect(steps.map((s) => s.minutes), [3, 1, 2]);
      expect(steps[1].step['lineShort'], '206');
    });

    test('a kerb shuffle drops out, a gate stays', () {
      final steps = legListSteps([
        {'mode': 'WALK', 'durationSeconds': 12},
        {
          'mode': 'WALK',
          'durationSeconds': 5,
          'gateLabel': '3',
          'gate': 'exit'
        },
        {
          'mode': 'WALK',
          'durationSeconds': 0,
          'gateLabel': 'A',
          'gate': 'entrance'
        },
      ]);
      expect(
          steps.map((s) => s.kind), [LegStepKind.exit, LegStepKind.entrance]);
      expect(steps.map((s) => s.gate), ['3', 'A']);
    });

    test('no step data is no steps', () {
      expect(legListSteps(null), isEmpty);
    });
  });

  test('legDepartsLine: time beats frequency, fare joins either', () {
    expect(legDepartsLine(departs: '9:34 AM', everyMinutes: 8, fare: '€1.80'),
        'Departs 9:34 AM · €1.80');
    expect(
        legDepartsLine(everyMinutes: 8, fare: '€1.80'), 'Every 8 min · €1.80');
    expect(legDepartsLine(fare: '€1.80'), '€1.80');
    expect(legDepartsLine(everyMinutes: 0), isNull);
    expect(legDepartsLine(), isNull);
  });

  test('legDepartureFits: from the leave time to two hours after', () {
    final leave = DateTime(2027, 3, 1, 9, 30);
    expect(legDepartureFits(DateTime(2027, 3, 1, 9, 36), leave), isTrue);
    expect(legDepartureFits(DateTime(2027, 3, 1, 9, 29, 30), leave), isTrue);
    // Routed for 9:00 while the plan leaves at 9:30.
    expect(legDepartureFits(DateTime(2027, 3, 1, 9, 14), leave), isFalse);
    expect(legDepartureFits(DateTime(2027, 3, 1, 11, 45), leave), isFalse);
    // A plan moved to other dates.
    expect(legDepartureFits(DateTime(2027, 2, 27, 9, 36), leave), isFalse);
    // A day weeks ahead: the timetable was asked for whole weeks earlier.
    expect(legDepartureFits(DateTime(2027, 2, 15, 9, 36), leave), isTrue);
    expect(legDepartureFits(DateTime(2027, 2, 15, 9, 14), leave), isFalse);
    expect(legDepartureFits(DateTime(2027, 3, 1, 9, 36), null), isFalse);
  });
}
