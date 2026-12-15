import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/haptics.dart';
import '../core/lines.dart';
import '../core/theme.dart';
import '../models/location_model.dart';
import '../providers/maps_app_provider.dart';
import '../utils/external_app_links.dart';

/// Where directions start, as picked in [DirectionsSheet].
enum DirectionsFrom {
  me,
  previous,
  anotherStop,
  toAnotherStop,

  /// Not directions: the place's own page in Google Maps.
  placePage,
}

/// What the Directions sheet asks its host to do once it has closed:
/// show a route in the app ([app] null), or hand it to a maps app.
class DirectionsChoice {
  const DirectionsChoice(this.from, {this.app});

  final DirectionsFrom from;
  final MapsApp? app;
}

/// "Directions" on the place sheet (flow plan, "Directions and legs"):
/// from my location or from the previous stop. On the map each row shows
/// the route in the app first (its travel sheet then hands it to Google
/// Maps or Apple Maps); off the map the rows hand off straight away. The
/// maps buttons at the bottom always hand off from where the phone is.
Future<DirectionsChoice?> showDirectionsSheet(
  BuildContext context, {
  required LocationModel place,
  LocationModel? previous,
  required bool otherStops,
  required bool onMap,
  String? meLine,
  bool meEnabled = true,
}) {
  return showModalBottomSheet<DirectionsChoice>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppTheme.sheetBarrierColor(context),
    builder: (_) => DirectionsSheet(
      place: place,
      previous: previous,
      otherStops: otherStops,
      onMap: onMap,
      meLine: meLine,
      meEnabled: meEnabled,
    ),
  );
}

class DirectionsSheet extends ConsumerWidget {
  const DirectionsSheet({
    super.key,
    required this.place,
    this.previous,
    required this.otherStops,
    required this.onMap,
    this.meLine,
    this.meEnabled = true,
  });

  final LocationModel place;
  final LocationModel? previous;
  final bool otherStops;
  final bool onMap;

  /// Under "From my location": "About 1.2 km away", or why it can't start.
  final String? meLine;

  /// False when the phone is in another country than the place: a route
  /// drawn here from there is never what was meant (the maps apps still
  /// work).
  final bool meEnabled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = LinesPalette.of(context);
    final app = ref.watch(mapsAppProvider);
    void pick(DirectionsFrom from, {MapsApp? via}) =>
        Navigator.of(context).pop(DirectionsChoice(from, app: via));

    final previous = this.previous;
    return SafeArea(
      top: false,
      child: Container(
        margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
        decoration: BoxDecoration(
          color: p.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: AppTheme.sheetBorderColor(context)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                  color: p.rule,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Text('DIRECTIONS', style: LinesType.eyebrow(p.quiet)),
            const SizedBox(height: 4),
            Text(
              'To ${place.name}',
              key: const ValueKey('directions-title'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: LinesType.heading(p.ink),
            ),
            const SizedBox(height: 8),
            if (onMap)
              _Row(
                key: const ValueKey('directions-from-me'),
                icon: Icons.my_location,
                title: 'From my location',
                subtitle: meLine,
                enabled: meEnabled,
                onTap: () => pick(DirectionsFrom.me),
              ),
            if (previous != null)
              _Row(
                key: const ValueKey('directions-from-previous'),
                icon: Icons.u_turn_left,
                title: 'From the previous stop',
                subtitle: onMap
                    ? previous.name
                    : '${previous.name} · in ${app.label}',
                onTap: () =>
                    pick(DirectionsFrom.previous, via: onMap ? null : app),
              ),
            if (onMap && otherStops) ...[
              _Row(
                key: const ValueKey('directions-from-another'),
                icon: Icons.flag_outlined,
                title: 'From another stop',
                onTap: () => pick(DirectionsFrom.anotherStop),
              ),
              _Row(
                key: const ValueKey('directions-to-another'),
                icon: Icons.place_outlined,
                title: 'From here to another stop',
                onTap: () => pick(DirectionsFrom.toAnotherStop),
              ),
            ],
            const SizedBox(height: 12),
            Text('FROM WHERE YOU ARE, IN',
                style: LinesType.eyebrow(p.quiet, size: 11)),
            const SizedBox(height: 8),
            MapsHandOffButtons(
              onPick: (a) => pick(DirectionsFrom.me, via: a),
            ),
            const SizedBox(height: 4),
            Center(
              child: TextButton(
                key: const ValueKey('directions-place-page'),
                onPressed: () => pick(DirectionsFrom.placePage),
                child: Text('See the place in Google Maps',
                    style: LinesType.body(p.quiet, size: 13)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.enabled = true,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    final ink = enabled ? p.ink : p.quiet;
    return InkWell(
      onTap: !enabled
          ? null
          : () {
              AppHaptics.tick();
              onTap();
            },
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: p.rule)),
        ),
        child: Row(
          children: [
            Icon(icon, size: 20, color: ink),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: LinesType.body(ink,
                          size: 15, weight: FontWeight.w600)),
                  if (subtitle != null)
                    Text(subtitle!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: LinesType.body(p.quiet, size: 13)),
                ],
              ),
            ),
            if (enabled) Icon(Icons.chevron_right, size: 20, color: p.quiet),
          ],
        ),
      ),
    );
  }
}

/// The maps apps to hand directions to: the remembered one filled
/// ("Directions in Google Maps"), the other (Apple Maps, iOS only) beside
/// it. The pick is remembered for "Go".
class MapsHandOffButtons extends ConsumerWidget {
  const MapsHandOffButtons({super.key, required this.onPick});

  final void Function(MapsApp app) onPick;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final remembered = ref.watch(mapsAppProvider);
    final choices = mapsAppChoices();
    final first = choices.contains(remembered) ? remembered : choices.first;
    final others = choices.where((a) => a != first).toList();
    void go(MapsApp app) {
      AppHaptics.light();
      ref.read(mapsAppProvider.notifier).state = app;
      onPick(app);
    }

    final shape =
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(4));
    return Row(
      children: [
        Expanded(
          flex: 3,
          child: FilledButton.icon(
            key: ValueKey('maps-handoff-${first.name}'),
            onPressed: () => go(first),
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: shape,
            ),
            icon: const Icon(Icons.navigation_outlined, size: 18),
            // Capitals like every Lines button (board App-10).
            label: Text(
              (others.isEmpty ? 'Directions in ${first.label}' : first.label)
                  .toUpperCase(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
        for (final other in others) ...[
          const SizedBox(width: 8),
          Expanded(
            flex: 2,
            child: OutlinedButton(
              key: ValueKey('maps-handoff-${other.name}'),
              onPressed: () => go(other),
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: shape,
              ),
              child: Text(other.label.toUpperCase(),
                  maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ),
        ],
      ],
    );
  }
}
