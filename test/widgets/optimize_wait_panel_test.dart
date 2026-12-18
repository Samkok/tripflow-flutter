import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyza/core/theme.dart';
import 'package:voyza/providers/optimize_progress_provider.dart';
import 'package:voyza/widgets/optimize_wait_panel.dart';

final _day = DateTime(2027, 4, 17);

Future<ProviderContainer> _pump(WidgetTester tester,
    {bool compact = false}) async {
  final container = ProviderContainer();
  addTearDown(container.dispose);
  await tester.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      theme: AppTheme.lightTheme,
      home: Scaffold(
        body: Padding(
          padding: const EdgeInsets.all(20),
          child: OptimizeWaitPanel(
            day: _day,
            dayLabel: 'Day 3',
            color: Colors.green,
            compact: compact,
            fallback: const Text('OPTIMIZING…'),
          ),
        ),
      ),
    ),
  ));
  return container;
}

void main() {
  group('the step lines', () {
    test('say what each step found once done', () {
      final run = OptimizeProgress(
          day: _day,
          startedAt: DateTime.now(),
          done: 1,
          stops: 6,
          startLabel: 'your stay');
      expect(run.lineFor(OptimizeStep.read),
          '6 stops read, starting from your stay');
      expect(run.current, OptimizeStep.group);
      expect(run.lineFor(OptimizeStep.group),
          'Grouping places that sit close together…',
          reason: 'the running step ends in …');
      expect(run.lineFor(OptimizeStep.route),
          'Finding the shortest way between them');
    });

    test('one stop, no start, nothing read yet', () {
      final at = DateTime.now();
      expect(
          OptimizeProgress(day: _day, startedAt: at, done: 1, stops: 1)
              .lineFor(OptimizeStep.read),
          '1 stop read');
      expect(
          OptimizeProgress(day: _day, startedAt: at).lineFor(OptimizeStep.read),
          'Reading the day’s stops…');
      expect(
          OptimizeProgress(day: _day, startedAt: at, done: 4).current, isNull);
    });
  });

  testWidgets('a wait shorter than a blink keeps the button (board UX-7a)',
      (tester) async {
    final c = await _pump(tester);
    expect(find.text('OPTIMIZING…'), findsOneWidget, reason: 'nothing runs');

    c.read(optimizeProgressProvider.notifier).state =
        OptimizeProgress(day: _day, startedAt: DateTime.now());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1000));
    expect(find.text('OPTIMIZING…'), findsOneWidget);
    expect(find.byKey(const ValueKey('optimize-wait-panel')), findsNothing);

    // Done inside the blink: the panel never shows.
    c.read(optimizeProgressProvider.notifier).state = null;
    await tester.pump(const Duration(seconds: 1));
    expect(find.byKey(const ValueKey('optimize-wait-panel')), findsNothing);
  });

  testWidgets('past the blink: the real steps, ticked off (board UX-7b)',
      (tester) async {
    final c = await _pump(tester);
    final n = c.read(optimizeProgressProvider.notifier);
    n.state = OptimizeProgress(day: _day, startedAt: DateTime.now());
    await tester.pump(); // the frame that sees the run starts the timer
    expect(find.byKey(const ValueKey('optimize-wait-panel')), findsNothing);
    await tester.pump(const Duration(milliseconds: 1600));
    expect(find.byKey(const ValueKey('optimize-wait-panel')), findsOneWidget);
    expect(find.text('Putting Day 3 in order'), findsOneWidget);
    expect(find.text('1 OF 4'), findsOneWidget);
    expect(find.text('Reading the day’s stops…'), findsOneWidget);

    n.state = n.state!.copyWith(done: 2, stops: 6, startLabel: 'your stay');
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('3 OF 4'), findsOneWidget);
    expect(find.text('6 stops read, starting from your stay'), findsOneWidget);
    expect(find.text('Finding the shortest way between them…'), findsOneWidget);
    expect(find.byIcon(Icons.check_rounded), findsNWidgets(2));
    expect(
        tester
            .widget<LinearProgressIndicator>(
                find.byType(LinearProgressIndicator))
            .value,
        0.5);

    n.state = null;
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('OPTIMIZING…'), findsOneWidget, reason: 'the run ended');
  });

  testWidgets('another day being optimized leaves this one alone',
      (tester) async {
    final c = await _pump(tester);
    c.read(optimizeProgressProvider.notifier).state = OptimizeProgress(
        day: _day.add(const Duration(days: 1)),
        startedAt: DateTime.now().subtract(const Duration(seconds: 5)));
    await tester.pump(const Duration(seconds: 2));
    expect(find.byKey(const ValueKey('optimize-wait-panel')), findsNothing);
  });

  testWidgets('folded sheet: one row with the step running now',
      (tester) async {
    final c = await _pump(tester, compact: true);
    c.read(optimizeProgressProvider.notifier).state = OptimizeProgress(
        day: _day,
        startedAt: DateTime.now().subtract(const Duration(seconds: 3)),
        done: 2);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const ValueKey('optimize-wait-row')), findsOneWidget);
    expect(
        tester.getSize(find.byKey(const ValueKey('optimize-wait-row'))).height,
        48,
        reason: 'the buttons\' own height: the folded sheet keeps its size');
    expect(find.text('Finding the shortest way between them…'), findsOneWidget);
  });
}
