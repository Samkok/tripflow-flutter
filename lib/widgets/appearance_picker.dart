import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:voyza/core/haptics.dart';
import 'package:voyza/core/lines.dart';
import 'package:voyza/providers/theme_provider.dart';

/// Appearance in the You tab: AUTOMATIC | LIGHT | DARK, the Lines two-tone
/// switch (as EDIT | ONLY VIEW on Plan together). Automatic follows the
/// phone's own Light/Dark setting.
class AppearancePicker extends ConsumerWidget {
  const AppearancePicker({super.key});

  static const _labels = {
    Appearance.automatic: 'Automatic',
    Appearance.light: 'Light',
    Appearance.dark: 'Dark',
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = LinesPalette.of(context);
    final chosen = ref.watch(appearanceProvider);

    Widget part(Appearance a) {
      final on = chosen == a;
      return Expanded(
        child: Semantics(
          button: true,
          selected: on,
          label: 'Appearance: ${_labels[a]}',
          excludeSemantics: true,
          child: InkWell(
            key: ValueKey('appearance-${a.name}'),
            onTap: on
                ? null
                : () {
                    AppHaptics.tick();
                    ref.read(appearanceProvider.notifier).choose(a);
                  },
            child: Container(
              height: 46,
              alignment: Alignment.center,
              color: on ? p.action : p.surface,
              child: Text(_labels[a]!.toUpperCase(),
                  style: LinesType.button(on ? p.onAction : p.ink, size: 14)),
            ),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Appearance',
            style: LinesType.body(p.ink, weight: FontWeight.w600)),
        const SizedBox(height: 4),
        Text(
          chosen == Appearance.automatic
              ? 'Light or dark, as your phone is set.'
              : 'Stays ${_labels[chosen]!.toLowerCase()}, whatever your phone is set to.',
          style: LinesType.body(p.quiet, size: 13),
        ),
        const SizedBox(height: 10),
        Container(
          decoration: BoxDecoration(
            border: Border.all(color: p.ink, width: 2),
            borderRadius: BorderRadius.circular(4),
          ),
          clipBehavior: Clip.antiAlias,
          child: Row(children: [for (final a in Appearance.values) part(a)]),
        ),
      ],
    );
  }
}
