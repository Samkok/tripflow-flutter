import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyza/widgets/lines_action_sheet.dart';
import 'package:voyza/widgets/lines_kit.dart';
import 'package:voyza/widgets/stay_duration_dialog.dart';

import '../helpers/pump.dart';

/// A button that runs [open] with a context under the app's theme, and
/// keeps what it returned in [result].
class _Opener extends StatelessWidget {
  const _Opener(this.open);
  final Future<Object?> Function(BuildContext) open;
  static Object? result;

  @override
  Widget build(BuildContext context) => Center(
        child: TextButton(
          key: const Key('open'),
          onPressed: () async => result = await open(context),
          child: const Text('open'),
        ),
      );
}

Future<void> _open(
    WidgetTester tester, Future<Object?> Function(BuildContext) open) async {
  await useMockPrefs();
  _Opener.result = null;
  await pumpVoyza(tester, _Opener(open));
  await tester.tap(find.byKey(const Key('open')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('the action sheet: eyebrow, title and rows in capitals',
      (tester) async {
    await _open(
        tester,
        (c) => showLinesActions<String>(c,
                eyebrow: 'Stop',
                title: 'Homer Hulbert Park',
                actions: const [
                  LinesAction('done', icon: Icons.check, label: 'Mark as done'),
                  LinesAction('trip',
                      icon: Icons.luggage,
                      label: 'The whole trip',
                      subtitle: 'Add trip dates first',
                      enabled: false),
                  LinesAction('delete',
                      icon: Icons.delete, label: 'Delete', destructive: true),
                ]));
    expect(find.text('STOP'), findsOneWidget);
    expect(find.text('HOMER HULBERT PARK'), findsOneWidget);
    expect(find.text('MARK AS DONE'), findsOneWidget);
    expect(find.text('Add trip dates first'), findsOneWidget);

    // A greyed row does nothing.
    await tester.tap(find.byKey(const Key('lines-action-trip')));
    await tester.pumpAndSettle();
    expect(find.text('MARK AS DONE'), findsOneWidget);

    await tester.tap(find.byKey(const Key('lines-action-done')));
    await tester.pumpAndSettle();
    expect(_Opener.result, 'done');
    expect(find.text('MARK AS DONE'), findsNothing);
  });

  testWidgets('a text prompt returns the trimmed text and checks it',
      (tester) async {
    await _open(
        tester,
        (c) => showLinesTextPrompt(c,
            eyebrow: 'Rename',
            title: 'Name this place',
            initial: 'Old',
            confirmLabel: 'Save name',
            validate: (t) => t.length < 3 ? 'Too short' : null));
    expect(find.text('NAME THIS PLACE'), findsOneWidget);
    expect(find.text('SAVE NAME'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('lines-prompt-field')), 'ab');
    await tester.tap(find.byKey(const Key('lines-prompt-confirm')));
    await tester.pumpAndSettle();
    expect(find.text('Too short'), findsOneWidget);

    await tester.enterText(
        find.byKey(const Key('lines-prompt-field')), '  Gran Café  ');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    // Through the whole exit: the field's controller must outlive it.
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(_Opener.result, 'Gran Café');
  });

  testWidgets('an empty prompt cannot be confirmed', (tester) async {
    await _open(tester, (c) => showLinesTextPrompt(c, title: 'Name'));
    final button = tester.widget<FilledButton>(find.descendant(
        of: find.byKey(const Key('lines-prompt-confirm')),
        matching: find.byType(FilledButton)));
    expect(button.onPressed, isNull);
  });

  testWidgets('a confirm is true only when confirmed', (tester) async {
    await _open(
        tester,
        (c) => showLinesConfirm(c,
            title: 'Delete this place?',
            message: 'This can\'t be undone.',
            confirmLabel: 'Delete',
            destructive: true));
    expect(find.text('DELETE THIS PLACE?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('lines-confirm-no')));
    await tester.pumpAndSettle();
    expect(_Opener.result, isFalse);

    await tester.tap(find.byKey(const Key('open')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('lines-confirm-yes')));
    await tester.pumpAndSettle();
    expect(_Opener.result, isTrue);
  });

  group('stay picker', () {
    Duration? picked;

    Future<void> openPicker(WidgetTester tester, Duration current) async {
      picked = null;
      await _open(
          tester,
          (c) => showLinesSheet<void>(c,
              eyebrow: 'Stay · Bukchon',
              title: 'How long?',
              builder: (_) =>
                  StayPickerBody(current: current, onPick: (d) => picked = d)));
    }

    testWidgets('one tap on a time saves it and closes', (tester) async {
      await openPicker(tester, const Duration(minutes: 30));
      expect(find.text('HOW LONG?'), findsOneWidget);
      expect(find.text('2 H'), findsOneWidget);
      await tester.tap(find.byKey(const Key('stay-preset-120')));
      await tester.pumpAndSettle();
      expect(picked, const Duration(hours: 2));
      expect(find.text('HOW LONG?'), findsNothing);
    });

    testWidgets('a typed time in minutes or hours', (tester) async {
      await openPicker(tester, const Duration(minutes: 45));
      // Not one of the six: the current time is said beside "PICK ONE".
      expect(find.text('Now 45 min'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('stay-custom-field')), '90');
      await tester.pump();
      expect(find.text('SET 1 H 30'), findsOneWidget);
      await tester.tap(find.byKey(const Key('stay-unit-true')));
      await tester.pump();
      // 90 hours is more than a day: nothing to set.
      expect(find.text('SET'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('stay-custom-field')), '5');
      await tester.pump();
      await tester.tap(find.byKey(const Key('stay-custom-set')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(picked, const Duration(hours: 5));
    });
  });

  test('stay labels', () {
    expect(stayLabel(const Duration(minutes: 15)), '15 MIN');
    expect(stayLabel(const Duration(hours: 1)), '1 H');
    expect(stayLabel(const Duration(minutes: 95)), '1 H 35');
  });
}
