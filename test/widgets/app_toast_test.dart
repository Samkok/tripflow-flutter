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
}
