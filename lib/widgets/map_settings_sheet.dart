import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/debounced_settings_provider.dart';
import '../providers/map_ui_state_provider.dart';

/// The map's settings in one sheet: areas on or off, the area distance
/// (slider + a tappable value for typing it) and whether pins carry their
/// names. Opened from the
/// plan sheet's tune icon.
Future<void> showMapSettingsSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    builder: (_) => const MapSettingsSheetBody(),
  );
}

class MapSettingsSheetBody extends ConsumerWidget {
  const MapSettingsSheetBody({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final primary = theme.colorScheme.primary;
    final muted = theme.colorScheme.onSurfaceVariant;
    final threshold = ref.watch(proximityThresholdPreviewProvider);
    final showNames = ref.watch(showPlaceNamesProvider);
    final showAreas = ref.watch(showAreasProvider);

    return Container(
      margin: const EdgeInsets.all(16),
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.3),
            blurRadius: 20,
            offset: const Offset(0, -5),
          ),
        ],
        border: Border.all(color: primary.withValues(alpha: 0.3)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.tune, color: primary, size: 24),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Map settings',
                  style: theme.textTheme.headlineSmall
                      ?.copyWith(color: primary, fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SwitchListTile.adaptive(
            key: const Key('map-settings-areas'),
            value: showAreas,
            onChanged: (v) => ref.read(showAreasProvider.notifier).state = v,
            contentPadding: EdgeInsets.zero,
            activeTrackColor: primary,
            title: Text('Areas',
                style: theme.textTheme.bodyLarge
                    ?.copyWith(fontWeight: FontWeight.w600)),
            subtitle: Text('Circles around places close together',
                style: theme.textTheme.bodySmall?.copyWith(color: muted)),
          ),
          if (showAreas) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text('Area distance',
                      style: theme.textTheme.titleMedium
                          ?.copyWith(fontWeight: FontWeight.w700)),
                ),
                // The value, tappable to type an exact distance.
                InkWell(
                  key: const Key('map-settings-zone-value'),
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => showManualZoneDistanceDialog(context, ref),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: primary.withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: primary),
                    ),
                    child: Text(
                      formatZoneDistance(threshold),
                      style: theme.textTheme.titleMedium?.copyWith(
                          color: primary, fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            SliderTheme(
              data: SliderTheme.of(context).copyWith(
                activeTrackColor: primary,
                inactiveTrackColor: primary.withValues(alpha: 0.3),
                thumbColor: primary,
                overlayColor: primary.withValues(alpha: 0.2),
                trackHeight: 6,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 12),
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
            Text(
              'How close places must be to count as one area. It only changes '
              'the circles; Optimize doesn\'t use it.',
              style: theme.textTheme.bodySmall?.copyWith(color: muted),
            ),
          ],
          const SizedBox(height: 12),
          Divider(height: 1, color: theme.dividerColor.withValues(alpha: 0.5)),
          SwitchListTile.adaptive(
            key: const Key('map-settings-place-names'),
            value: showNames,
            onChanged: (v) =>
                ref.read(showPlaceNamesProvider.notifier).state = v,
            contentPadding: EdgeInsets.zero,
            activeTrackColor: primary,
            title: Text('Show place names',
                style: theme.textTheme.bodyLarge
                    ?.copyWith(fontWeight: FontWeight.w600)),
            subtitle: Text('Labels next to the pins',
                style: theme.textTheme.bodySmall?.copyWith(color: muted)),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: () => Navigator.of(context).maybePop(),
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12)),
              ),
              child: const Text('Done'),
            ),
          ),
        ],
      ),
    );
  }
}

/// "850m" / "1.5km".
String formatZoneDistance(double meters) {
  if (meters < 1000) return '${meters.toInt()}m';
  return '${(meters / 1000).toStringAsFixed(1)}km';
}

/// Type the area distance in metres (100–5000); anything else is ignored.
Future<void> showManualZoneDistanceDialog(
    BuildContext context, WidgetRef ref) async {
  void apply(String raw) {
    final distance = double.tryParse(raw.trim());
    if (distance != null && distance >= 100 && distance <= 5000) {
      ref
          .read(debouncedProximityThresholdProvider.notifier)
          .setValueImmediately(distance);
    }
  }

  await showDialog<void>(
    context: context,
    builder: (_) => _AreaDistanceDialog(
      initial: ref.read(proximityThresholdPreviewProvider).toInt().toString(),
      onApply: apply,
    ),
  );
}

/// Owns its text controller: the dialog still builds while it animates out,
/// so the controller must live until the dialog itself is gone (disposing
/// it when showDialog returned threw "used after being disposed").
class _AreaDistanceDialog extends StatefulWidget {
  const _AreaDistanceDialog({required this.initial, required this.onApply});

  final String initial;
  final void Function(String raw) onApply;

  @override
  State<_AreaDistanceDialog> createState() => _AreaDistanceDialogState();
}

class _AreaDistanceDialogState extends State<_AreaDistanceDialog> {
  late final _controller = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _set(String raw) {
    widget.onApply(raw);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: const Text('Area distance'),
      content: TextField(
        cursorOpacityAnimates: false,
        controller: _controller,
        autofocus: true,
        keyboardType: const TextInputType.numberWithOptions(decimal: false),
        decoration: const InputDecoration(
          hintText: 'Metres, 100 to 5000',
          suffixText: 'm',
        ),
        onSubmitted: _set,
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => _set(_controller.text),
          child: const Text('Set'),
        ),
      ],
    );
  }
}
