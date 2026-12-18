import 'package:flutter/material.dart';

import '../core/haptics.dart';
import '../core/lines.dart';
import '../utils/trip_times.dart';
import 'lines_kit.dart';

/// Asks for a time of day in the Lines look (replaces Material's clock
/// dial): a [LinesSheet] with an hour wheel, a minute wheel in
/// [minuteStep] steps and, on a 12-hour phone, an AM/PM wheel, all in one
/// outlined box with the picked row on a pale band. A tap on any row picks
/// it; the button under the wheels names the time it will set
/// ("SET 7:30 PM"). Returns null when closed.
Future<TimeOfDay?> showLinesTimePicker(
  BuildContext context, {
  required TimeOfDay initial,
  required String title,
  String? eyebrow,
  int minuteStep = 5,
}) {
  return showLinesSheet<TimeOfDay>(
    context,
    eyebrow: eyebrow,
    title: title,
    titleSize: 30,
    builder: (_) =>
        LinesTimePickerBody(initial: initial, minuteStep: minuteStep),
  );
}

/// The wheels and the SET button of [showLinesTimePicker]; pops its sheet
/// with the picked [TimeOfDay].
class LinesTimePickerBody extends StatefulWidget {
  const LinesTimePickerBody({
    super.key,
    required this.initial,
    this.minuteStep = 5,
  });

  final TimeOfDay initial;
  final int minuteStep;

  @override
  State<LinesTimePickerBody> createState() => _LinesTimePickerBodyState();
}

class _LinesTimePickerBodyState extends State<LinesTimePickerBody> {
  static const _rowHeight = 48.0;
  static const _rows = 5;

  late bool _h24;
  late List<int> _minutes;
  late int _hour; // index in the hour wheel: 0..23, or 0..11 (0 = 12)
  late int _minute; // index in [_minutes]
  late int _period; // 0 = AM, 1 = PM
  FixedExtentScrollController? _hourWheel;
  FixedExtentScrollController? _minuteWheel;
  FixedExtentScrollController? _periodWheel;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_hourWheel != null) return; // set up once, from the first context
    _h24 = MediaQuery.alwaysUse24HourFormatOf(context);
    final step = widget.minuteStep.clamp(1, 30);
    final m = widget.initial.minute;
    // A time set earlier off the step (7:03) keeps its own row.
    _minutes = {for (var i = 0; i < 60; i += step) i, m}.toList()..sort();
    _minute = _minutes.indexOf(m);
    _hour = _h24 ? widget.initial.hour : widget.initial.hour % 12;
    _period = widget.initial.hour >= 12 ? 1 : 0;
    _hourWheel = FixedExtentScrollController(initialItem: _hour);
    _minuteWheel = FixedExtentScrollController(initialItem: _minute);
    _periodWheel = FixedExtentScrollController(initialItem: _period);
  }

  @override
  void dispose() {
    _hourWheel?.dispose();
    _minuteWheel?.dispose();
    _periodWheel?.dispose();
    super.dispose();
  }

  int get _hourCount => _h24 ? 24 : 12;

  TimeOfDay get _picked => TimeOfDay(
        hour: _h24 ? _hour : _hour + (_period == 1 ? 12 : 0),
        minute: _minutes[_minute],
      );

  String _hourLabel(int i) =>
      _h24 ? i.toString().padLeft(2, '0') : (i == 0 ? '12' : '$i');

  String _minuteLabel(int i) => _minutes[i].toString().padLeft(2, '0');

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    final picked = _picked;
    final label = formatMinuteOfDay(context, picked.hour * 60 + picked.minute);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          height: _rowHeight * _rows + 4,
          decoration: BoxDecoration(
            color: p.surface,
            border: Border.all(color: p.ink, width: 2),
            borderRadius: BorderRadius.circular(4),
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            children: [
              // The picked row: a pale band edged in ink across the box.
              Center(
                child: Container(
                  height: _rowHeight,
                  decoration: BoxDecoration(
                    color: p.pale,
                    border: Border.symmetric(
                        horizontal: BorderSide(color: p.ink, width: 1.5)),
                  ),
                ),
              ),
              Row(
                children: [
                  Expanded(
                    child: _Wheel(
                      key: const Key('lines-time-hour'),
                      semanticsLabel: 'Hour',
                      controller: _hourWheel!,
                      count: _hourCount,
                      looping: true,
                      selected: _hour,
                      rowHeight: _rowHeight,
                      label: _hourLabel,
                      onChanged: (i) => setState(() => _hour = i),
                    ),
                  ),
                  Text(':', style: LinesType.title(p.ink, size: 34)),
                  Expanded(
                    child: _Wheel(
                      key: const Key('lines-time-minute'),
                      semanticsLabel: 'Minute',
                      controller: _minuteWheel!,
                      count: _minutes.length,
                      looping: true,
                      selected: _minute,
                      rowHeight: _rowHeight,
                      label: _minuteLabel,
                      onChanged: (i) => setState(() => _minute = i),
                    ),
                  ),
                  if (!_h24)
                    SizedBox(
                      width: 84,
                      child: _Wheel(
                        key: const Key('lines-time-period'),
                        semanticsLabel: 'AM or PM',
                        controller: _periodWheel!,
                        count: 2,
                        looping: false,
                        selected: _period,
                        rowHeight: _rowHeight,
                        label: (i) => i == 0 ? 'AM' : 'PM',
                        onChanged: (i) => setState(() => _period = i),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        LinesButton(
          key: const Key('lines-time-set'),
          label: 'Set $label',
          onPressed: () => Navigator.of(context).pop(_picked),
        ),
      ],
    );
  }
}

/// One wheel of the picker. Rows other than the picked one are quiet; a
/// tap on one scrolls it to the band. [looping] wheels go round (12 → 1,
/// 55 → 00). Reads as an adjustable control to screen readers.
class _Wheel extends StatelessWidget {
  const _Wheel({
    super.key,
    required this.semanticsLabel,
    required this.controller,
    required this.count,
    required this.looping,
    required this.selected,
    required this.rowHeight,
    required this.label,
    required this.onChanged,
  });

  final String semanticsLabel;
  final FixedExtentScrollController controller;
  final int count;
  final bool looping;
  final int selected;
  final double rowHeight;
  final String Function(int index) label;
  final ValueChanged<int> onChanged;

  void _go(int item) => controller.animateToItem(item,
      duration: const Duration(milliseconds: 220), curve: Curves.easeOut);

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    Widget row(int item) {
      final index = item % count;
      final on = index == selected;
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _go(item),
        child: Center(
          child: Text(
            label(index),
            style: LinesType.title(on ? p.ink : p.quiet, size: 34)
                .copyWith(height: 1),
          ),
        ),
      );
    }

    final current = controller.hasClients ? controller.selectedItem : selected;
    return Semantics(
      label: semanticsLabel,
      value: label(selected),
      increasedValue: label((selected + 1) % count),
      decreasedValue: label((selected - 1) % count),
      onIncrease:
          looping || selected < count - 1 ? () => _go(current + 1) : null,
      onDecrease: looping || selected > 0 ? () => _go(current - 1) : null,
      child: ExcludeSemantics(
        child: ListWheelScrollView.useDelegate(
          controller: controller,
          itemExtent: rowHeight,
          diameterRatio: 3.2,
          perspective: 0.002,
          physics: const FixedExtentScrollPhysics(),
          onSelectedItemChanged: (item) {
            AppHaptics.tick();
            onChanged(item % count);
          },
          childDelegate: looping
              ? ListWheelChildBuilderDelegate(builder: (_, item) => row(item))
              : ListWheelChildBuilderDelegate(
                  childCount: count, builder: (_, item) => row(item)),
        ),
      ),
    );
  }
}
