import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/lines.dart';
import '../providers/debounced_settings_provider.dart';
import '../providers/map_ui_state_provider.dart';
import 'lines_kit.dart';

/// The layers button's sheet, "On the map" (Sam, 2026-12-16, flow A on
/// the canvas page "Map buttons"): only what the map shows, as switches
/// right here: areas (with their distance) and place names, and a quiet
/// Refresh for a buddy's change that did not come through. The day's
/// actions that used to be listed here turn up where they are needed:
/// Hide visited on the map once something is visited, Show day by My
/// location when the day is off screen, Share on the Optimize result card
/// and the day's list, another trip in the day bar's picker.
///
/// Resolves to 'refresh' when Refresh was tapped (the map runs it, with
/// its own spinner and toast), else null.
Future<String?> showMapLayersSheet(BuildContext context,
    {String eyebrow = 'MAP'}) {
  return showModalBottomSheet<String>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => MapSettingsSheetBody(eyebrow: eyebrow),
  );
}

class MapSettingsSheetBody extends ConsumerWidget {
  const MapSettingsSheetBody({super.key, this.eyebrow = 'MAP'});

  /// "MAP · DAY 2", "MAP · ALL DAYS": which view the switches apply to.
  final String eyebrow;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = LinesPalette.of(context);
    final threshold = ref.watch(proximityThresholdPreviewProvider);
    final showNames = ref.watch(showPlaceNamesProvider);
    final showAreas = ref.watch(showAreasProvider);
    final rule = Divider(height: 1, thickness: 1, color: p.rule);

    return Container(
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(14)),
      ),
      padding: EdgeInsets.fromLTRB(
          20, 10, 20, 16 + MediaQuery.paddingOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                  color: p.rule, borderRadius: BorderRadius.circular(2)),
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: Text(eyebrow,
                    key: const Key('map-layers-eyebrow'),
                    style: LinesType.eyebrow(p.actionText, size: 12)),
              ),
              IconButton(
                key: const Key('map-layers-close'),
                tooltip: 'Close',
                visualDensity: VisualDensity.compact,
                onPressed: () => Navigator.of(context).maybePop(),
                icon: Icon(Icons.close_rounded, color: p.ink),
              ),
            ],
          ),
          Text('ON THE MAP',
              style: LinesType.title(p.ink, size: 40).copyWith(height: 0.95)),
          const SizedBox(height: 14),
          rule,
          _SwitchRow(
            key: const Key('map-settings-areas'),
            title: 'Areas',
            subtitle: 'Circles around places close together',
            value: showAreas,
            onChanged: (v) => ref.read(showAreasProvider.notifier).state = v,
          ),
          if (showAreas) ...[
            Row(
              children: [
                Text('Distance', style: LinesType.body(p.ink, size: 15)),
                const Spacer(),
                // The value, tappable to type an exact distance.
                InkWell(
                  key: const Key('map-settings-zone-value'),
                  borderRadius: BorderRadius.circular(4),
                  onTap: () => showManualZoneDistanceDialog(context, ref),
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                    child: Text(
                      formatZoneDistance(threshold),
                      style: LinesType.button(p.actionText, size: 18).copyWith(
                        decoration: TextDecoration.underline,
                        decorationColor: p.actionText,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            SliderTheme(
              data: SliderTheme.of(context).copyWith(
                activeTrackColor: p.action,
                inactiveTrackColor: p.rule,
                thumbColor: p.action,
                overlayColor: p.action.withValues(alpha: 0.15),
                trackHeight: 4,
              ),
              child: Slider(
                key: const Key('map-settings-zone-slider'),
                value: threshold.clamp(100.0, 5000.0),
                min: 100.0,
                max: 5000.0,
                divisions: 49,
                onChanged: (value) => ref
                    .read(debouncedProximityThresholdProvider.notifier)
                    .updatePreviewValue(value),
                onChangeEnd: (value) => ref
                    .read(debouncedProximityThresholdProvider.notifier)
                    .setValueImmediately(value),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                "How close places must be to share a circle. Optimize "
                "doesn't use it.",
                style:
                    LinesType.body(p.quiet, size: 13).copyWith(height: 18 / 13),
              ),
            ),
          ],
          rule,
          _SwitchRow(
            key: const Key('map-settings-place-names'),
            title: 'Place names',
            subtitle: 'Labels next to the pins',
            value: showNames,
            onChanged: (v) =>
                ref.read(showPlaceNamesProvider.notifier).state = v,
          ),
          rule,
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: Text("A buddy's change not showing?",
                    style: LinesType.body(p.quiet, size: 13)),
              ),
              TextButton.icon(
                key: const Key('map-layers-refresh'),
                onPressed: () => Navigator.of(context).pop('refresh'),
                style: TextButton.styleFrom(
                  foregroundColor: p.ink,
                  minimumSize: const Size(44, 44),
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                ),
                icon: const Icon(Icons.refresh_rounded, size: 20),
                label: Text(
                  'REFRESH',
                  style: LinesType.button(p.ink, size: 17).copyWith(
                    decoration: TextDecoration.underline,
                    decorationColor: p.ink,
                    decorationThickness: 2,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A setting with its switch: the whole row flips it, as on the You tab.
class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    super.key,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    return MergeSemantics(
      child: InkWell(
        onTap: () => onChanged(!value),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title.toUpperCase(),
                        style: LinesType.heading(p.ink, size: 20)),
                    Text(subtitle,
                        style: LinesType.body(p.quiet, size: 14)
                            .copyWith(height: 19 / 14)),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Switch.adaptive(
                value: value,
                onChanged: onChanged,
                activeTrackColor: p.action,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "850m" / "1.5km".
String formatZoneDistance(double meters) {
  if (meters < 1000) return '${meters.toInt()}m';
  return '${(meters / 1000).toStringAsFixed(1)}km';
}

/// Type the area distance in metres (100–5000) in a Lines prompt.
Future<void> showManualZoneDistanceDialog(
    BuildContext context, WidgetRef ref) async {
  final raw = await showLinesTextPrompt(
    context,
    eyebrow: 'Map · Areas',
    title: 'Circle distance',
    initial: ref.read(proximityThresholdPreviewProvider).toInt().toString(),
    hint: '100 to 5000',
    suffix: 'm',
    note: 'Places closer than this share a circle on the map.',
    confirmLabel: 'Set distance',
    keyboardType: TextInputType.number,
    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
    validate: (text) {
      final v = int.tryParse(text);
      return v == null || v < 100 || v > 5000
          ? 'Between 100 and 5000 metres'
          : null;
    },
  );
  if (raw == null) return;
  ref
      .read(debouncedProximityThresholdProvider.notifier)
      .setValueImmediately(double.parse(raw));
}
