import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyza/widgets/app_toast.dart';

void main() {
  testWidgets('a toast from the root navigator\'s own context shows',
      (tester) async {
    // "Sort into days" keeps this context to toast after its sheet has
    // closed: the Undo summary and "Plan undone" were never seen.
    final key = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
      navigatorKey: key,
      home: const Scaffold(body: SizedBox()),
    ));

    AppToast.info(key.currentContext!, 'Plan undone — days restored.');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Plan undone — days restored.'), findsOneWidget);

    AppToast.dismiss();
    await tester.pumpAndSettle(const Duration(seconds: 3));
  });

  Future<GlobalKey<NavigatorState>> pumpUnder(
      WidgetTester tester, List<String> taps,
      {Widget? top}) async {
    final key = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
      navigatorKey: key,
      home: Scaffold(
        body: Column(
          children: [
            if (top != null) top,
            const Spacer(),
            // A full-width button along the bottom, where the toast sits.
            SizedBox(
              height: 160,
              width: double.infinity,
              child: TextButton(
                onPressed: () => taps.add('under'),
                child: const Text('under'),
              ),
            ),
          ],
        ),
      ),
    ));
    return key;
  }

  // The slide-in starts after the first frame and its ticker's clock on
  // the next one: three pumps to have the toast in place (still in its
  // half-second grace), [armed] to be past it.
  Future<void> settleIn(WidgetTester tester, {bool armed = false}) async {
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    if (armed) await tester.pump(const Duration(milliseconds: 300));
  }

  Future<void> settleOut(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
  }

  void show(GlobalKey<NavigatorState> key, List<String> taps) =>
      AppToast.info(key.currentContext!, 'Lisbon is off the map.',
          actionLabel: 'Undo', onAction: () => taps.add('undo'));

  testWidgets('a tap already on its way goes through the new toast',
      (tester) async {
    // Sam, 2026-12-18: the toast came up on the button he tapped next.
    final taps = <String>[];
    final key = await pumpUnder(tester, taps);
    show(key, taps);
    await settleIn(tester);
    expect(find.text('UNDO'), findsOneWidget);

    await tester.tap(find.text('UNDO'), warnIfMissed: false);
    await tester.pump();
    expect(taps, ['under'], reason: 'too soon for UNDO: the tap went under');
    await settleOut(tester);
    expect(find.text('Lisbon is off the map.'), findsNothing,
        reason: 'and the toast stepped aside');
  });

  testWidgets('once seen, its action works and a tap on it dismisses it',
      (tester) async {
    final taps = <String>[];
    final key = await pumpUnder(tester, taps);
    show(key, taps);
    await settleIn(tester, armed: true);
    final screen = tester.view.physicalSize / tester.view.devicePixelRatio;
    expect(
        tester.getCenter(find.text('UNDO')).dy, greaterThan(screen.height / 2),
        reason: 'no anchor, no sheet: at the bottom');
    await tester.tap(find.text('UNDO'));
    await tester.pump();
    expect(taps, ['undo']);
    await settleOut(tester);
    expect(find.text('UNDO'), findsNothing);

    show(key, taps);
    await settleIn(tester, armed: true);
    await tester.tap(find.text('Lisbon is off the map.'));
    await settleOut(tester);
    expect(taps, ['undo'], reason: 'the tap dismissed it, nothing under');
    expect(find.text('Lisbon is off the map.'), findsNothing);
  });

  testWidgets('touches elsewhere leave the toast and its Undo on offer',
      (tester) async {
    final taps = <String>[];
    final key = await pumpUnder(tester, taps);
    show(key, taps);
    await settleIn(tester);
    await tester.tapAt(const Offset(200, 100));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('UNDO'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    await settleOut(tester);
    expect(find.text('UNDO'), findsNothing, reason: 'gone after 4 s');
  });

  testWidgets('under a ToastAnchor when one is showing (the map bars)',
      (tester) async {
    final taps = <String>[];
    final key = await pumpUnder(tester, taps,
        top: const Column(children: [
          SizedBox(height: 120, child: Text('bars')),
          ToastAnchor(),
        ]));
    show(key, taps);
    await settleIn(tester, armed: true);
    final toastTop = tester
        .getTopLeft(find.ancestor(
            of: find.text('Lisbon is off the map.'),
            matching: find.byType(ClipRRect)))
        .dy;
    expect(toastTop, 128, reason: '8 under the anchor at 120');
    await tester.pump(const Duration(seconds: 4));
    await settleOut(tester);
  });

  testWidgets('over a sheet it sits at the top, off the sheet\'s buttons',
      (tester) async {
    final taps = <String>[];
    final key = await pumpUnder(tester, taps);
    showModalBottomSheet<void>(
      context: key.currentContext!,
      builder: (ctx) => SizedBox(
        height: 200,
        child: TextButton(
          onPressed: () => AppToast.success(ctx, 'Added to Day 2',
              actionLabel: 'Undo', onAction: () {}),
          child: const Text('ADD'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('ADD'));
    await settleIn(tester, armed: true);
    final screen = tester.view.physicalSize / tester.view.devicePixelRatio;
    expect(tester.getCenter(find.text('UNDO')).dy, lessThan(screen.height / 3));
    await tester.pump(const Duration(seconds: 4));
    await settleOut(tester);
  });
}
