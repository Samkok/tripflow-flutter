import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../core/lines.dart';
import '../providers/subscription_provider.dart';
import '../screens/paywall_screen.dart';
import '../services/analytics_service.dart';
import '../utils/pro_status_copy.dart';

/// The You tab's one subscription surface, a cyan-edged row (Lines board
/// "B · You"). Free: what Pro adds. Trial: when it ends. Pro: when it
/// renews, expires, or that it is for life.
/// Every tier opens the Pro screen in one tap: the plans for a free user,
/// the plan and how to manage it for a member (the separate Subscription
/// page is gone). The state is refreshed on the way back.
class ProStatusRow extends ConsumerWidget {
  const ProStatusRow({super.key});

  Future<void> _open(BuildContext context, WidgetRef ref) async {
    if (ref.read(proStatusProvider).tier == ProTier.free) {
      AnalyticsService.instance.paywallViewed('pro_row');
    }
    await showPaywall(context, trigger: PaywallTrigger.proRow);
    if (context.mounted) {
      await ref.read(subscriptionProvider.notifier).refresh();
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(proStatusProvider);
    final row = describeProRow(
      status,
      now: DateTime.now(),
      formatDate: DateFormat('d MMM yyyy').format,
    );
    final p = LinesPalette.of(context);
    final free = status.tier == ProTier.free;
    return Semantics(
      button: true,
      child: Material(
        color: p.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(6),
          side: BorderSide(color: p.accent, width: 2),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: Key(free ? 'pro-status-upgrade' : 'pro-status-row'),
          onTap: () => _open(context, ref),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
            child: Row(
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: p.accent,
                    borderRadius: BorderRadius.circular(3),
                  ),
                  child: Text(status.tier == ProTier.trial ? 'TRIAL' : 'PRO',
                      style: LinesType.heading(p.onAccent, size: 14)),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(row.title.toUpperCase(),
                          style: LinesType.heading(p.ink, size: 19)),
                      const SizedBox(height: 2),
                      Text(row.subtitle,
                          style: LinesType.body(p.quiet, size: 13)),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right_rounded, color: p.quiet),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
