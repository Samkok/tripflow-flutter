import 'dart:ui' show Brightness;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyza/core/lines.dart';
import 'package:voyza/core/theme.dart';
import 'package:voyza/providers/all_days_route_provider.dart';
import 'package:voyza/providers/theme_provider.dart';

import '../helpers/fakes.dart';

double _contrast(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  final hi = la > lb ? la : lb, lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  group('Lines colours (contrast as drawn on the canvas)', () {
    for (final (name, p) in [
      ('light', LinesPalette.light),
      ('dark', LinesPalette.dark),
    ]) {
      test('$name: text and quiet text read on the screens', () {
        expect(_contrast(p.ink, p.surface), greaterThanOrEqualTo(4.5));
        expect(_contrast(p.quiet, p.surface), greaterThanOrEqualTo(4.5));
        expect(_contrast(p.ink, p.pale), greaterThanOrEqualTo(4.5));
        expect(
            _contrast(p.closingText, p.closingFill), greaterThanOrEqualTo(4.5));
      });

      test('$name: every day colour carries its label', () {
        for (final c in p.days) {
          expect(_contrast(p.onDay(c), c), greaterThanOrEqualTo(4.5),
              reason: c.toString());
        }
      });
    }

    test('dark day colours stand out from the dark screens', () {
      for (final c in LinesPalette.dark.days) {
        expect(
            _contrast(c, LinesPalette.dark.surface), greaterThanOrEqualTo(3.0),
            reason: c.toString());
      }
    });

    test('labels on day colours: white on red, dark on amber and on dark', () {
      const p = LinesPalette.light;
      expect(p.onDay(p.day(0)), Colors.white);
      expect(p.onDay(p.day(3)), const Color(0xFF121211));
      for (final c in LinesPalette.dark.days) {
        expect(LinesPalette.dark.onDay(c), const Color(0xFF121211));
      }
    });

    test('long trips repeat the colours from day 1', () {
      const p = LinesPalette.light;
      expect(p.day(p.days.length), p.day(0));
    });

    test('the paper set is the light set', () {
      expect(kDayRouteColors, LinesPalette.light.days);
    });
  });

  group('the app theme', () {
    test('both themes carry the Lines palette and fonts', () {
      expect(AppTheme.lightTheme.extension<LinesPalette>(),
          same(LinesPalette.light));
      expect(AppTheme.darkTheme.extension<LinesPalette>(),
          same(LinesPalette.dark));
      expect(AppTheme.darkTheme.scaffoldBackgroundColor,
          LinesPalette.dark.surface);
      expect(AppTheme.lightTheme.colorScheme.primary, LinesPalette.light.ink);
      expect(AppTheme.lightTheme.textTheme.bodyLarge?.fontFamily, 'Barlow');
      expect(AppTheme.lightTheme.textTheme.headlineSmall?.fontFamily,
          'Barlow Condensed');
    });

    test('the main colour carries its label in both modes', () {
      for (final t in [AppTheme.lightTheme, AppTheme.darkTheme]) {
        expect(_contrast(t.colorScheme.onPrimary, t.colorScheme.primary),
            greaterThanOrEqualTo(4.5));
      }
    });
  });

  group('light or dark follows the phone', () {
    test('starts as the phone is set and follows it', () {
      var phone = Brightness.dark;
      final n = ThemeNotifier(brightness: () => phone);
      addTearDown(n.dispose);
      expect(n.state, ThemeMode.dark);
      phone = Brightness.light;
      n.didChangePlatformBrightness();
      expect(n.state, ThemeMode.light);
    });

    test('day colours switch to the dark set on a dark phone', () {
      final day = DateTime(2027, 4, 10);
      for (final (mode, p) in [
        (ThemeMode.light, LinesPalette.light),
        (ThemeMode.dark, LinesPalette.dark),
      ]) {
        final c = ProviderContainer(overrides: [
          themeProvider.overrideWith((ref) => FakeThemeNotifier(mode)),
          activeTripDayAxisProvider
              .overrideWithValue([day, day.add(const Duration(days: 1))]),
        ]);
        addTearDown(c.dispose);
        final colors = c.read(tripDayColorsProvider);
        expect(colors[day], p.day(0));
        expect(colors[day.add(const Duration(days: 1))], p.day(1));
      }
    });
  });
}
