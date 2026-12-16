import 'package:flutter/material.dart';

import '../core/lines.dart';
import 'lines_kit.dart';
import '../utils/place_tags.dart';

/// A tag as a small pill: colour dot + label. Selected = tinted with the
/// tag's colour; [highlighted] draws the suggestion outline on an
/// unselected chip; [onTap] null = read-only.
///
/// With the place's Google [placeTypes], the Transport chip shows the
/// place's mode instead of the generic dot and word: a plane and "Airport",
/// a train and "Train" — same tag, same colour, one glance more specific.
class PlaceTagChip extends StatelessWidget {
  final PlaceTag tag;
  final bool selected;
  final bool highlighted;
  final bool dense;
  final VoidCallback? onTap;
  final Iterable<String>? placeTypes;

  const PlaceTagChip({
    super.key,
    required this.tag,
    this.selected = false,
    this.highlighted = false,
    this.dense = false,
    this.onTap,
    this.placeTypes,
  });

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    final color = tag.color;
    final fg = selected ? p.surface : p.ink;
    final label = placeTagLabel(tag, placeTypes).toUpperCase();
    final modeIcon = tag == PlaceTag.transport &&
            transportModeFor(placeTypes) != TransportMode.other
        ? placeTagIcon(tag, placeTypes)
        : null;
    // Lines: a square chip. Picked = filled in ink; the suggestion is
    // edged in the tag's colour; the rest in the rule colour.
    final border = selected
        ? p.ink
        : highlighted
            ? color
            : p.rule;
    return Semantics(
      selected: selected,
      button: onTap != null,
      child: Material(
        color: selected ? p.ink : Colors.transparent,
        shape: RoundedRectangleBorder(
          side: BorderSide(color: border, width: 1.5),
          borderRadius: BorderRadius.circular(4),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(4),
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: dense ? 8 : 11,
              vertical: dense ? 4 : 8,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                // The coloured mark: the tag's dot, or — on Transport with a
                // known mode — the mode's icon in the tag colour.
                if (modeIcon != null)
                  Icon(modeIcon, size: dense ? 13 : 16, color: color)
                else
                  Container(
                    width: dense ? 8 : 10,
                    height: dense ? 8 : 10,
                    decoration: BoxDecoration(
                      color: color,
                      shape: BoxShape.circle,
                      border: Border.all(color: p.surface, width: 1),
                    ),
                  ),
                SizedBox(width: dense ? 5 : 7),
                Text(label, style: LinesType.button(fg, size: dense ? 13 : 15)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// One kind of transport as a small pill — mode icon + label in the
/// Transport colour when [selected], quiet otherwise. Sits under the tag
/// chips of a Transport-tagged place so the traveller can say what it is
/// when Google didn't, or got it wrong.
class TransportModeChip extends StatelessWidget {
  final TransportMode mode;
  final bool selected;
  final VoidCallback? onTap;

  const TransportModeChip({
    super.key,
    required this.mode,
    required this.selected,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    final fg = selected ? p.surface : p.ink;
    return Semantics(
      selected: selected,
      button: onTap != null,
      child: Material(
        color: selected ? p.ink : Colors.transparent,
        shape: RoundedRectangleBorder(
          side: BorderSide(color: selected ? p.ink : p.rule, width: 1.5),
          borderRadius: BorderRadius.circular(4),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(4),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(mode.icon,
                    size: 15,
                    color: selected ? p.surface : PlaceTag.transport.color),
                const SizedBox(width: 6),
                Text(mode.label.toUpperCase(),
                    style: LinesType.button(fg, size: 14)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// What the tag sheet returned: [tag] null means "no tag". A dismissed
/// sheet returns no [PlaceTagPick] at all, so callers can tell "chose
/// nothing" from "chose no tag" where that matters.
class PlaceTagPick {
  final PlaceTag? tag;
  const PlaceTagPick(this.tag);
}

/// Lets the user confirm, change or decline a tag for [placeName]. The
/// [suggested] tag (from Google's place types) starts selected — tapping
/// Confirm keeps it, tapping another chip swaps it, "No tag" drops it.
/// [current] wins over the suggestion when editing an already-tagged stop.
/// [placeTypes] lets the Transport chip name the place's mode (Airport,
/// Train, …).
Future<PlaceTagPick?> showPlaceTagSheet(
  BuildContext context, {
  required String placeName,
  PlaceTag? suggested,
  PlaceTag? current,
  Iterable<String>? placeTypes,
  String confirmLabel = 'Confirm',
}) {
  return showLinesSheet<PlaceTagPick>(
    context,
    eyebrow: 'Tag · $placeName',
    title: 'Tag this place',
    builder: (ctx) => _PlaceTagSheet(
      placeName: placeName,
      suggested: suggested,
      initial: current ?? suggested,
      placeTypes: placeTypes,
      confirmLabel: confirmLabel,
    ),
  );
}

class _PlaceTagSheet extends StatefulWidget {
  final String placeName;
  final PlaceTag? suggested;
  final PlaceTag? initial;
  final Iterable<String>? placeTypes;
  final String confirmLabel;

  const _PlaceTagSheet({
    required this.placeName,
    required this.suggested,
    required this.initial,
    required this.placeTypes,
    required this.confirmLabel,
  });

  @override
  State<_PlaceTagSheet> createState() => _PlaceTagSheetState();
}

class _PlaceTagSheetState extends State<_PlaceTagSheet> {
  late PlaceTag? _selected = widget.initial;

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    final suggested = widget.suggested;
    final hint = suggested == null
        ? 'Pick a tag, or add it without one.'
        : 'Suggested from the place type. Change it if it is wrong.';
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(hint,
            style: LinesType.body(p.quiet, size: 14).copyWith(height: 19 / 14)),
        const SizedBox(height: 14),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final t in PlaceTag.values)
              PlaceTagChip(
                tag: t,
                selected: t == _selected,
                highlighted: t == suggested,
                placeTypes: widget.placeTypes,
                onTap: () =>
                    setState(() => _selected = (_selected == t) ? null : t),
              ),
          ],
        ),
        const SizedBox(height: 20),
        LinesButton(
          key: const Key('tag-sheet-confirm'),
          icon: _selected == null
              ? Icons.label_off_outlined
              : placeTagIcon(_selected!, widget.placeTypes),
          label: _selected == null
              ? 'Add without a tag'
              : '${widget.confirmLabel}: '
                  '${placeTagLabel(_selected!, widget.placeTypes)}',
          onPressed: () => Navigator.of(context).pop(PlaceTagPick(_selected)),
        ),
        const SizedBox(height: 10),
        LinesButton(
          key: const Key('tag-sheet-none'),
          outlined: true,
          label: 'No tag',
          onPressed: () => Navigator.of(context).pop(const PlaceTagPick(null)),
        ),
      ],
    );
  }
}
