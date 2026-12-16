import 'package:flutter/material.dart';

import '../core/lines.dart';

/// A group heading on the You tab: "LOOK AND MAP", "ALERTS" (Lines board
/// "B · You").
class LinesSettingsGroup extends StatelessWidget {
  const LinesSettingsGroup(this.title, {super.key});

  final String title;

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 26, bottom: 2),
      child: Semantics(
        header: true,
        child: Text(title.toUpperCase(),
            style: LinesType.eyebrow(p.actionText, size: 13)),
      ),
    );
  }
}

/// One settings line: a small square in a day colour holding the icon, the
/// label with an optional second line, and on the right a value, a switch
/// or a chevron. A rule under it, no card.
class LinesSettingsRow extends StatelessWidget {
  const LinesSettingsRow({
    super.key,
    required this.icon,
    required this.tile,
    required this.label,
    this.sub,
    this.trailing,
    this.onTap,
    this.labelColor,
  });

  final IconData icon;

  /// The square's colour; the icon takes the colour that reads on it.
  final Color tile;
  final String label;
  final String? sub;

  /// A value, a switch or a segmented control. A chevron when null and the
  /// row can be tapped.
  final Widget? trailing;
  final VoidCallback? onTap;

  /// A red label for Delete account.
  final Color? labelColor;

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    // A switch row flips its switch from anywhere on the row, as a
    // SwitchListTile did.
    final t = trailing;
    final tap = onTap ??
        (t is Switch && t.onChanged != null
            ? () => t.onChanged!(!t.value)
            : null);
    final right = trailing ??
        (onTap == null
            ? null
            : Icon(Icons.chevron_right_rounded, color: p.quiet));
    return InkWell(
      onTap: tap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 60),
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: p.rule)),
        ),
        child: Row(
          children: [
            Container(
              width: 30,
              height: 30,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: tile,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Icon(icon, size: 18, color: p.onDay(tile)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(label,
                      style: LinesType.body(labelColor ?? p.ink,
                          size: 16, weight: FontWeight.w500)),
                  if (sub != null) ...[
                    const SizedBox(height: 1),
                    Text(sub!, style: LinesType.body(p.quiet, size: 13)),
                  ],
                ],
              ),
            ),
            if (right != null) ...[
              const SizedBox(width: 10),
              right,
            ],
          ],
        ),
      ),
    );
  }
}

/// "Allowed ›", "50 m ›": a row's current value and a chevron.
class LinesSettingsValue extends StatelessWidget {
  const LinesSettingsValue(this.value, {super.key});

  final String value;

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(value, style: LinesType.body(p.quiet, size: 15)),
        const SizedBox(width: 2),
        Icon(Icons.chevron_right_rounded, color: p.quiet),
      ],
    );
  }
}
