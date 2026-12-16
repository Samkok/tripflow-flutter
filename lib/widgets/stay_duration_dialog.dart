import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:voyza/models/location_model.dart';
import 'package:voyza/providers/trip_provider.dart';

import '../core/haptics.dart';
import '../core/lines.dart';
import 'lines_kit.dart';

/// The stay picker, shared by a stop's line and the place sheet's Stay row:
/// a Lines sheet with six times (one tap saves, like the hold strip) and a
/// field to type any other. Writes through
/// [TripNotifier.updateLocationStayDuration].
void showStayDurationDialog(
    BuildContext context, WidgetRef ref, LocationModel location) {
  showLinesSheet<void>(
    context,
    eyebrow: 'Stay · ${location.name}',
    title: 'How long?',
    builder: (_) => StayPickerBody(
      current: location.stayDuration,
      onPick: (d) => ref
          .read(tripProvider.notifier)
          .updateLocationStayDuration(location.id, d),
    ),
  );
}

/// "15 MIN", "1 H", "1 H 30".
String stayLabel(Duration d) {
  final h = d.inHours, m = d.inMinutes % 60;
  if (h == 0) return '$m MIN';
  if (m == 0) return '$h H';
  return '$h H ${m.toString().padLeft(2, '0')}';
}

/// The picker's content; [onPick] runs once with the chosen time, then
/// the sheet closes.
class StayPickerBody extends StatefulWidget {
  const StayPickerBody(
      {super.key, required this.current, required this.onPick});

  final Duration current;
  final ValueChanged<Duration> onPick;

  static const presets = [
    Duration(minutes: 15),
    Duration(minutes: 30),
    Duration(hours: 1),
    Duration(hours: 2),
    Duration(hours: 3),
    Duration(hours: 4),
  ];

  @override
  State<StayPickerBody> createState() => _StayPickerBodyState();
}

class _StayPickerBodyState extends State<StayPickerBody> {
  final _controller = TextEditingController();
  var _hours = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// The typed time, or null while empty, zero or over a day.
  Duration? get _typed {
    final raw = int.tryParse(_controller.text.trim());
    if (raw == null || raw <= 0) return null;
    final d = _hours ? Duration(hours: raw) : Duration(minutes: raw);
    return d > const Duration(hours: 24) ? null : d;
  }

  void _pick(Duration d) {
    AppHaptics.tick();
    widget.onPick(d);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    Widget tile(Duration d) {
      final on = d == widget.current;
      return Semantics(
        selected: on,
        button: true,
        child: Material(
          color: on ? p.action : p.surface,
          shape: RoundedRectangleBorder(
            side: BorderSide(color: on ? p.action : p.ink, width: 1.5),
            borderRadius: BorderRadius.circular(4),
          ),
          child: InkWell(
            key: Key('stay-preset-${d.inMinutes}'),
            borderRadius: BorderRadius.circular(4),
            onTap: () => _pick(d),
            child: SizedBox(
              height: 52,
              child: Center(
                child: Text(stayLabel(d),
                    style: LinesType.button(on ? p.onAction : p.ink, size: 18)),
              ),
            ),
          ),
        ),
      );
    }

    const presets = StayPickerBody.presets;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LinesSectionLabel('Pick one',
            trailing: presets.contains(widget.current)
                ? null
                : 'Now ${stayLabel(widget.current).toLowerCase()}'),
        const SizedBox(height: 10),
        for (var row = 0; row < 2; row++) ...[
          if (row > 0) const SizedBox(height: 10),
          Row(
            children: [
              for (var i = 0; i < 3; i++) ...[
                if (i > 0) const SizedBox(width: 10),
                Expanded(child: tile(presets[row * 3 + i])),
              ],
            ],
          ),
        ],
        const SizedBox(height: 20),
        Divider(height: 1, thickness: 1, color: p.rule),
        const SizedBox(height: 16),
        const LinesSectionLabel('Or type it'),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: TextField(
                key: const Key('stay-custom-field'),
                controller: _controller,
                cursorOpacityAnimates: false,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                style: LinesType.body(p.ink, size: 18),
                decoration: const InputDecoration(
                  hintText: 'e.g. 45',
                  contentPadding:
                      EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                ),
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) {
                  final d = _typed;
                  if (d != null) _pick(d);
                },
              ),
            ),
            const SizedBox(width: 10),
            SizedBox(
              width: 128,
              child: LinesSegmented<bool>(
                keyPrefix: 'stay-unit',
                values: const [false, true],
                labels: const ['MIN', 'H'],
                selected: _hours,
                height: 48,
                onChanged: (v) => setState(() => _hours = v),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        LinesButton(
          key: const Key('stay-custom-set'),
          label: _typed == null ? 'Set' : 'Set ${stayLabel(_typed!)}',
          onPressed: _typed == null ? null : () => _pick(_typed!),
        ),
      ],
    );
  }
}
