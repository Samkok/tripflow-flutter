import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../core/haptics.dart';
import '../core/lines.dart';
import '../core/theme.dart';
import '../models/day_plan.dart';
import '../models/trip.dart';
import '../utils/trip_dates.dart';

/// One "Share" control with three doors (flow plan 4.3, "Plan together and
/// share"; build step 7). The sheets only say which door or action was
/// picked; the trip page carries it out, so the rules (an account, the
/// owner, a public trip) live in one place.
enum ShareDoor { planTogether, sendCopy, export }

/// "Share Kyoto": Plan together, Send a copy, Export. Null when closed.
/// [sendCopyNote] replaces the Send a copy line when that door is shut
/// (a member of a trip whose owner has not turned copies on).
Future<ShareDoor?> showShareTripSheet(
  BuildContext context, {
  required String tripName,
  String? sendCopyNote,
}) {
  AppHaptics.tick();
  return showModalBottomSheet<ShareDoor>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppTheme.sheetBarrierColor(context),
    builder: (_) =>
        ShareTripSheet(tripName: tripName, sendCopyNote: sendCopyNote),
  );
}

class ShareTripSheet extends StatelessWidget {
  const ShareTripSheet({super.key, required this.tripName, this.sendCopyNote});

  final String tripName;
  final String? sendCopyNote;

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    final name = tripName.trim();
    return LinesSheetFrame(
      children: [
        Text(
          name.isEmpty ? 'SHARE' : 'SHARE ${name.toUpperCase()}',
          key: const ValueKey('share-title'),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: LinesType.title(p.ink, size: 28),
        ),
        const SizedBox(height: 14),
        ShareDoorRow(
          key: const ValueKey('door-plan-together'),
          icon: Icons.people_alt_outlined,
          title: 'Plan together',
          line: 'Invite buddies. They see the same plan and can edit or '
              'just look.',
          onTap: () => Navigator.of(context).pop(ShareDoor.planTogether),
        ),
        const SizedBox(height: 10),
        ShareDoorRow(
          key: const ValueKey('door-send-copy'),
          icon: Icons.filter_none_rounded,
          title: 'Send a copy',
          line: sendCopyNote ??
              'A link, code or QR. They get their own copy to change.',
          onTap: sendCopyNote == null
              ? () => Navigator.of(context).pop(ShareDoor.sendCopy)
              : null,
        ),
        const SizedBox(height: 10),
        ShareDoorRow(
          key: const ValueKey('door-export'),
          icon: Icons.description_outlined,
          title: 'Export',
          line: 'PDF, spreadsheet or a route card for each day.',
          onTap: () => Navigator.of(context).pop(ShareDoor.export),
        ),
        const SizedBox(height: 16),
        LinesCloseButton(onPressed: () => Navigator.of(context).pop()),
      ],
    );
  }
}

/// What the Send a copy sheet asked for.
enum SendCopyAction { publish, sendLink, showQr, copyCode, stopCopies }

/// Send a copy: the trip's link, code and QR, and the one switch that
/// turns them on or off ("Publish" lives only here). [shareCode] is the
/// bare code while copies are on, null while they are off. Only the owner
/// ([isOwner]) can publish or stop copies.
Future<SendCopyAction?> showSendCopySheet(
  BuildContext context, {
  required String? shareCode,
  required bool isOwner,
}) {
  return showModalBottomSheet<SendCopyAction>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppTheme.sheetBarrierColor(context),
    builder: (_) => SendCopySheet(shareCode: shareCode, isOwner: isOwner),
  );
}

class SendCopySheet extends StatelessWidget {
  const SendCopySheet({
    super.key,
    required this.shareCode,
    required this.isOwner,
  });

  final String? shareCode;
  final bool isOwner;

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    final code = shareCode;
    void pick(SendCopyAction a) => Navigator.of(context).pop(a);
    return LinesSheetFrame(
      children: [
        Text('SEND A COPY',
            key: const ValueKey('send-copy-title'),
            style: LinesType.title(p.ink, size: 28)),
        const SizedBox(height: 6),
        Text(
          'They get their own copy of every day and place, to change as '
          'they like. Your trip stays as it is.',
          style: LinesType.body(p.quiet),
        ),
        const SizedBox(height: 14),
        if (code == null) ...[
          Container(
            key: const ValueKey('copies-off'),
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
            decoration: BoxDecoration(
              color: p.pale,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('COPIES ARE OFF', style: LinesType.eyebrow(p.ink)),
                const SizedBox(height: 4),
                Text(
                  isOwner
                      ? 'Publish to get a link, a code and a QR code that '
                          'anyone can copy this trip with. You can stop it '
                          'any time.'
                      : 'Only the trip owner can turn copies on.',
                  style: LinesType.body(p.quiet),
                ),
              ],
            ),
          ),
          if (isOwner) ...[
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                key: const ValueKey('copy-publish'),
                onPressed: () => pick(SendCopyAction.publish),
                icon: const Icon(Icons.public_rounded, size: 18),
                label: const Text('Publish'),
              ),
            ),
          ],
        ] else ...[
          ShareDoorRow(
            key: const ValueKey('copy-link'),
            icon: Icons.ios_share_rounded,
            title: 'Send the link',
            line: 'Opens their own copy in the app.',
            onTap: () => pick(SendCopyAction.sendLink),
          ),
          const SizedBox(height: 10),
          ShareDoorRow(
            key: const ValueKey('copy-qr'),
            icon: Icons.qr_code_2_rounded,
            title: 'Show the QR code',
            line: 'To scan from your phone, or send as a card.',
            onTap: () => pick(SendCopyAction.showQr),
          ),
          const SizedBox(height: 12),
          Semantics(
            button: true,
            label: 'Copy the code TRIP-$code',
            child: InkWell(
              key: const ValueKey('copy-code'),
              borderRadius: BorderRadius.circular(8),
              onTap: () => pick(SendCopyAction.copyCode),
              child: Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  color: p.pale,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('OR THE CODE',
                              style: LinesType.eyebrow(p.quiet)),
                          const SizedBox(height: 2),
                          Text('TRIP-$code',
                              style: LinesType.heading(p.ink, size: 22)),
                        ],
                      ),
                    ),
                    Icon(Icons.copy_rounded, size: 20, color: p.ink),
                    const SizedBox(width: 6),
                    Text('COPY', style: LinesType.button(p.ink, size: 14)),
                  ],
                ),
              ),
            ),
          ),
          if (isOwner) ...[
            const SizedBox(height: 6),
            Center(
              child: TextButton(
                key: const ValueKey('copy-stop'),
                onPressed: () => pick(SendCopyAction.stopCopies),
                child: const Text('Stop copies'),
              ),
            ),
          ],
        ],
        const SizedBox(height: 10),
        LinesCloseButton(onPressed: () => Navigator.of(context).pop()),
      ],
    );
  }
}

/// A day that has a route, offered for a route card.
class RouteCardDay {
  const RouteCardDay({required this.day, required this.label});

  /// Local midnight of the day.
  final DateTime day;

  /// "Day 2 · Sat 19 Dec".
  final String label;
}

/// What the Export sheet asked for: a PDF, a CSV, or a route card of
/// [day].
class ExportChoice {
  const ExportChoice._(this.kind, [this.day]);
  const ExportChoice.pdf() : this._(ExportKind.pdf);
  const ExportChoice.csv() : this._(ExportKind.csv);
  const ExportChoice.routeCard(DateTime day)
      : this._(ExportKind.routeCard, day);

  final ExportKind kind;
  final DateTime? day;
}

enum ExportKind { pdf, csv, routeCard }

/// The days of [trip] that have a route of two or more stops, in trip
/// order, labelled "Day 2 · Sat 19 Dec" ("Day 2" while the dates are not
/// set). Days outside the trip's dates are left out.
List<RouteCardDay> routeCardDaysFor(Trip trip, Iterable<DayPlan> plans) {
  final start = trip.startDate == null ? null : dayKey(trip.startDate!);
  final end = trip.endDate == null ? null : dayKey(trip.endDate!);
  final days = <RouteCardDay>[];
  for (final plan in plans) {
    if (!plan.routed || plan.stopOrder.length < 2) continue;
    final day = dayKey(plan.day);
    if (start != null && day.isBefore(start)) continue;
    if (end != null && day.isAfter(end)) continue;
    final n = start == null ? null : daySpanDays(start, day) + 1;
    final label = n == null
        ? DateFormat('EEE d MMM').format(day)
        : trip.datesTbd
            ? 'Day $n'
            : 'Day $n · ${DateFormat('EEE d MMM').format(day)}';
    days.add(RouteCardDay(day: day, label: label));
  }
  days.sort((a, b) => a.day.compareTo(b.day));
  return days;
}

/// Export: the itinerary as a PDF, the places as a spreadsheet, or a
/// day's route as a picture to post. [routedDays] are the days with a
/// route, in trip order; with none, the route card asks for one first.
Future<ExportChoice?> showExportTripSheet(
  BuildContext context, {
  required List<RouteCardDay> routedDays,
}) {
  return showModalBottomSheet<ExportChoice>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppTheme.sheetBarrierColor(context),
    builder: (_) => ExportTripSheet(routedDays: routedDays),
  );
}

class ExportTripSheet extends StatelessWidget {
  const ExportTripSheet({super.key, required this.routedDays});

  final List<RouteCardDay> routedDays;

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    void pick(ExportChoice c) => Navigator.of(context).pop(c);
    return LinesSheetFrame(
      children: [
        Text('EXPORT',
            key: const ValueKey('export-title'),
            style: LinesType.title(p.ink, size: 28)),
        const SizedBox(height: 14),
        ShareDoorRow(
          key: const ValueKey('export-pdf'),
          icon: Icons.picture_as_pdf_outlined,
          title: 'Itinerary PDF',
          line: 'Every day and place, to read offline or print.',
          onTap: () => pick(const ExportChoice.pdf()),
        ),
        const SizedBox(height: 10),
        ShareDoorRow(
          key: const ValueKey('export-csv'),
          icon: Icons.table_chart_outlined,
          title: 'Spreadsheet',
          line: 'Every place as a CSV file, day by day.',
          onTap: () => pick(const ExportChoice.csv()),
        ),
        const SizedBox(height: 10),
        ShareDoorRow(
          key: const ValueKey('export-route-card'),
          icon: Icons.route_rounded,
          title: 'Route card',
          line: routedDays.isEmpty
              ? 'A picture of a day\'s route to post. Optimize a day first.'
              : routedDays.length == 1
                  ? 'A picture of the route on ${routedDays.single.label}, '
                      'to post.'
                  : 'A picture of a day\'s route to post. Pick the day:',
          onTap: routedDays.length == 1
              ? () => pick(ExportChoice.routeCard(routedDays.single.day))
              : null,
          showArrow: routedDays.length == 1,
        ),
        if (routedDays.length > 1) ...[
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final d in routedDays)
                OutlinedButton(
                  key: ValueKey('route-card-${d.label}'),
                  onPressed: () => pick(ExportChoice.routeCard(d.day)),
                  child: Text(d.label),
                ),
            ],
          ),
        ],
        const SizedBox(height: 16),
        LinesCloseButton(onPressed: () => Navigator.of(context).pop()),
      ],
    );
  }
}

/// The white (or black) card the three sheets sit on.
class LinesSheetFrame extends StatelessWidget {
  const LinesSheetFrame({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    return SafeArea(
      top: false,
      child: Container(
        margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        decoration: BoxDecoration(
          color: p.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: AppTheme.sheetBorderColor(context)),
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.85,
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 14),
                    decoration: BoxDecoration(
                      color: p.rule,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                ...children,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A door: a black tile with the icon, a title in capitals, one line under
/// it, and an arrow. Without [onTap] it is shown but shut (greyed).
class ShareDoorRow extends StatelessWidget {
  const ShareDoorRow({
    super.key,
    required this.icon,
    required this.title,
    required this.line,
    required this.onTap,
    this.showArrow = true,
  });

  final IconData icon;
  final String title;
  final String line;
  final VoidCallback? onTap;
  final bool showArrow;

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    final open = onTap != null;
    final ink = open ? p.ink : p.quiet;
    return Semantics(
      button: open,
      enabled: open,
      label: '$title. $line',
      excludeSemantics: true,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap == null
              ? null
              : () {
                  AppHaptics.tick();
                  onTap!();
                },
          borderRadius: BorderRadius.circular(6),
          child: Container(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: open ? p.ink : p.rule, width: 1.5),
            ),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: open ? p.action : p.paleStrong,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  alignment: Alignment.center,
                  child:
                      Icon(icon, size: 20, color: open ? p.onAction : p.quiet),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title.toUpperCase(),
                          style: LinesType.heading(ink, size: 18)),
                      const SizedBox(height: 2),
                      Text(line, style: LinesType.body(p.quiet, size: 13)),
                    ],
                  ),
                ),
                if (open && showArrow) ...[
                  const SizedBox(width: 8),
                  Icon(Icons.arrow_forward_rounded, size: 22, color: p.ink),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The outlined "Close" at the foot of a Lines sheet.
class LinesCloseButton extends StatelessWidget {
  const LinesCloseButton({super.key, required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: OutlinedButton(
        key: const ValueKey('sheet-close'),
        onPressed: onPressed,
        child: const Text('Close'),
      ),
    );
  }
}
