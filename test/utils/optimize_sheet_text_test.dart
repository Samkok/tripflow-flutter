import 'package:flutter_test/flutter_test.dart';
import 'package:voyza/models/stop_hold.dart';
import 'package:voyza/utils/optimize_sheet_text.dart';

String _clock(int m) => '${m ~/ 60}:${(m % 60).toString().padLeft(2, '0')}';

void main() {
  test('the START line says what the start is and when the day leaves', () {
    expect(
        optimizeStartLine(
            isStay: true, isCurrentLocation: false, leaveAt: '1:00 PM'),
        'Your stay · leave at 1:00 PM');
    expect(
        optimizeStartLine(
            isStay: false, isCurrentLocation: true, leaveAt: '9:00 AM'),
        'Where you are · leave at 9:00 AM');
    expect(
        optimizeStartLine(
            isStay: false, isCurrentLocation: false, leaveAt: '9:00 AM'),
        'A stop on this day · leave at 9:00 AM');
    expect(
        optimizeStartLine(
            isStay: false,
            isCurrentLocation: false,
            isDone: true,
            leaveAt: '9:00 AM'),
        'Done, as a starting point only · leave at 9:00 AM');
  });

  group('the END box', () {
    test('a day that starts and ends at the stay', () {
      final t = optimizeEndText(
          roundTrip: true, startIsStay: true, stayName: 'Hotel Granvia');
      expect(t.title, 'Same as start');
      expect(t.line, 'Back to your stay');
    });

    test('a round trip that starts elsewhere', () {
      final t = optimizeEndText(
          roundTrip: true, startIsStay: false, stayName: 'Hotel Granvia');
      expect(t.title, 'Back to your stay');
      expect(t.line, 'Hotel Granvia');
    });

    test('a picked last stop', () {
      expect(
          optimizeEndText(
                  roundTrip: true, startIsStay: true, lastStopName: 'Nishiki')
              .line,
          'Last stop, then back to your stay');
      final t = optimizeEndText(
          roundTrip: false, startIsStay: false, lastStopName: 'Nishiki');
      expect(t.title, 'Nishiki');
      expect(t.line, 'The last stop');
    });

    test('no stay and no pick: wherever the route ends', () {
      final t = optimizeEndText(roundTrip: false, startIsStay: false);
      expect(t.title, 'Where the route ends');
      expect(t.line, 'The stop farthest from your start');
    });
  });

  test('the held note', () {
    expect(optimizeHoldNote(const [], _clock), isNull);
    expect(optimizeHoldNote([('Pontochō', const StopHold.at(18 * 60))], _clock),
        'Pontochō is held at 18:00. The route fits around it.');
    expect(optimizeHoldNote([('Gion', const StopHold.first())], _clock),
        'Gion is held first. The route fits around it.');
    expect(
        optimizeHoldNote([
          ('Gion', const StopHold.first()),
          ('Nishiki', const StopHold.last()),
        ], _clock),
        '2 stops are held. The route fits around them.');
  });
}
