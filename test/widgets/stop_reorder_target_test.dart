import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyza/widgets/stop_reorder_target.dart';

void main() {
  Future<void> pumpList(WidgetTester tester, List<String> moves,
      {bool enabled = true, List<String>? taps}) async {
    const ids = ['a', 'b', 'c'];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Column(
          children: [
            for (var i = 0; i < ids.length; i++)
              StopReorderTarget<String>(
                index: i,
                indexOf: ids.indexOf,
                onMove: (d, {required after}) =>
                    moves.add('$d ${after ? 'after' : 'before'} ${ids[i]}'),
                child: StopLongPressDrag<String>(
                  data: ids[i],
                  label: ids[i],
                  enabled: enabled,
                  child: InkWell(
                    onTap: () => taps?.add(ids[i]),
                    child: SizedBox(
                      height: 80,
                      child: Center(child: Text('stop ${ids[i]}')),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    ));
  }

  /// Hold [from] past the long-press delay, carry it onto [onto], drop.
  Future<List<String>> dragAndDrop(
      WidgetTester tester, String from, String onto,
      {bool enabled = true}) async {
    final moves = <String>[];
    await pumpList(tester, moves, enabled: enabled);
    final target = tester.getCenter(find.text('stop $onto'));
    final gesture =
        await tester.startGesture(tester.getCenter(find.text('stop $from')));
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
    await gesture.moveBy(const Offset(0, 20));
    await tester.pump();
    await gesture.moveTo(target);
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    return moves;
  }

  testWidgets('dragged down, a stop goes after the one it lands on',
      (tester) async {
    expect(await dragAndDrop(tester, 'a', 'c'), ['a after c']);
  });

  testWidgets('dragged up, it goes before', (tester) async {
    expect(await dragAndDrop(tester, 'c', 'a'), ['c before a']);
  });

  testWidgets('dropped back on itself, nothing moves', (tester) async {
    expect(await dragAndDrop(tester, 'b', 'b'), isEmpty);
  });

  testWidgets('switched off, holding a stop carries nothing', (tester) async {
    expect(await dragAndDrop(tester, 'a', 'c', enabled: false), isEmpty);
  });

  testWidgets('a quick tap still reaches the row', (tester) async {
    final taps = <String>[];
    await pumpList(tester, <String>[], taps: taps);
    await tester.tap(find.text('stop b'));
    await tester.pumpAndSettle();
    expect(taps, ['b']);
  });

  testWidgets('a swipe without the hold carries nothing', (tester) async {
    final moves = <String>[];
    await pumpList(tester, moves);
    final gesture =
        await tester.startGesture(tester.getCenter(find.text('stop a')));
    await gesture.moveTo(tester.getCenter(find.text('stop c')));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(moves, isEmpty);
  });

  test('a carried stop scrolls the list only near its ends', () {
    // A list from y 100 to y 900; hot zones of 130 at each end.
    double step(double y) => dragScrollStep(y, top: 100, bottom: 900);
    expect(step(500), 0, reason: 'the middle stays still');
    expect(step(230), 0, reason: 'just outside the top zone');
    expect(step(165), closeTo(-8, 0.01), reason: 'half way in: half speed');
    expect(step(100), -16, reason: 'at the top edge: full speed up');
    expect(step(40), -16, reason: 'above the list: no faster');
    expect(step(835), closeTo(8, 0.01));
    expect(step(900), 16, reason: 'at the bottom edge: full speed down');
  });
}
