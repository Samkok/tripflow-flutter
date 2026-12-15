import 'dart:ui' show Brightness;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:voyza/main.dart' show SharedPrefsCache;
import 'package:voyza/providers/theme_provider.dart';
import 'package:voyza/widgets/appearance_picker.dart';

void main() {
  group('Appearance (step 9a)', () {
    test('Light and Dark hold whatever the phone does; Automatic follows it',
        () {
      var phone = Brightness.dark;
      final n = ThemeNotifier(brightness: () => phone);
      addTearDown(n.dispose);

      n.appearance = Appearance.light;
      expect(n.state, ThemeMode.light);
      n.didChangePlatformBrightness();
      expect(n.state, ThemeMode.light, reason: 'Light ignores a dark phone');

      phone = Brightness.light;
      n.appearance = Appearance.dark;
      expect(n.state, ThemeMode.dark);
      n.didChangePlatformBrightness();
      expect(n.state, ThemeMode.dark, reason: 'Dark ignores a light phone');

      n.appearance = Appearance.automatic;
      expect(n.state, ThemeMode.light);
      phone = Brightness.dark;
      n.didChangePlatformBrightness();
      expect(n.state, ThemeMode.dark);
    });

    test('a saved choice is read back; anything else means Automatic', () {
      expect(AppearanceNotifier.parse('dark'), Appearance.dark);
      expect(AppearanceNotifier.parse('light'), Appearance.light);
      expect(AppearanceNotifier.parse(null), Appearance.automatic);
      expect(AppearanceNotifier.parse('sepia'), Appearance.automatic);
    });

    test('the choice is saved and the theme follows it at once', () async {
      SharedPreferences.setMockInitialValues({'appearance_v1': 'dark'});
      SharedPrefsCache.debugSetInstance(await SharedPreferences.getInstance());
      final c = ProviderContainer();
      addTearDown(c.dispose);
      expect(c.read(appearanceProvider), Appearance.dark);
      expect(c.read(themeProvider), ThemeMode.dark);

      await c.read(appearanceProvider.notifier).choose(Appearance.light);
      expect(c.read(themeProvider), ThemeMode.light);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('appearance_v1'), 'light');
    });

    testWidgets('tapping DARK in the You tab picker switches the app',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      SharedPrefsCache.debugSetInstance(await SharedPreferences.getInstance());
      final container = ProviderContainer(overrides: [
        appearanceProvider.overrideWith(
            (ref) => AppearanceNotifier(initial: Appearance.automatic)),
      ]);
      addTearDown(container.dispose);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: AppearancePicker())),
      ));
      expect(find.text('Light or dark, as your phone is set.'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('appearance-dark')));
      await tester.pump();
      expect(container.read(appearanceProvider), Appearance.dark);
      expect(container.read(themeProvider), ThemeMode.dark);
      expect(find.text('Stays dark, whatever your phone is set to.'),
          findsOneWidget);
    });
  });
}
