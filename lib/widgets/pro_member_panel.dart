import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../core/lines.dart';
import '../providers/subscription_provider.dart';
import '../utils/pro_status_copy.dart';

/// What a member sees on the Pro screen (the paywall opened by someone
/// who already has Pro, from the You tab's Pro row or the trial banner):
/// the plan they are on, when it renews or ends, and for a trial what
/// happens at the end. It replaces the separate Subscription page, so Pro
/// is one tap away for everyone (Sam, 2026-12-16). Managing the plan and
/// Restore sit in the screen's bottom box.
class ProMemberPanel extends ConsumerWidget {
  const ProMemberPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = LinesPalette.of(context);
    final status = ref.watch(proStatusProvider);
    final now = DateTime.now();
    String format(DateTime d) => DateFormat('d MMM yyyy').format(d);
    final trial = status.tier == ProTier.trial;
    final line = status.isLifetime
        ? 'Paid once. Nothing renews.'
        : describeProRow(status, now: now, formatDate: format).subtitle;
    final progress = trial ? trialProgress(status, now: now) : null;
    final kind = trial
        ? 'Free trial'
        : status.isLifetime
            ? 'Pay once'
            : 'Your plan';
    final name = status.isLifetime ? 'Lifetime' : planNameFor(status.productId);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('YOUR PLAN', style: LinesType.heading(p.ink, size: 20)),
        const SizedBox(height: 10),
        Container(
          key: const ValueKey('pro-member-plan'),
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
          decoration: BoxDecoration(
            color:
                Color.alphaBlend(p.action.withValues(alpha: 0.05), p.surface),
            border: Border.all(color: p.action, width: 3),
            borderRadius: BorderRadius.circular(4),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(kind.toUpperCase(),
                  style: LinesType.eyebrow(p.actionText, size: 11)),
              const SizedBox(height: 2),
              Text(name.toUpperCase(),
                  style: LinesType.heading(p.ink, size: 22)),
              const SizedBox(height: 2),
              Text(line,
                  key: const ValueKey('pro-member-line'),
                  style: LinesType.body(p.ink, size: 15)),
              if (progress != null) ...[
                const SizedBox(height: 10),
                ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: LinearProgressIndicator(
                    value: progress,
                    minHeight: 4,
                    color: p.action,
                    backgroundColor: p.rule,
                  ),
                ),
              ],
              if (trial) ...[
                const SizedBox(height: 10),
                Text(
                  trialEndsSentence(status, now: now, formatDate: format),
                  style: LinesType.body(p.quiet, size: 13)
                      .copyWith(height: 18 / 13),
                ),
              ],
            ],
          ),
        ),
        if (!status.isLifetime) ...[
          const SizedBox(height: 10),
          Text(
            'Change or cancel it any time in your store settings. Your '
            'trips stay either way.',
            style: LinesType.body(p.quiet, size: 13).copyWith(height: 18 / 13),
          ),
        ],
      ],
    );
  }
}
