import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyza/providers/subscription_provider.dart';
import 'package:voyza/screens/paywall_screen.dart';
import 'package:voyza/utils/pro_status_copy.dart';
import 'package:voyza/widgets/pro_status_row.dart';

import '../helpers/fakes.dart';
import '../helpers/pump.dart';

final _now = DateTime.now();

Future<FakeSubscriptionNotifier> _pump(WidgetTester tester, ProStatus status,
    {String? manageUrl = 'https://apps.apple.com/account'}) async {
  await useMockPrefs();
  final subs = FakeSubscriptionNotifier();
  await pumpVoyza(
    tester,
    const Padding(padding: EdgeInsets.all(16), child: ProStatusRow()),
    overrides: [
      proStatusProvider.overrideWithValue(status),
      subscriptionProvider.overrideWith((ref) => subs),
      // The Pro screen the row opens asks these.
      offeringsProvider.overrideWith((ref) async => null),
      yearlyPackageProvider.overrideWith((ref) async => null),
      monthlyPackageProvider.overrideWith((ref) async => null),
      weeklyPackageProvider.overrideWith((ref) async => null),
      lifetimePackageProvider.overrideWith((ref) async => null),
      managementUrlProvider.overrideWith((ref) async => manageUrl),
    ],
  );
  await tester.pumpAndSettle();
  return subs;
}

void main() {
  testWidgets('free sells what Pro adds', (tester) async {
    await _pump(tester, ProStatus.free);
    expect(find.text('VOYZA PRO'), findsOneWidget);
    expect(find.text('Add places and Auto-plan your days'), findsOneWidget);
    expect(find.byKey(const Key('pro-status-upgrade')), findsOneWidget);
  });

  testWidgets('a trial says when it ends', (tester) async {
    await _pump(
        tester,
        ProStatus(
            tier: ProTier.trial,
            expiresAt: _now.add(const Duration(days: 2, hours: 2))));
    expect(find.text('VOYZA PRO TRIAL'), findsOneWidget);
    expect(find.text('Ends in 3 days'), findsOneWidget);
    expect(find.byKey(const Key('pro-status-upgrade')), findsNothing);
  });

  testWidgets('pro says when it renews', (tester) async {
    await _pump(
        tester,
        ProStatus(
            tier: ProTier.pro,
            expiresAt: DateTime(2027, 3, 9),
            willRenew: true));
    expect(find.text('Renews 9 Mar 2027'), findsOneWidget);
  });

  testWidgets('lifetime says so', (tester) async {
    await _pump(tester, const ProStatus(tier: ProTier.pro));
    expect(find.text('Lifetime'), findsOneWidget);
  });

  testWidgets('free: one tap opens the plans, and refreshes on return',
      (tester) async {
    final subs = await _pump(tester, ProStatus.free);
    await tester.tap(find.byKey(const Key('pro-status-upgrade')));
    await tester.pumpAndSettle();
    expect(find.text('PRO FOR THE WAY YOU TRAVEL'), findsOneWidget);
    expect(find.text('HOW OFTEN DO YOU TRAVEL?'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('paywall-not-now')));
    await tester.pumpAndSettle();
    expect(find.text('PRO FOR THE WAY YOU TRAVEL'), findsNothing);
    expect(subs.refreshes, 1);
  });

  testWidgets('a member: one tap opens their plan and how to manage it',
      (tester) async {
    await _pump(
        tester,
        ProStatus(
            tier: ProTier.pro,
            expiresAt: DateTime(2027, 3, 9),
            willRenew: true,
            productId: 'premium.yearly'));
    await tester.tap(find.byKey(const Key('pro-status-row')));
    await tester.pumpAndSettle();
    expect(find.text('YOU HAVE PRO'), findsOneWidget);
    expect(find.text('YEARLY PLAN'), findsOneWidget);
    expect(
        tester.widget<Text>(find.byKey(const ValueKey('pro-member-line'))).data,
        'Renews 9 Mar 2027');
    expect(find.byKey(const ValueKey('pro-manage')), findsOneWidget);
    expect(find.text('HOW OFTEN DO YOU TRAVEL?'), findsNothing,
        reason: 'a member is not sold the plans again');
    expect(find.text('DONE'), findsOneWidget);
  });

  testWidgets('a member can manage even without a link from RevenueCat',
      (tester) async {
    await _pump(
        tester,
        ProStatus(
            tier: ProTier.pro,
            expiresAt: DateTime(2027, 3, 9),
            willRenew: true,
            productId: 'premium.monthly'),
        manageUrl: null);
    await tester.tap(find.byKey(const Key('pro-status-row')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('pro-manage')), findsOneWidget);
    expect(storeSubscriptionsUrl(ios: true),
        'https://apps.apple.com/account/subscriptions');
    expect(storeSubscriptionsUrl(ios: false),
        contains('package=com.superiordev.voyza'));
  });

  testWidgets('a trial member sees when it ends and what happens then',
      (tester) async {
    await _pump(
        tester,
        ProStatus(
            tier: ProTier.trial,
            startedAt: _now.subtract(const Duration(days: 2)),
            expiresAt: _now.add(const Duration(days: 5)),
            willRenew: true,
            productId: 'premium.yearly'));
    await tester.tap(find.byKey(const Key('pro-status-row')));
    await tester.pumpAndSettle();
    expect(find.text('YOUR PRO TRIAL'), findsOneWidget);
    expect(find.text('TRIAL'), findsWidgets);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(
        find.textContaining('Yearly plan billing starts on'), findsOneWidget);
  });

  testWidgets('lifetime: nothing to manage', (tester) async {
    await _pump(tester, const ProStatus(tier: ProTier.pro));
    await tester.tap(find.byKey(const Key('pro-status-row')));
    await tester.pumpAndSettle();
    expect(find.text('LIFETIME'), findsOneWidget);
    expect(find.text('Paid once. Nothing renews.'), findsOneWidget);
    expect(find.byKey(const ValueKey('pro-manage')), findsNothing);
  });
}
