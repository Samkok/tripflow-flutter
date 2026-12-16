import 'package:flutter_test/flutter_test.dart';
import 'package:voyza/services/timing_fixes.dart';
import 'package:voyza/services/timing_simulation.dart';
import 'package:voyza/utils/optimize_result_text.dart';

String _clock(DateTime t) => '${t.hour}:${t.minute.toString().padLeft(2, '0')}';

StopTiming _stop(TimingWarning w,
        {DateTime? arrival, Duration stay = const Duration(hours: 1)}) =>
    StopTiming(
      locationId: 'a',
      arrival: arrival ?? DateTime(2027, 3, 9, 16),
      departure: (arrival ?? DateTime(2027, 3, 9, 16)).add(stay),
      warnings: [w],
    );

void main() {
  test('travel times beside the bars and on the badge', () {
    expect(resultDuration(const Duration(minutes: 41)), '41 min');
    expect(resultDuration(const Duration(minutes: 61)), '1 h 01');
    expect(resultDuration(const Duration(minutes: 101)), '1 h 41');
    expect(resultDuration(const Duration(hours: 2)), '2 h');
    expect(savedBadge(const Duration(minutes: 40)), '40 MIN SAVED');
    expect(savedBadge(const Duration(minutes: 65)), '1 H 05 SAVED');
  });

  test('the start fix says how far it moves the start', () {
    final one = DateTime(2027, 3, 9, 13);
    expect(startShiftLabel(one, DateTime(2027, 3, 9, 12)), 'START 1 H EARLIER');
    expect(startShiftLabel(one, DateTime(2027, 3, 9, 12, 45)),
        'START 15 MIN EARLIER');
    expect(startShiftLabel(one, DateTime(2027, 3, 9, 14, 30)),
        'START 1 H 30 MIN LATER');
    expect(moveLabel(4), 'MOVE TO DAY 4');
    expect(moveLabel(null), 'MOVE TO NEXT DAY');
  });

  group('a timing problem in two lines', () {
    test('closed on arrival: when it closes, when you would arrive', () {
      final t = timingProblemText(
        name: 'Tōfuku-ji',
        stop: _stop(const TimingWarning(
            kind: WarningKind.closedOnArrival,
            message: 'Closed on arrival',
            overrun: Duration(minutes: 30))),
        start: '13:00',
        clock: _clock,
      );
      expect(t.title, 'Tōfuku-ji closes 15:30');
      expect(t.line, 'With a 13:00 start you would arrive at 16:00.');
    });

    test('a stay past closing', () {
      final t = timingProblemText(
        name: 'Nishiki',
        stop: _stop(const TimingWarning(
            kind: WarningKind.willOverrunClose,
            message: 'Stay overruns closing by 20 min',
            overrun: Duration(minutes: 20))),
        start: '9:00',
        clock: _clock,
      );
      expect(t.title, 'Nishiki closes 16:40');
      expect(t.line,
          'With a 9:00 start you would arrive at 16:00 and stay past closing.');
    });

    test('a held stop reached late, a place not open yet, a closed day', () {
      expect(
          timingProblemText(
            name: 'Pontochō',
            stop: _stop(const TimingWarning(
                kind: WarningKind.missesSetTime,
                message: 'Late',
                overrun: Duration(minutes: 15))),
            start: '9:00',
            clock: _clock,
          ).title,
          'Pontochō is held at 15:45');
      expect(
          timingProblemText(
            name: 'Gion',
            stop: _stop(const TimingWarning(
                kind: WarningKind.notOpenYet,
                message: 'Not open yet',
                wait: Duration(minutes: 50))),
            start: '9:00',
            clock: _clock,
          ).title,
          'Gion opens at 16:50');
      final closed = timingProblemText(
        name: 'Kinkaku-ji',
        stop: _stop(const TimingWarning(
            kind: WarningKind.closedAllDay, message: 'Closed on this day')),
        start: '9:00',
        clock: _clock,
      );
      expect(closed.title, 'Kinkaku-ji is closed that day');
      expect(closed.line, 'Move it to another day.');
    });
  });

  group('the fixes (shared with the timing sheet)', () {
    final start = DateTime(2027, 3, 9, 13);

    test('a stay past closing starts the day that much earlier', () {
      final s = _stop(const TimingWarning(
          kind: WarningKind.willOverrunClose,
          message: '',
          overrun: Duration(hours: 1)));
      expect(startThatFixes(s, currentStart: start, isFirstStop: false),
          DateTime(2027, 3, 9, 12));
    });

    test('closed on arrival adds a 45-minute visit to the gap', () {
      final s = _stop(const TimingWarning(
          kind: WarningKind.closedOnArrival,
          message: '',
          overrun: Duration(minutes: 15)));
      expect(startThatFixes(s, currentStart: start, isFirstStop: false),
          DateTime(2027, 3, 9, 12));
    });

    test('only the first stop is fixed by starting later', () {
      final s = _stop(const TimingWarning(
          kind: WarningKind.notOpenYet,
          message: '',
          wait: Duration(minutes: 30)));
      expect(startThatFixes(s, currentStart: start, isFirstStop: true),
          DateTime(2027, 3, 9, 13, 30));
      expect(
          startThatFixes(s, currentStart: start, isFirstStop: false), isNull);
      expect(isInfoOnlyTiming(s, isFirstStop: false), isTrue);
      expect(isInfoOnlyTiming(s, isFirstStop: true), isFalse);
    });

    test('no fix before 5 AM, and none for a day it is closed', () {
      final s = _stop(const TimingWarning(
          kind: WarningKind.willOverrunClose,
          message: '',
          overrun: Duration(hours: 10)));
      expect(
          startThatFixes(s, currentStart: start, isFirstStop: false), isNull);
      final closed = _stop(
          const TimingWarning(kind: WarningKind.closedAllDay, message: ''));
      expect(startThatFixes(closed, currentStart: start, isFirstStop: false),
          isNull);
    });
  });
}
