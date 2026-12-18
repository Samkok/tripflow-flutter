import 'package:flutter/material.dart';

import '../core/lines.dart';
import '../utils/paywall_copy.dart';

/// The paywall's sky header (board PW-3g): the PRO chip and the close
/// button, the headline ("PRO FOR THE WAY YOU TRAVEL", or what just
/// happened at the door, boards UX-2b and UX-2c) with an optional line
/// under it, and what Pro adds, one line per day colour.
class PaywallHeader extends StatelessWidget {
  const PaywallHeader({
    super.key,
    required this.onClose,
    this.chip = 'Pro',
    this.title = 'Pro for the way you travel',
    this.line,
  });

  final VoidCallback onClose;

  /// The small label over the title: "Pro", or "Trial" for a member in
  /// the free trial.
  final String chip;

  /// In sentence case; written in capitals.
  final String title;

  /// Under the headline: what Pro changes about what just happened.
  final String? line;

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    final top = MediaQuery.paddingOf(context).top;
    return Container(
      color: p.pale,
      padding: EdgeInsets.fromLTRB(20, top + 2, 6, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              PaywallChip(chip, fill: p.accent, text: p.onAccent),
              const Spacer(),
              IconButton(
                key: const ValueKey('paywall-close'),
                tooltip: 'Close',
                visualDensity: VisualDensity.compact,
                onPressed: onClose,
                icon: Icon(Icons.close_rounded, size: 24, color: p.ink),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(right: 14),
            child: Text(
              title.toUpperCase(),
              key: const ValueKey('paywall-title'),
              style: LinesType.title(p.ink, size: 34).copyWith(height: 0.95),
            ),
          ),
          if (line != null) ...[
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.only(right: 14),
              child: Text(
                line!,
                key: const ValueKey('paywall-line'),
                style:
                    LinesType.body(p.ink, size: 15).copyWith(height: 20 / 15),
              ),
            ),
          ],
          const SizedBox(height: 10),
          const PaywallPerks(),
        ],
      ),
    );
  }
}

/// What Pro adds, and only that: Optimize, closing warnings, sharing and
/// planning together are free for everyone, so they are not listed (an
/// App Store 2.3.1 risk, and untrue). Keep in step with
/// SubscriptionLimitService and the Terms (Subscriptions section).
class PaywallPerks extends StatelessWidget {
  const PaywallPerks({super.key});

  static const lines = [
    (Icons.place_rounded, 'As many places as a trip needs'),
    (
      Icons.calendar_view_day_rounded,
      'Every place sorted into days, in one tap'
    ),
    (Icons.group_rounded, 'Buddies add places without a limit'),
  ];

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < lines.length; i++)
          Padding(
            padding: EdgeInsets.only(top: i == 0 ? 0 : 6),
            child: Row(
              children: [
                Container(
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    color: p.day(i),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Icon(lines[i].$1, size: 15, color: p.onDay(p.day(i))),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    lines[i].$2,
                    style:
                        LinesType.body(p.ink, size: 15, weight: FontWeight.w500)
                            .copyWith(height: 20 / 15),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// A small filled label in capitals: "PRO", "BEST VALUE".
class PaywallChip extends StatelessWidget {
  const PaywallChip(this.label,
      {super.key, required this.fill, required this.text, this.size = 15});

  final String label;
  final Color fill;
  final Color text;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(3),
      ),
      child:
          Text(label.toUpperCase(), style: LinesType.eyebrow(text, size: size)),
    );
  }
}

/// One plan as a card: who it is for, its name, its lines, and the price
/// the store will bill (the biggest number on the card). The picked card
/// has a thick blue border, a pale fill and a filled radio.
class PaywallPlanCard extends StatelessWidget {
  const PaywallPlanCard({
    super.key,
    required this.copy,
    required this.price,
    required this.selected,
    required this.onTap,
  });

  final PlanCopy copy;
  final String price;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(4),
      side: selected
          ? BorderSide(color: p.action, width: 3)
          : BorderSide(color: p.rule, width: 2),
    );
    final fill = selected
        ? Color.alphaBlend(p.action.withValues(alpha: 0.05), p.surface)
        : p.surface;
    final badge = copy.badge;
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: fill,
        shape: shape,
        child: InkWell(
          customBorder: shape,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: _Radio(selected: selected),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        copy.kind.toUpperCase(),
                        style: TextStyle(
                          fontFamily: LinesType.text,
                          fontSize: 11,
                          height: 14 / 11,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.9,
                          color: p.actionText,
                        ),
                      ),
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              copy.name.toUpperCase(),
                              style: LinesType.heading(p.ink, size: 21)
                                  .copyWith(height: 23 / 21),
                            ),
                          ),
                          if (badge != null) ...[
                            const SizedBox(width: 8),
                            PaywallChip(badge,
                                fill: p.accent, text: p.onAccent, size: 13),
                          ],
                        ],
                      ),
                      for (final line in copy.lines)
                        Text(
                          line,
                          style: LinesType.body(p.quiet, size: 13)
                              .copyWith(height: 17 / 13),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        price,
                        style: LinesType.title(p.ink, size: 26),
                      ),
                      Text(
                        copy.per,
                        style: LinesType.body(p.quiet, size: 12)
                            .copyWith(height: 15 / 12),
                      ),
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
}

class _Radio extends StatelessWidget {
  const _Radio({required this.selected});

  final bool selected;

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    return Container(
      width: 22,
      height: 22,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: selected ? p.action : p.quiet.withValues(alpha: 0.7),
          width: 2,
        ),
      ),
      child: selected
          ? Container(
              width: 12,
              height: 12,
              decoration:
                  BoxDecoration(shape: BoxShape.circle, color: p.action),
            )
          : null,
    );
  }
}

/// The big blue button: its label follows the picked plan.
class PaywallButton extends StatelessWidget {
  const PaywallButton({
    super.key,
    required this.label,
    this.onPressed,
    this.tapKey = const ValueKey('paywall-buy'),
  });

  final String label;
  final VoidCallback? onPressed;

  /// The key on the tappable part (tests find the buy button by it).
  final Key tapKey;

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    final on = onPressed != null;
    final shape =
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(4));
    return Material(
      color: on ? p.action : p.rule,
      shape: shape,
      child: InkWell(
        key: tapKey,
        customBorder: shape,
        onTap: onPressed,
        child: SizedBox(
          height: 50,
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Text(
                label.toUpperCase(),
                textAlign: TextAlign.center,
                maxLines: 2,
                style: LinesType.button(on ? p.onAction : p.quiet, size: 20)
                    .copyWith(height: 1.0),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
