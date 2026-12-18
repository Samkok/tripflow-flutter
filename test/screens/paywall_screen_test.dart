import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:purchases_flutter/purchases_flutter.dart';
import 'package:voyza/core/theme.dart';
import 'package:voyza/providers/subscription_provider.dart';
import 'package:voyza/providers/trial_offer_provider.dart';
import 'package:voyza/screens/paywall_screen.dart';
import 'package:voyza/utils/paywall_copy.dart';
import 'package:voyza/widgets/purchase_progress_panel.dart';

import '../helpers/fakes.dart';
import '../helpers/pump.dart';
import '../helpers/shots.dart';

const _ctx = PresentedOfferingContext('default', null, null);

Package _pkg(String id, PackageType type, double price, String priceString,
        {IntroductoryPrice? intro}) =>
    Package(
      '\$rc_${type.name}',
      type,
      StoreProduct(id, '', '', price, priceString, 'USD',
          introductoryPrice: intro),
      _ctx,
    );

// The live US prices on 2026-12-16 for Yearly and Monthly.
final _yearly = _pkg('premium.yearly', PackageType.annual, 39.99, r'$39.99',
    intro: const IntroductoryPrice(0, r'$0.00', 'P1W', 1, PeriodUnit.week, 1));
final _monthly = _pkg('premium.monthly', PackageType.monthly, 5.99, r'$5.99');
final _pass = _pkg('premium.weekly', PackageType.weekly, 4.99, r'$4.99');
final _lifetime =
    _pkg('premium.lifetime', PackageType.lifetime, 99.99, r'$99.99');

/// The store side as the tests need it: the four plans, and whether this
/// person can still claim the yearly trial ([trialUsed] null = still
/// finding out).
List<Override> _store({Future<bool>? trialUsed}) => [
      subscriptionProvider.overrideWith((ref) => FakeSubscriptionNotifier()),
      offeringsProvider.overrideWith((ref) async => null),
      yearlyPackageProvider.overrideWith((ref) async => _yearly),
      monthlyPackageProvider.overrideWith((ref) async => _monthly),
      weeklyPackageProvider.overrideWith((ref) async => _pass),
      lifetimePackageProvider.overrideWith((ref) async => _lifetime),
      introEligibilityProvider.overrideWith((ref) async => {
            'premium.yearly':
                IntroEligibilityStatus.introEligibilityStatusEligible,
          }),
      trialUsedProvider.overrideWith((ref) => trialUsed ?? Future.value(false)),
    ];

String _button(WidgetTester tester) {
  final text = find.descendant(
      of: find.byKey(const ValueKey('paywall-buy')),
      matching: find.byType(Text));
  return tester.widget<Text>(text).data!;
}

String _small(WidgetTester tester) => tester
    .widget<Text>(find.byKey(const ValueKey('paywall-small-print')))
    .data!;

Future<void> _open(WidgetTester tester, List<Override> overrides,
    {ThemeData? theme,
    GlobalKey? boundary,
    Size size = const Size(1170, 2532),
    double ratio = 3,
    PaywallMoment? moment}) async {
  await useMockPrefs();
  await pumpVoyza(
    tester,
    PaywallScreen(trigger: PaywallTrigger.placeLimit, moment: moment),
    overrides: overrides,
    theme: theme ?? AppTheme.lightTheme,
    scaffold: false,
    physicalSize: size,
    devicePixelRatio: ratio,
    boundaryKey: boundary,
  );
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadAppFonts);

  testWidgets('one general screen: no place named, three plans by how often',
      (tester) async {
    final boundary = GlobalKey();
    await _open(tester, _store(), boundary: boundary);

    expect(find.text('PRO FOR THE WAY YOU TRAVEL'), findsOneWidget);
    expect(find.text('As many places as a trip needs'), findsOneWidget);
    expect(
        find.text('Every place sorted into days, in one tap'), findsOneWidget);
    expect(find.text('Buddies add places without a limit'), findsOneWidget);
    expect(find.text('HOW OFTEN DO YOU TRAVEL?'), findsOneWidget);

    // The cards stand yearly, monthly, trip pass, lifetime.
    final ys = [
      for (final k in ['yearly', 'monthly', 'tripPass', 'lifetime'])
        tester.getTopLeft(find.byKey(ValueKey('paywall-plan-$k'))).dy,
    ];
    expect(ys, orderedEquals([...ys]..sort()));
    expect(find.text('FOR ONE TRIP'), findsOneWidget);
    expect(find.text('FOR A FEW TRIPS A YEAR'), findsOneWidget);
    expect(find.text('MONTH BY MONTH'), findsOneWidget);
    expect(find.text('PAY ONCE'), findsOneWidget);
    expect(find.text('BEST VALUE'), findsOneWidget);
    expect(find.text(r'$3.33 a month · save 44%'), findsOneWidget);
    expect(find.text('Renews weekly until you cancel'), findsOneWidget);
    expect(find.text('Nothing renews'), findsNothing,
        reason: 'the store pass renews; the card must not say otherwise');

    // Yearly is picked first, with its trial spelled out to the day.
    expect(_button(tester), 'START 7-DAY FREE TRIAL');
    final charge =
        DateFormat('d MMM').format(DateTime.now().add(const Duration(days: 7)));
    expect(_small(tester),
        '7 days free, then \$39.99 a year, charged on $charge unless you cancel.');

    if (const bool.fromEnvironment('SHOTS')) {
      await exportShot(tester, boundary, 'build/shots/paywall_yearly.png');
    }
  });

  testWidgets('the headline speaks to the door it was opened from',
      (tester) async {
    final boundary = GlobalKey();
    await _open(tester, _store(),
        boundary: boundary,
        moment: const OptimizedDayMoment(
            saved: Duration(minutes: 40), dayNumber: 1));
    expect(
        find.text('YOU JUST SAVED 40 MIN ON\u00a0DAY\u00a01'), findsOneWidget);
    expect(
        find.text('Free plans stop at 5 places. Pro takes every place the '
            'trip needs and sorts them into days.'),
        findsOneWidget);
    // Everything under the headline stays as built.
    expect(find.text('HOW OFTEN DO YOU TRAVEL?'), findsOneWidget);
    expect(_button(tester), 'START 7-DAY FREE TRIAL');
    if (const bool.fromEnvironment('SHOTS')) {
      await exportShot(tester, boundary, 'build/shots/paywall_optimize.png');
    }
  });

  testWidgets('at the 6th place the headline names it', (tester) async {
    final boundary = GlobalKey();
    await _open(tester, _store(),
        boundary: boundary,
        moment: const PlaceWaitingMoment(nth: 6, name: 'Fushimi Inari'));
    expect(find.text('YOUR 6TH PLACE IS WAITING'), findsOneWidget);
    expect(
        find.text('Free plans stop at 5. Pick a plan and Fushimi Inari is '
            'added straight away.'),
        findsOneWidget);
    if (const bool.fromEnvironment('SHOTS')) {
      await exportShot(tester, boundary, 'build/shots/paywall_place6.png');
    }
  });

  testWidgets('the button and the small print follow the picked card',
      (tester) async {
    final boundary = GlobalKey();
    await _open(tester, _store(), boundary: boundary);

    await tester.tap(find.byKey(const ValueKey('paywall-plan-monthly')));
    await tester.pumpAndSettle();
    expect(_button(tester), r'SUBSCRIBE FOR $5.99 A MONTH');
    expect(_small(tester),
        r'$5.99 charged today, then every month until you cancel.');
    expect(find.text('3 days free first'), findsNothing,
        reason: 'Monthly has no trial in either store');

    await tester
        .ensureVisible(find.byKey(const ValueKey('paywall-plan-lifetime')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('paywall-plan-lifetime')));
    await tester.pumpAndSettle();
    expect(_button(tester), r'BUY ONCE FOR $99.99');
    expect(_small(tester), r'$99.99 charged once. Nothing renews.');

    await tester.tap(find.byKey(const ValueKey('paywall-plan-tripPass')));
    await tester.pumpAndSettle();
    expect(_button(tester), r'GET THE TRIP PASS FOR $4.99');
    expect(_small(tester),
        r'$4.99 charged today, then every week until you cancel.');

    if (const bool.fromEnvironment('SHOTS')) {
      await exportShot(tester, boundary, 'build/shots/paywall_pass.png');
    }
  });

  testWidgets('no trial is promised while it is unsure, or once it is used',
      (tester) async {
    await _open(tester, _store(trialUsed: Completer<bool>().future));
    expect(_button(tester), r'SUBSCRIBE FOR $39.99 A YEAR');
    expect(find.text('7 days free first'), findsNothing);

    await _open(tester, _store(trialUsed: Future.value(true)));
    expect(_button(tester), r'SUBSCRIBE FOR $39.99 A YEAR');
    expect(_small(tester),
        r'$39.99 charged today, then every year until you cancel.');
  });

  testWidgets('on a small phone the plans scroll and the button stays',
      (tester) async {
    final boundary = GlobalKey();
    await _open(tester, _store(),
        size: const Size(750, 1334), ratio: 2, boundary: boundary);
    final screen = tester.view.physicalSize / tester.view.devicePixelRatio;
    expect(tester.getBottomLeft(find.byKey(const ValueKey('paywall-buy'))).dy,
        lessThan(screen.height));
    await tester.drag(
        find.text('HOW OFTEN DO YOU TRAVEL?'), const Offset(0, -600));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('paywall-plan-lifetime')).hitTestable(),
        findsOneWidget);
    if (const bool.fromEnvironment('SHOTS')) {
      await exportShot(tester, boundary, 'build/shots/paywall_small.png');
    }
  });

  testWidgets('on an iPhone 17 Pro every plan shows above the button box',
      (tester) async {
    final boundary = GlobalKey();
    await _open(tester, _store(),
        size: const Size(1206, 2622), ratio: 3, boundary: boundary);
    // The real phone's clock and home-bar areas (62 pt and 34 pt).
    tester.view.padding = const FakeViewPadding(top: 186, bottom: 102);
    tester.view.viewPadding = const FakeViewPadding(top: 186, bottom: 102);
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);
    await tester.pumpAndSettle();
    final boxTop =
        tester.getTopLeft(find.byKey(const ValueKey('paywall-bottom'))).dy;
    final lastCard = tester
        .getBottomLeft(find.byKey(const ValueKey('paywall-plan-lifetime')))
        .dy;
    expect(lastCard, lessThanOrEqualTo(boxTop),
        reason: 'all four plans visible without a scroll');
    if (const bool.fromEnvironment('SHOTS')) {
      await exportShot(tester, boundary, 'build/shots/paywall_17pro.png');
    }
  });

  testWidgets('dark mode reads the same', (tester) async {
    final boundary = GlobalKey();
    await _open(tester, _store(),
        theme: AppTheme.darkTheme, boundary: boundary);
    expect(find.text('PRO FOR THE WAY YOU TRAVEL'), findsOneWidget);
    if (const bool.fromEnvironment('SHOTS')) {
      await exportShot(tester, boundary, 'build/shots/paywall_dark.png');
    }
  });

  testWidgets('Not now and the X both close it', (tester) async {
    await useMockPrefs();
    await pumpVoyza(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => showPaywall(context),
          child: const Text('open'),
        ),
      ),
      overrides: _store(),
      theme: AppTheme.lightTheme,
    );
    for (final close in ['paywall-not-now', 'paywall-close']) {
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('PRO FOR THE WAY YOU TRAVEL'), findsOneWidget);
      await tester.tap(find.byKey(ValueKey(close)));
      await tester.pumpAndSettle();
      expect(find.text('PRO FOR THE WAY YOU TRAVEL'), findsNothing,
          reason: close);
    }
  });

  testWidgets('while buying, the panel says it is being processed',
      (tester) async {
    // Sam, 2026-12-18: tell people the payment is being processed.
    final store = Completer<bool>();
    await _open(tester, [
      ..._store(),
      subscriptionProvider.overrideWith((ref) => _Buying(store.future)),
    ]);
    expect(_button(tester), 'START 7-DAY FREE TRIAL');

    await tester.tap(find.byKey(const ValueKey('paywall-buy')));
    await tester.pump();
    expect(find.byKey(const ValueKey('purchase-progress')), findsOneWidget);
    expect(find.text('STARTING YOUR FREE TRIAL'), findsOneWidget);
    expect(find.text('Waiting for the $purchaseStoreName'), findsOneWidget);
    expect(find.text('Turning on your trial'), findsOneWidget);
    expect(
        find.text('Finish in the $purchaseStoreName window. '
            'Keep the app open.'),
        findsOneWidget);
    expect(find.text('PRO FOR THE WAY YOU TRAVEL'), findsNothing,
        reason: 'the plans are covered, so nothing is tapped twice');

    // Cancelled in the store's window: back to the plans.
    store.complete(false);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('purchase-progress')), findsNothing);
    expect(find.text('PRO FOR THE WAY YOU TRAVEL'), findsOneWidget);
  });

  for (final dark in [false, true]) {
    testWidgets('the panel ticks the steps off (${dark ? 'dark' : 'light'})',
        (tester) async {
      final boundary = GlobalKey();
      final step = ValueNotifier(PurchaseStep.store);
      await pumpVoyza(
        tester,
        ValueListenableBuilder<PurchaseStep>(
          valueListenable: step,
          builder: (_, s, __) => PurchaseProgressPanel(
              kind: PurchaseKind.subscribe, step: s, store: 'App Store'),
        ),
        theme: dark ? AppTheme.darkTheme : AppTheme.lightTheme,
        boundaryKey: boundary,
      );
      final out = Platform.environment['VOYZA_UX_SHOTS_OUT'];
      Future<void> shot(String name) async {
        if (out == null) return;
        await exportShot(tester, boundary,
            '$out/purchase_${name}_${dark ? 'dark' : 'light'}.png');
      }

      await tester.pump();
      expect(find.text('PROCESSING YOUR PAYMENT'), findsOneWidget);
      expect(find.text('Waiting for the App Store'), findsOneWidget);
      await shot('1_store');

      step.value = PurchaseStep.unlocking;
      await tester.pump();
      expect(find.text('Confirmed by the App Store'), findsOneWidget);
      expect(find.text('Turning on Pro'), findsOneWidget);
      expect(
          find.byKey(const ValueKey('purchase-progress-note')), findsOneWidget);
      await shot('2_unlocking');

      step.value = PurchaseStep.done;
      await tester.pump();
      expect(find.text("YOU'RE PRO"), findsOneWidget);
      expect(find.text('Pro is on'), findsOneWidget);
      expect(
          find.byKey(const ValueKey('purchase-progress-note')), findsNothing);
      await shot('3_done');
    });
  }
}

/// A store whose answer the test gives: [answer] is what the purchase
/// returns (false = cancelled in the store's window).
class _Buying extends FakeSubscriptionNotifier {
  _Buying(this.answer);

  final Future<bool> answer;

  @override
  String? get lastPurchaseErrorCode => null;

  @override
  Future<bool> purchasePackage(Package package) => answer;
}
