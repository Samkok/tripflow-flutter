import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../core/haptics.dart';
import '../core/lines.dart';
import '../models/day_plan.dart';
import '../models/saved_location.dart';
import '../models/trip.dart';
import '../providers/auth_provider.dart';
import '../providers/day_plan_provider.dart';
import '../providers/location_provider.dart';
import '../providers/passport_provider.dart';
import '../providers/trip_collaborator_provider.dart';
import '../providers/user_trip_provider.dart';
import '../services/analytics_service.dart';
import '../services/time_saved_ledger_service.dart';
import '../utils/passport.dart';
import '../utils/trip_recap.dart';
import '../utils/trip_share_link.dart';
import '../widgets/app_toast.dart';

/// Opens the recap of a finished trip. [source]: trip_card or auto (the
/// once-only recap after a trip ends).
Future<void> openTripRecap(BuildContext context, Trip trip,
    {String source = 'trip_card'}) {
  AnalyticsService.instance.tripRecapShown();
  return Navigator.of(context).push(MaterialPageRoute(
    builder: (_) => TripRecapScreen(trip: trip, source: source),
  ));
}

/// The recap (flow plan section 5, "Trip finished"; Lines mockup
/// "App-13-Recap"): the trip by the numbers on one card made to share,
/// a line per day, Share recap and the trip's copy link, and what the
/// passport now holds. For everyone, guests too.
class TripRecapScreen extends ConsumerStatefulWidget {
  const TripRecapScreen({
    super.key,
    required this.trip,
    this.source = 'trip_card',
    this.now,
  });

  final Trip trip;
  final String source;

  /// For tests: the clock.
  final DateTime? now;

  @override
  ConsumerState<TripRecapScreen> createState() => _TripRecapScreenState();
}

class _TripRecapScreenState extends ConsumerState<TripRecapScreen> {
  final _cardKey = GlobalKey();
  final _shareKey = GlobalKey();
  bool _sharing = false;
  bool _linking = false;
  String? _code;

  @override
  void initState() {
    super.initState();
    final t = widget.trip;
    _code = t.isPublic ? t.shareCode : null;
  }

  @override
  Widget build(BuildContext context) {
    final lines = LinesPalette.of(context);
    final trip = widget.trip;
    final now = widget.now ?? DateTime.now();
    final places = ref.watch(savedLocationsProvider).valueOrNull ??
        const <SavedLocation>[];
    final plans = ref.watch(dayPlansProvider(trip.id)).valueOrNull ??
        const <String, DayPlan>{};
    final recap = recapOf(trip, places, plans, now);
    final saved =
        ref.watch(_tripSavedProvider(trip.id)).valueOrNull ?? Duration.zero;
    final me = ref.watch(currentUserIdProvider);
    final isOwner = me != null && me == trip.userId;
    final passport = ref.watch(passportProvider);

    return Scaffold(
      backgroundColor: lines.surface,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 4, 16, 0),
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'Back',
                    icon: Icon(Icons.arrow_back_rounded, color: lines.ink),
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                  Expanded(
                    child: Text(
                      trip.name.toUpperCase(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: LinesType.heading(lines.ink),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                children: [
                  RepaintBoundary(
                    key: _cardKey,
                    child: _RecapCard(
                      trip: trip,
                      recap: recap,
                      saved: saved,
                      withLine: _withLine(trip, me),
                      link: _code == null ? null : '$tripShareLinkBase$_code',
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: SizedBox(
                          height: 48,
                          child: FilledButton(
                            key: _shareKey,
                            onPressed: _sharing ? null : () => _share(recap),
                            child: Text('SHARE RECAP',
                                style: LinesType.button(lines.onAction)),
                          ),
                        ),
                      ),
                      if (_code != null) ...[
                        const SizedBox(width: 8),
                        SizedBox(
                          height: 48,
                          width: 56,
                          child: OutlinedButton(
                            key: const ValueKey('recap-copy-link'),
                            style: OutlinedButton.styleFrom(
                                padding: EdgeInsets.zero),
                            onPressed: _copyLink,
                            child: Icon(Icons.link_rounded, color: lines.ink),
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (_code == null && isOwner) ...[
                    const SizedBox(height: 10),
                    SizedBox(
                      height: 44,
                      child: OutlinedButton(
                        key: const ValueKey('recap-make-link'),
                        onPressed: _linking ? null : _makeLink,
                        child: const Text('Make a link to copy this trip'),
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  Text(
                    'Your passport now has ${passport.countriesAndCities}.',
                    key: const ValueKey('recap-passport-line'),
                    style: LinesType.body(lines.quiet, size: 14),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// "with Mia and Ken": the trip's other people by first name, when
  /// their names are known (signed-in trips only).
  String _withLine(Trip trip, String? me) {
    if (me == null) return '';
    final members =
        ref.watch(tripCollaboratorsProvider(trip.id)).valueOrNull ?? const [];
    final ids = <String>[
      if (trip.userId != me) trip.userId,
      for (final c in members)
        if (c.userId != me && c.userId != trip.userId) c.userId,
    ];
    final names = <String>[
      for (final id in ids.take(4))
        ref.watch(userProfileByIdProvider(id)).valueOrNull?.firstName ?? '',
    ];
    return withNames(names);
  }

  Future<void> _share(TripRecap recap) async {
    if (_sharing) return;
    final box = _shareKey.currentContext?.findRenderObject() as RenderBox?;
    final origin = box == null || !box.hasSize
        ? null
        : box.localToGlobal(Offset.zero) & box.size;
    setState(() => _sharing = true);
    AppHaptics.tick();
    AnalyticsService.instance.recapShared(widget.source);
    try {
      final boundary =
          _cardKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      final image = await boundary?.toImage(pixelRatio: 3);
      final data = await image?.toByteData(format: ui.ImageByteFormat.png);
      image?.dispose();
      if (data == null) throw StateError('the recap could not be drawn');
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/voyza-recap-${widget.trip.id}.png');
      await file.writeAsBytes(data.buffer.asUint8List(), flush: true);
      final name = widget.trip.name.trim();
      final sentence =
          name.isEmpty ? 'My trip, by the numbers' : '$name, by the numbers';
      await SharePlus.instance.share(ShareParams(
        files: [XFile(file.path, mimeType: 'image/png')],
        text: _code == null ? sentence : '$sentence\n$tripShareLinkBase$_code',
        subject: sentence,
        sharePositionOrigin: origin,
      ));
    } catch (e) {
      debugPrint('TripRecap share: $e');
      if (mounted) {
        AppToast.error(context, 'Could not share the recap. Please try again.');
      }
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  Future<void> _copyLink() async {
    final code = _code;
    if (code == null) return;
    await Clipboard.setData(ClipboardData(text: '$tripShareLinkBase$code'));
    if (mounted) AppToast.success(context, 'Link copied');
  }

  /// The owner's trip without a link: publishing makes the copy link
  /// (the old recap dialog's "publish it?"), then it is copied.
  Future<void> _makeLink() async {
    setState(() => _linking = true);
    try {
      final code = await ref
          .read(tripRepositoryProvider)
          .setTripPublic(widget.trip.id, true);
      ref.invalidate(userTripsProvider);
      if (!mounted) return;
      if (code == null) throw StateError('no code');
      setState(() => _code = code);
      await _copyLink();
    } catch (e) {
      debugPrint('TripRecap make link: $e');
      if (mounted) {
        AppToast.error(context, 'Could not make the link. Please try again.');
      }
    } finally {
      if (mounted) setState(() => _linking = false);
    }
  }
}

/// Time saved on one trip, from the phone's ledger.
final _tripSavedProvider =
    FutureProvider.autoDispose.family<Duration, String>((ref, tripId) {
  ref.watch(timeSavedVersionProvider);
  return TimeSavedLedgerService.instance.totalForTrip(tripId);
});

class _RecapCard extends StatelessWidget {
  const _RecapCard({
    required this.trip,
    required this.recap,
    required this.saved,
    required this.withLine,
    required this.link,
  });

  final Trip trip;
  final TripRecap recap;
  final Duration saved;
  final String withLine;
  final String? link;

  @override
  Widget build(BuildContext context) {
    final lines = LinesPalette.of(context);
    final dates = _dates(trip);
    final sub = [
      if (dates.isNotEmpty) dates,
      if (withLine.isNotEmpty) withLine,
    ].join(' · ');
    return Container(
      key: const ValueKey('recap-card'),
      decoration: BoxDecoration(
        color: lines.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: lines.ink, width: 2),
      ),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text('TRIP RECAP',
                    style: LinesType.eyebrow(lines.quiet, size: 12)),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: lines.action,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text('DONE',
                    style: LinesType.eyebrow(lines.onAction, size: 11)),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            trip.name.toUpperCase(),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: LinesType.title(lines.ink, size: 34),
          ),
          if (sub.isNotEmpty)
            Text(sub, style: LinesType.body(lines.quiet, size: 14)),
          const SizedBox(height: 12),
          Container(height: 2, color: lines.actionLine),
          const SizedBox(height: 12),
          Row(
            children: [
              _Stat(value: '${recap.visited}', label: 'PLACES'),
              _Stat(value: '${recap.dayCount}', label: 'DAYS'),
              if (saved >= const Duration(minutes: 1))
                _Stat(value: Passport.savedLabel(saved), label: 'SAVED'),
            ],
          ),
          if (recap.days.isNotEmpty) ...[
            const SizedBox(height: 12),
            Container(height: 1, color: lines.rule),
            for (final d in recap.days) _DayRow(day: d),
          ],
          const SizedBox(height: 12),
          Container(height: 1, color: lines.rule),
          const SizedBox(height: 10),
          Text('Planned with VoyZa',
              style: LinesType.eyebrow(lines.ink, size: 12)),
          if (link != null)
            Text(link!.replaceFirst('https://', ''),
                style: LinesType.body(lines.quiet, size: 12)),
        ],
      ),
    );
  }

  /// "2 – 5 March", "28 Feb – 3 Mar", "" for a trip without dates.
  static String _dates(Trip trip) {
    final s = trip.startDate;
    final e = trip.endDate;
    if (s == null || e == null || trip.datesTbd) return '';
    if (s.year == e.year && s.month == e.month) {
      return s.day == e.day
          ? DateFormat('d MMMM').format(s)
          : '${s.day} – ${DateFormat('d MMMM').format(e)}';
    }
    return '${DateFormat('d MMM').format(s)} – ${DateFormat('d MMM').format(e)}';
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.value, required this.label});
  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    final lines = LinesPalette.of(context);
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(value, style: LinesType.title(lines.ink, size: 30)),
          ),
          Text(label, style: LinesType.eyebrow(lines.quiet, size: 11)),
        ],
      ),
    );
  }
}

/// "1 · SUN 2 MAR · 6 of 6" and the day's stops as stations on a line in
/// the day's colour, filled when visited.
class _DayRow extends StatelessWidget {
  const _DayRow({required this.day});
  final RecapDay day;

  @override
  Widget build(BuildContext context) {
    final lines = LinesPalette.of(context);
    final color = lines.day(day.number - 1);
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Row(
        children: [
          Container(
            width: 28,
            height: 28,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text('${day.number}',
                style: LinesType.eyebrow(lines.onDay(color), size: 14)),
          ),
          const SizedBox(width: 10),
          SizedBox(
            width: 96,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(DateFormat('EEE d MMM').format(day.date).toUpperCase(),
                    style: LinesType.eyebrow(lines.ink, size: 11)),
                Text('${day.visited} of ${day.planned}',
                    key: ValueKey('recap-day-${day.number}'),
                    style: LinesType.body(lines.quiet, size: 12)),
              ],
            ),
          ),
          Expanded(
            child: SizedBox(
              height: 14,
              child: CustomPaint(
                painter: _StationsPainter(
                  stops: day.stops,
                  color: color,
                  empty: lines.surface,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StationsPainter extends CustomPainter {
  _StationsPainter(
      {required this.stops, required this.color, required this.empty});
  final List<bool> stops;
  final Color color;
  final Color empty;

  @override
  void paint(Canvas canvas, Size size) {
    if (stops.isEmpty) return;
    final y = size.height / 2;
    const r = 5.0;
    final line = Paint()
      ..color = color
      ..strokeWidth = 2.5;
    final n = stops.length;
    final step = n == 1 ? 0.0 : (size.width - 2 * r) / (n - 1);
    if (n > 1) canvas.drawLine(Offset(r, y), Offset(size.width - r, y), line);
    for (var i = 0; i < n; i++) {
      final c = Offset(r + i * step, y);
      canvas.drawCircle(c, r, Paint()..color = stops[i] ? color : empty);
      canvas.drawCircle(
          c,
          r,
          Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2);
    }
  }

  @override
  bool shouldRepaint(_StationsPainter old) =>
      old.stops.toString() != stops.toString() || old.color != color;
}
