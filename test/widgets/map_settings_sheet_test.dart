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
    expect(find.text('Area distance'), findsOneWidget);
    expect(find.textContaining("Optimize doesn't use it"), findsOneWidget);

    await tester.tap(find.byKey(const Key('map-settings-areas')));
    await tester.pumpAndSettle();
    expect(container.read(showAreasProvider), isFalse);
    expect(prefs.getBool('map_show_areas'), isFalse);
    expect(find.text('Area distance'), findsNothing);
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
}
