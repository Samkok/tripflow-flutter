import 'package:flutter/material.dart';

import '../core/haptics.dart';
import '../core/lines.dart';

/// One row of a [showLinesActions] sheet.
class LinesAction<T> {
  const LinesAction(
    this.value, {
    required this.icon,
    required this.label,
    this.subtitle,
    this.destructive = false,
  });

  final T value;
  final IconData icon;
  final String label;
  final String? subtitle;

  /// Drawn in the error colour (Delete, Leave trip).
  final bool destructive;
}

/// A bottom sheet of actions in the Lines look: an optional eyebrow and
/// title, then one row per action. Returns the chosen action's value, or
/// null when dismissed. Row keys are `lines-action-<value>`.
Future<T?> showLinesActions<T>(
  BuildContext context, {
  String? eyebrow,
  String? title,
  required List<LinesAction<T>> actions,
}) {
  AppHaptics.tick();
  return showModalBottomSheet<T>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    backgroundColor: LinesPalette.of(context).surface,
    shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
    builder: (_) =>
        _LinesActionSheet<T>(eyebrow: eyebrow, title: title, actions: actions),
  );
}

class _LinesActionSheet<T> extends StatelessWidget {
  const _LinesActionSheet({this.eyebrow, this.title, required this.actions});

  final String? eyebrow;
  final String? title;
  final List<LinesAction<T>> actions;

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    Widget row(LinesAction<T> a) {
      final color = a.destructive ? p.error : p.ink;
      return InkWell(
        key: Key('lines-action-${a.value}'),
        onTap: () => Navigator.of(context).pop(a.value),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          child: Row(
            children: [
              Icon(a.icon, size: 22, color: color),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(a.label,
                        style: LinesType.body(color,
                            size: 16, weight: FontWeight.w600)),
                    if (a.subtitle != null)
                      Text(a.subtitle!,
                          style: LinesType.body(p.quiet, size: 13)),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                margin: const EdgeInsets.only(top: 10),
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                    color: p.rule, borderRadius: BorderRadius.circular(2)),
              ),
            ),
            if (eyebrow != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 2),
                child: Text(eyebrow!, style: LinesType.eyebrow(p.quiet)),
              ),
            if (title != null)
              Padding(
                padding:
                    EdgeInsets.fromLTRB(20, eyebrow == null ? 16 : 0, 20, 4),
                child: Text(title!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: LinesType.heading(p.ink)),
              ),
            const SizedBox(height: 6),
            for (final a in actions) row(a),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}
