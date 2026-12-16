import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyza/providers/debounced_settings_provider.dart';
import 'package:voyza/providers/map_ui_state_provider.dart';
import 'package:voyza/widgets/map_settings_sheet.dart';

import '../helpers/pump.dart';

void main() {
  testWidgets('the names switch flips the provider and is remembered',
      (tester) async {
    final prefs = await useMockPrefs();
    final container = await pumpVoyza(tester, const MapSettingsSheetBody());
    await tester.pumpAndSettle();
    expect(container.read(showPlaceNamesProvider), isTrue);

    await tester.tap(find.byKey(const Key('map-settings-place-names')));
    await tester.pumpAndSettle();
    expect(container.read(showPlaceNamesProvider), isFalse);
    expect(prefs.getBool('map_show_place_names'), isFalse);
  });

  testWidgets('a remembered choice is the first frame\'s value',
      (tester) async {
    await useMockPrefs({'map_show_place_names': false});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    expect(container.read(showPlaceNamesProvider), isFalse);
  });

  testWidgets('the areas switch hides the distance and is remembered',
      (tester) async {
    final prefs = await useMockPrefs();
    final container = await pumpVoyza(tester, const MapSettingsSheetBody());
    await tester.pumpAndSettle();
    expect(container.read(showAreasProvider), isTrue);
    expect(find.text('Distance'), findsOneWidget);
    expect(find.textContaining("Optimize doesn't use it"), findsOneWidget);

    await tester.tap(find.byKey(const Key('map-settings-areas')));
    await tester.pumpAndSettle();
    expect(container.read(showAreasProvider), isFalse);
    expect(prefs.getBool('map_show_areas'), isFalse);
    expect(find.text('Distance'), findsNothing);
  });

  testWidgets('dragging the slider changes the area distance preview',
      (tester) async {
    await useMockPrefs();
    final container = await pumpVoyza(tester, const MapSettingsSheetBody());
    await tester.pumpAndSettle();
    final before = container.read(proximityThresholdPreviewProvider);

    await tester.drag(find.byKey(const Key('map-settings-zone-slider')),
        const Offset(120, 0));
    await tester.pumpAndSettle();
    expect(container.read(proximityThresholdPreviewProvider),
        isNot(equals(before)));
    // Let any debounce run out so no timer outlives the test.
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('typing a distance sets it and closes cleanly', (tester) async {
    await useMockPrefs();
    final container = await pumpVoyza(tester, const MapSettingsSheetBody());
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('map-settings-zone-value')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '3000');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    // Through the whole exit animation: the old dialog disposed its text
    // controller while it was still on screen.
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(container.read(proximityThresholdPreviewProvider), 3000);
    expect(find.text('3.0km'), findsOneWidget);
  });

  testWidgets('On the map: only the switches and a quiet Refresh',
      (tester) async {
    await useMockPrefs();
    await pumpVoyza(tester, const MapSettingsSheetBody(eyebrow: 'MAP · DAY 2'));
    await tester.pumpAndSettle();
    expect(find.text('MAP · DAY 2'), findsOneWidget);
    expect(find.text('ON THE MAP'), findsOneWidget);
    expect(find.text('AREAS'), findsOneWidget);
    expect(find.text('PLACE NAMES'), findsOneWidget);
    expect(find.text("A buddy's change not showing?"), findsOneWidget);
    // The day's actions live elsewhere now.
    for (final gone in [
      'Fit the day on the map',
      'Share the route as a picture',
      'Clear the route',
      'Show another trip',
    ]) {
      expect(find.text(gone), findsNothing);
    }
  });

  testWidgets('Refresh closes the sheet and asks the map to refresh',
      (tester) async {
    await useMockPrefs();
    String? result = 'unset';
    await pumpVoyza(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () async => result = await showMapLayersSheet(context),
          child: const Text('open'),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('map-layers-refresh')));
    await tester.pumpAndSettle();
    expect(result, 'refresh');
    expect(find.text('ON THE MAP'), findsNothing);

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('map-layers-close')));
    await tester.pumpAndSettle();
    expect(result, isNull);
  });
}
