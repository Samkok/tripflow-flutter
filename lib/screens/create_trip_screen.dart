import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../core/lines.dart';
import '../models/trip.dart';
import '../providers/auth_provider.dart';
import '../providers/onboarding_checklist_provider.dart';
import '../providers/trip_suggestions_provider.dart';
import '../providers/user_trip_provider.dart';
import '../services/analytics_service.dart';
import '../services/anonymous_user_service.dart';
import '../services/places_gateway.dart';
import '../services/places_service.dart';
import '../utils/trip_dates.dart';
import '../widgets/app_toast.dart';
import 'copy_trip_wizard.dart';
import '../widgets/lines_calendar.dart';
import 'trip_details_screen.dart';

/// Signature of the date-range picker the form opens; a test seam.
typedef PickDateRange = Future<DateTimeRange?> Function(
    BuildContext context, DateTimeRange? current);

/// "New trip" (flow plan 4.3): "Where to?" (a place search), then "When?"
/// with "Not sure yet" already chosen, so a trip is one destination away.
/// The trip is named after the destination and takes its country; the
/// name can be changed later. Created, the trip opens with "Add a place"
/// up; on a traveller's first trip that sheet suggests famous sights of
/// the destination. "Copy a trip with a code" sits under the button.
/// Identical for guests and signed-in users; buddies are invited from the
/// trip once places are in.
class CreateTripScreen extends ConsumerStatefulWidget {
  const CreateTripScreen({
    super.key,
    this.initialDates,
    this.onCreated,
    this.pickDateRange,
    this.source,
  });

  /// Which button opened the form (a TripEntrySource), sent with
  /// trip_created.
  final String? source;

  /// Start dated instead of "Not sure yet" (tests, renders).
  final DateTimeRange? initialDates;

  /// Test seam: called with the new trip instead of opening its page.
  final void Function(Trip trip, {required bool wasFirstTrip})? onCreated;

  /// Test seam: stands in for the Material range picker.
  final PickDateRange? pickDateRange;

  @override
  ConsumerState<CreateTripScreen> createState() => _CreateTripScreenState();
}

class _CreateTripScreenState extends ConsumerState<CreateTripScreen> {
  final _whereController = TextEditingController();
  final _whereFocus = FocusNode();
  Timer? _debounce;

  /// Google's answers for what is typed; empty while nothing is.
  List<PlacePrediction> _predictions = const [];

  /// The destination tapped in the list; null while only text is typed
  /// (the trip is then named after the text, without a country).
  PlacePrediction? _picked;

  /// Place Details of [_picked]: its country and centre. Started on the
  /// tap; Create waits for it briefly.
  Future<PlaceDetails?>? _pickedDetails;

  /// The query whose answer [_predictions] is; a slower, older answer is
  /// dropped.
  String _answered = '';

  /// null = "Not sure yet": the trip is created on the day anchor with
  /// [_days] numbered days; real dates come later from the trip.
  DateTimeRange? _dates;
  int _days = 3;
  bool _creating = false;

  PlacesGateway get _places => ref.read(placesGatewayProvider);

  /// What the trip will be called: the destination tapped, else the text.
  String get _name => (_picked?.mainText ?? _whereController.text).trim();

  @override
  void initState() {
    super.initState();
    AnalyticsService.instance.enter('create_trip');
    _dates = widget.initialDates;
  }

  @override
  void dispose() {
    AnalyticsService.instance.leave('create_trip');
    _debounce?.cancel();
    _whereController.dispose();
    _whereFocus.dispose();
    super.dispose();
  }

  // ── Where to? ────────────────────────────────────────────────────────

  void _onWhereChanged(String value) {
    // Typing after a pick starts over: the text no longer names it.
    final picked = _picked;
    if (picked != null && value.trim() != picked.mainText) {
      _picked = null;
      _pickedDetails = null;
    }
    setState(() {});
    _debounce?.cancel();
    final query = value.trim();
    if (query.isEmpty || _picked != null) {
      setState(() => _predictions = const []);
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 300), () async {
      final found = await _places.destinations(query);
      if (!mounted || _whereController.text.trim() != query) return;
      setState(() {
        _answered = query;
        _predictions = found.take(5).toList();
      });
    });
  }

  void _pick(PlacePrediction p) {
    _debounce?.cancel();
    setState(() {
      _picked = p;
      _pickedDetails = _places.details(p.placeId).catchError((_) => null);
      _whereController.value = TextEditingValue(
        text: p.mainText,
        selection: TextSelection.collapsed(offset: p.mainText.length),
      );
      _predictions = [p];
      _answered = p.mainText;
    });
    _whereFocus.unfocus();
  }

  // ── When? ────────────────────────────────────────────────────────────

  Future<void> _pickDates() async {
    final DateTimeRange? picked;
    if (widget.pickDateRange != null) {
      picked = await widget.pickDateRange!(context, _dates);
    } else {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      picked = await showLinesDateRangePicker(
        context,
        initial: _dates,
        // Trips can't start in the past.
        firstDate: today,
        lastDate: DateTime(today.year + 5),
        eyebrow: 'New trip',
      );
    }
    if (picked == null || !mounted) return;
    setState(() => _dates = picked);
  }

  // ── Create ───────────────────────────────────────────────────────────

  Future<void> _create() async {
    if (_creating) return;
    final name = _name;
    if (name.isEmpty) return;
    // Guests get the device's stable anonymous id — same convention as
    // SavedLocation rows, re-stamped with the real uid at sync time.
    final userId =
        ref.read(currentUserIdProvider) ?? await AnonymousUserService.id;
    if (!mounted) return;
    setState(() => _creating = true);

    // The destination's country and centre; a slow answer does not hold
    // the trip back (it is created without them).
    PlaceDetails? details;
    final pending = _pickedDetails;
    if (pending != null) {
      try {
        details =
            await pending.timeout(const Duration(seconds: 5), onTimeout: () {
          return null;
        });
      } catch (_) {
        details = null;
      }
    }
    if (!mounted) return;

    final Trip trip;
    final bool wasFirstTrip;
    try {
      wasFirstTrip = ref.read(userTripsProvider).asData?.value.isEmpty ?? false;
      final dates = _dates;
      trip = await ref.read(tripRepositoryProvider).createTrip(
            userId: userId,
            name: name,
            description: null,
            countryCode: details?.countryCode,
            startDate: dates?.start ?? tripDatesTbdAnchor,
            endDate: dates?.end ?? shiftTripDay(tripDatesTbdAnchor, _days - 1),
            datesTbd: dates == null,
          );
      ref.invalidate(userTripsProvider);
      AnalyticsService.instance.tripCreated(source: widget.source);
      // Checklist step 1, and the hand-on to step 2: every new trip opens
      // with "Add a place" up (flow plan 4.3, for everyone).
      ref.read(checklistProvider.notifier).mark(ChecklistStep.createTrip);
      ref.read(checklistGuideRequestProvider.notifier).state =
          ChecklistGuide.addLocations;
      // The first trip suggests famous sights of its destination.
      if (wasFirstTrip && details != null) {
        final destination =
            TripDestination(name: name, center: details.coordinates);
        ref
            .read(firstTripDestinationsProvider.notifier)
            .update((all) => {...all, trip.id: destination});
      }
    } catch (e) {
      debugPrint('CreateTripScreen._create: $e');
      if (mounted) {
        setState(() => _creating = false);
        AppToast.error(context,
            'Could not create trip. Please check your connection and try again.');
      }
      return;
    }

    if (!mounted) return;
    final onCreated = widget.onCreated;
    if (onCreated != null) {
      // The screen stays up in a test: stop the spinner.
      setState(() => _creating = false);
      onCreated(trip, wasFirstTrip: wasFirstTrip);
      return;
    }
    Navigator.of(context).pushReplacement(MaterialPageRoute(
      builder: (_) => TripDetailsScreen(trip: trip),
    ));
  }

  // ── Build ────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final lines = LinesPalette.of(context);
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        leading: IconButton(
          tooltip: 'Back',
          onPressed: _creating ? null : () => Navigator.of(context).maybePop(),
          icon: const Icon(Icons.arrow_back),
        ),
        title: Text('NEW TRIP', style: LinesType.heading(lines.ink, size: 18)),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('WHERE TO?', style: LinesType.title(lines.ink, size: 30)),
            const SizedBox(height: 10),
            _whereField(lines),
            ..._destinationRows(lines),
            const SizedBox(height: 26),
            Text('WHEN?', style: LinesType.title(lines.ink, size: 30)),
            const SizedBox(height: 10),
            _whenChoice(lines),
            const SizedBox(height: 10),
            _whenBox(lines),
          ],
        ),
      ),
      // Above the keyboard while the destination is typed.
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: _whereController,
                builder: (context, _, __) {
                  final name = _name;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (name.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(
                            'The trip is called $name. You can rename it '
                            'later.',
                            key: const Key('create-trip-name-line'),
                            style: LinesType.body(lines.quiet, size: 13),
                          ),
                        ),
                      FilledButton(
                        key: const Key('create-trip-submit'),
                        onPressed:
                            (name.isNotEmpty && !_creating) ? _create : null,
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 16),
                        ),
                        child: _creating
                            ? const SizedBox(
                                height: 22,
                                width: 22,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2.5),
                              )
                            : Text('CREATE TRIP',
                                style: LinesType.button(
                                    Theme.of(context).colorScheme.onPrimary,
                                    size: 18)),
                      ),
                    ],
                  );
                },
              ),
              TextButton(
                key: const Key('create-trip-copy'),
                onPressed: _creating
                    ? null
                    : () => openCopyTripWizard(
                          context,
                          ref,
                          widget.source ?? TripEntrySource.addTripMenu,
                          replace: true,
                        ),
                child: Text(
                  'COPY A TRIP WITH A CODE',
                  style: LinesType.button(lines.ink, size: 14).copyWith(
                    decoration: TextDecoration.underline,
                    decorationColor: lines.ink,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _whereField(LinesPalette lines) {
    return TextField(
      key: const Key('create-trip-name'),
      cursorOpacityAnimates: false,
      controller: _whereController,
      focusNode: _whereFocus,
      autofocus: true,
      textCapitalization: TextCapitalization.words,
      textInputAction: TextInputAction.search,
      onChanged: _onWhereChanged,
      onSubmitted: (_) {
        // Enter picks the first answer when it is for this very text.
        if (_picked == null &&
            _predictions.isNotEmpty &&
            _answered == _whereController.text.trim()) {
          _pick(_predictions.first);
        }
      },
      style: LinesType.body(lines.ink, size: 17, weight: FontWeight.w500),
      decoration: InputDecoration(
        hintText: 'A city, region or country',
        prefixIcon: const Icon(Icons.search),
        suffixIcon: _whereController.text.isEmpty || _creating
            ? null
            : IconButton(
                tooltip: 'Clear',
                icon: const Icon(Icons.close),
                onPressed: () {
                  _whereController.clear();
                  _onWhereChanged('');
                  _whereFocus.requestFocus();
                },
              ),
      ),
    );
  }

  List<Widget> _destinationRows(LinesPalette lines) {
    return [
      for (final p in _predictions)
        InkWell(
          key: ValueKey('create-trip-destination-${p.placeId}'),
          onTap: _creating ? null : () => _pick(p),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: lines.rule)),
            ),
            child: Row(
              children: [
                Icon(
                    _picked?.placeId == p.placeId
                        ? Icons.radio_button_checked
                        : Icons.radio_button_unchecked,
                    size: 18,
                    color: _picked?.placeId == p.placeId
                        ? lines.ink
                        : lines.quiet),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(p.mainText,
                          style: LinesType.body(lines.ink,
                              size: 15, weight: FontWeight.w600)),
                      if (p.secondaryText.isNotEmpty)
                        Text(p.secondaryText,
                            style: LinesType.body(lines.quiet, size: 12)),
                    ],
                  ),
                ),
                if (_picked?.placeId == p.placeId)
                  Icon(Icons.check, color: lines.ink, size: 20),
              ],
            ),
          ),
        ),
    ];
  }

  Widget _whenChoice(LinesPalette lines) {
    final dated = _dates != null;
    Widget choice(String label, bool selected, VoidCallback onTap, Key key) {
      return Expanded(
        child: selected
            ? FilledButton(
                key: key,
                onPressed: _creating ? null : onTap,
                child: Text(label,
                    style: LinesType.button(
                        Theme.of(context).colorScheme.onPrimary,
                        size: 15)),
              )
            : OutlinedButton(
                key: key,
                onPressed: _creating ? null : onTap,
                child:
                    Text(label, style: LinesType.button(lines.ink, size: 15)),
              ),
      );
    }

    return Row(
      children: [
        choice('PICK DATES', dated, _pickDates,
            const Key('create-trip-pick-dates')),
        const SizedBox(width: 10),
        choice('NOT SURE YET', !dated, () => setState(() => _dates = null),
            const Key('create-trip-not-sure')),
      ],
    );
  }

  Widget _whenBox(LinesPalette lines) {
    final dates = _dates;
    final Widget content;
    if (dates == null) {
      content = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '$_days ${_days == 1 ? 'DAY' : 'DAYS'}',
                  key: const Key('create-trip-days'),
                  style: LinesType.heading(lines.ink, size: 22),
                ),
              ),
              IconButton(
                key: const Key('create-trip-days-minus'),
                tooltip: 'One day fewer',
                onPressed: _days > 1 && !_creating
                    ? () => setState(() => _days--)
                    : null,
                icon: const Icon(Icons.remove),
              ),
              IconButton(
                key: const Key('create-trip-days-plus'),
                tooltip: 'One day more',
                onPressed: _days < 60 && !_creating
                    ? () => setState(() => _days++)
                    : null,
                icon: const Icon(Icons.add),
              ),
            ],
          ),
          Text(
            'Plan by day number. Set the dates when you know them; every '
            'day keeps its plan.',
            style: LinesType.body(lines.quiet, size: 13),
          ),
        ],
      );
    } else {
      content = Row(
        children: [
          Expanded(
            child: Text(
              datesLabel(dates, today: DateTime.now()),
              key: const Key('create-trip-dates'),
              style:
                  LinesType.body(lines.ink, size: 15, weight: FontWeight.w600),
            ),
          ),
          TextButton(
            onPressed: _creating ? null : _pickDates,
            child: const Text('Change'),
          ),
        ],
      );
    }
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 6, 12),
      decoration: BoxDecoration(
        border: Border.all(color: lines.ink, width: 1.5),
        borderRadius: BorderRadius.circular(4),
      ),
      child: content,
    );
  }
}

/// "Sun 14 – Wed 17 Apr · 4 days"; the year is added when the trip ends in
/// another year than [today].
String datesLabel(DateTimeRange dates, {required DateTime today}) {
  final start = DateFormat('EEE d MMM').format(dates.start);
  final end = dates.end.year == today.year
      ? DateFormat('EEE d MMM').format(dates.end)
      : DateFormat('EEE d MMM yyyy').format(dates.end);
  final days = daySpanDays(dates.start, dates.end) + 1;
  return '$start – $end · $days ${days == 1 ? 'day' : 'days'}';
}
