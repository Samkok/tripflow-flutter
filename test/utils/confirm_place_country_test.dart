import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyza/models/trip.dart';
import 'package:voyza/utils/trip_date_validator.dart';

import '../helpers/fakes.dart';

/// Runs [confirmPlaceCountry] from a button and records its answer and the
/// country it asked to add.
Future<({List<bool> answers, List<String> added})> _pump(
    WidgetTester tester, Trip? trip, String? placeCountry) async {
  final answers = <bool>[];
  final added = <String>[];
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: Builder(
        builder: (ctx) => TextButton(
          onPressed: () async => answers.add(await confirmPlaceCountry(
            ctx,
            trip,
            placeCountry,
            onAddCountry: (code) async => added.add(code),
          )),
          child: const Text('add'),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('add'));
  await tester.pumpAndSettle();
  return (answers: answers, added: added);
}

void main() {
  final taipei = sampleTrip(countryCode: 'TW');

  testWidgets('a place in the trip country goes straight in', (tester) async {
    final r = await _pump(tester, taipei, 'tw');
    expect(r.answers, [true]);
    expect(find.text('Add anyway?'), findsNothing);
  });

  testWidgets('another country asks "Add anyway?" and adds the country',
      (tester) async {
    final r = await _pump(tester, taipei, 'JP');
    expect(find.text('Add anyway?'), findsOneWidget);
    expect(
        find.text('This place is in Japan. "Taipei" goes to Taiwan. Adding it '
            'adds Japan to the trip.'),
        findsOneWidget);
    await tester.tap(find.byKey(const Key('add-anyway')));
    await tester.pumpAndSettle();
    expect(r.answers, [true]);
    expect(r.added, ['JP']);
  });

  testWidgets('Cancel adds nothing', (tester) async {
    final r = await _pump(tester, taipei, 'JP');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(r.answers, [false]);
    expect(r.added, isEmpty);
  });

  testWidgets('a country already added is not asked again', (tester) async {
    final r = await _pump(
        tester, taipei.copyWith(extraCountryCodes: const ['JP']), 'JP');
    expect(r.answers, [true]);
    expect(find.text('Add anyway?'), findsNothing);
  });

  testWidgets('the question names every country the trip goes to',
      (tester) async {
    await _pump(
        tester, taipei.copyWith(extraCountryCodes: const ['JP', 'KR']), 'PT');
    expect(
        find.textContaining('"Taipei" goes to Taiwan, Japan and South Korea.'),
        findsOneWidget);
  });

  testWidgets('no trip, no trip country or no place country: no question',
      (tester) async {
    expect((await _pump(tester, null, 'JP')).answers, [true]);
    expect((await _pump(tester, sampleTrip(countryCode: null), 'JP')).answers,
        [true]);
    expect((await _pump(tester, taipei, null)).answers, [true]);
  });

  test('countryCodes: the main country first, extras after, no repeats', () {
    final trip = taipei.copyWith(extraCountryCodes: const ['jp', 'TW', 'JP']);
    expect(trip.countryCodes, ['TW', 'JP']);
  });

  test('extra countries survive a JSON round trip', () {
    final trip = Trip.fromJson(
        taipei.copyWith(extraCountryCodes: const ['JP']).toJson());
    expect(trip.extraCountryCodes, ['JP']);
    expect(
        Trip.fromJson({...taipei.toJson()}..remove('extra_country_codes'))
            .extraCountryCodes,
        isEmpty,
        reason: 'a server without the column yet');
  });
}
