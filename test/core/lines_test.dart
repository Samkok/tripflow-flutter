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

      test('$name: colour B reads: blue buttons, blue text, cyan chips', () {
        expect(_contrast(p.onAction, p.action), greaterThanOrEqualTo(4.5));
        expect(_contrast(p.onAccent, p.accent), greaterThanOrEqualTo(4.5));
        for (final bg in [p.surface, p.pale]) {
          expect(_contrast(p.actionText, bg), greaterThanOrEqualTo(4.5));
          expect(_contrast(p.actionLine, bg), greaterThanOrEqualTo(3.0));
        }
        // The open day's band carries navy text and the second line.
        for (final t in p.dayTints) {
          expect(_contrast(p.ink, t), greaterThanOrEqualTo(4.5),
              reason: t.toString());
          expect(_contrast(p.quiet, t), greaterThanOrEqualTo(4.5),
              reason: t.toString());
          expect(_contrast(p.actionText, t), greaterThanOrEqualTo(4.5),
              reason: t.toString());
        }
        expect(p.dayTints.length, p.days.length);
        // The tab bar: active blue, the others slate.
        expect(_contrast(p.actionText, p.tabBar), greaterThanOrEqualTo(4.5));
        expect(_contrast(p.quiet, p.tabBar), greaterThanOrEqualTo(4.5));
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
      expect(p.onDay(p.day(3)), const Color(0xFF0D1622));
      for (final c in LinesPalette.dark.days) {
        expect(LinesPalette.dark.onDay(c), const Color(0xFF0D1622));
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
      // Older screens read primary for text: the blue text shade.
      expect(AppTheme.lightTheme.colorScheme.primary,
          LinesPalette.light.actionText);
      expect(
          AppTheme.darkTheme.colorScheme.primary, LinesPalette.dark.actionText);
      expect(AppTheme.lightTheme.textTheme.bodyLarge?.fontFamily, 'Barlow');
      expect(AppTheme.lightTheme.textTheme.headlineSmall?.fontFamily,
          'Barlow Condensed');
    });

    test('the main colour carries its label in both modes', () {
      for (final t in [AppTheme.lightTheme, AppTheme.darkTheme]) {
        expect(_contrast(t.colorScheme.onPrimary, t.colorScheme.primary),
            greaterThanOrEqualTo(4.5));
        expect(_contrast(t.colorScheme.primary, t.colorScheme.surface),
            greaterThanOrEqualTo(4.5));
      }
    });

    test('filled buttons are VoyZa blue with white labels in both modes', () {
      for (final (t, p) in [
        (AppTheme.lightTheme, LinesPalette.light),
        (AppTheme.darkTheme, LinesPalette.dark),
      ]) {
        final style = t.filledButtonTheme.style!;
        expect(style.backgroundColor!.resolve({}), p.action);
        expect(style.foregroundColor!.resolve({}), p.onAction);
        expect(t.elevatedButtonTheme.style!.backgroundColor!.resolve({}),
            p.action);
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
