import 'package:flutter/material.dart';

import '../core/haptics.dart';
import '../core/lines.dart';
import 'lines_kit.dart';

/// One row of a [showLinesActions] sheet.
class LinesAction<T> {
  const LinesAction(
    this.value, {
    required this.icon,
    required this.label,
    this.subtitle,
    this.destructive = false,
    this.enabled = true,
  });

  final T value;
  final IconData icon;
  final String label;
  final String? subtitle;

  /// Drawn in the error colour (Delete, Leave trip).
  final bool destructive;

  /// Shown greyed and not tappable when false (its [subtitle] says why).
  final bool enabled;
}

/// A bottom sheet of actions in the Lines look: the blue eyebrow and the
/// title in capitals (a [LinesSheet]), then one row per action in capitals
/// with a rule between rows. Returns the chosen action's value, or null
/// when dismissed. Row keys are `lines-action-<value>`.
Future<T?> showLinesActions<T>(
  BuildContext context, {
  String? eyebrow,
  String? title,
  required List<LinesAction<T>> actions,
}) {
  return showLinesSheet<T>(
    context,
    eyebrow: eyebrow,
    title: title ?? '',
    titleSize: 30,
    builder: (ctx) => LinesActionList<T>(actions: actions),
  );
}

/// The rows of a [showLinesActions] sheet; a tap pops the sheet with the
/// row's value.
class LinesActionList<T> extends StatelessWidget {
  const LinesActionList({super.key, required this.actions});

  final List<LinesAction<T>> actions;

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    Widget row(LinesAction<T> a) {
      final color = !a.enabled ? p.quiet : (a.destructive ? p.error : p.ink);
      return Semantics(
        button: true,
        enabled: a.enabled,
        child: InkWell(
          key: Key('lines-action-${a.value}'),
          onTap: a.enabled
              ? () {
                  AppHaptics.tick();
                  Navigator.of(context).pop(a.value);
                }
              : null,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Row(
                children: [
                  Icon(a.icon, size: 22, color: color),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(a.label.toUpperCase(),
                            style: LinesType.heading(color, size: 19)),
                        if (a.subtitle != null)
                          Text(a.subtitle!,
                              style: LinesType.body(p.quiet, size: 13)
                                  .copyWith(height: 18 / 13)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final rule = Divider(height: 1, thickness: 1, color: p.rule);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        rule,
        for (final a in actions) ...[row(a), rule],
      ],
    );
  }
}
