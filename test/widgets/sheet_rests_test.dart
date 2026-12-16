import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyza/widgets/trip_bottom_sheet.dart';

void main() {
  const rests = [0.2, 0.4, 0.85];

  group('restAfterDrag', () {
    test('a slow release goes to the nearest rest', () {
      expect(TripBottomSheet.restAfterDrag(0.25, 0, rests), 0.2);
      expect(TripBottomSheet.restAfterDrag(0.33, 100, rests), 0.4);
      expect(TripBottomSheet.restAfterDrag(0.7, -50, rests), 0.85);
    });

    test('a flick down goes one rest lower, never below the lowest', () {
      expect(TripBottomSheet.restAfterDrag(0.4, 900, rests), 0.2);
      expect(TripBottomSheet.restAfterDrag(0.85, 900, rests), 0.4);
      expect(TripBottomSheet.restAfterDrag(0.2, 900, rests), 0.2);
    });

    test('a flick up goes one rest higher, never above the top', () {
      expect(TripBottomSheet.restAfterDrag(0.2, -900, rests), 0.4);
      expect(TripBottomSheet.restAfterDrag(0.4, -900, rests), 0.85);
      expect(TripBottomSheet.restAfterDrag(0.85, -900, rests), 0.85);
    });
  });

  testWidgets('the lowest rest shows the title bar, the strip shows more',
      (tester) async {
    late double peek, collapsed;
    await tester.pumpWidget(MediaQuery(
      data: const MediaQueryData(
        size: Size(390, 844),
        padding: EdgeInsets.only(bottom: 84),
      ),
      child: Builder(builder: (context) {
        peek = TripBottomSheet.peekSizeFor(context);
        collapsed = TripBottomSheet.collapsedSizeFor(context);
        return const SizedBox();
      }),
    ));
    expect(collapsed * 844,
        closeTo(TripBottomSheet.collapsedVisibleHeight + 84, 0.01));
    expect(peek * 844, closeTo(TripBottomSheet.peekVisibleHeight + 84, 0.01));
    expect(peek, lessThan(collapsed));
  });
}
