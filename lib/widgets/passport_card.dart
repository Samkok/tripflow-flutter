import 'package:flutter/material.dart';

import '../core/lines.dart';
import '../utils/passport.dart';

/// The passport at the top of the You tab (Lines board "B · You"): a blue
/// band naming it, places, cities, countries and time saved, then the six
/// milestones as stations on one line, filled in day colours once earned.
class PassportCard extends StatelessWidget {
  final Passport passport;
  final bool isPro;

  /// A guest's passport: the band says it lives on this phone.
  final bool onThisPhone;

  /// A line under the card.
  final Widget? footer;

  const PassportCard({
    super.key,
    required this.passport,
    this.isPro = false,
    this.onThisPhone = false,
    this.footer,
  });

  @override
  Widget build(BuildContext context) {
    final lines = LinesPalette.of(context);
    final since = passport.sinceYear;
    final name = onThisPhone
        ? 'PASSPORT · ON THIS PHONE'
        : since == null
            ? 'PASSPORT'
            : 'PASSPORT · SINCE $since';
    return Container(
      key: const ValueKey('passport-card'),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: lines.surface,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: lines.actionLine, width: 2),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            key: const ValueKey('passport-band'),
            color: lines.action,
            padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(name,
                      style: LinesType.eyebrow(lines.onAction, size: 12)),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: lines.accent,
                    borderRadius: BorderRadius.circular(3),
                  ),
                  child: Text(isPro ? 'PRO' : 'FREE',
                      style: LinesType.heading(lines.onAccent, size: 14)),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    _Stat(value: '${passport.places}', label: 'PLACES'),
                    _Stat(
                        value: '${passport.cities}',
                        label: passport.cities == 1 ? 'CITY' : 'CITIES'),
                    _Stat(
                        value: '${passport.countries}',
                        label:
                            passport.countries == 1 ? 'COUNTRY' : 'COUNTRIES'),
                    _Stat(
                      value: Passport.savedLabel(passport.saved),
                      label: 'SAVED',
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Container(height: 2, color: lines.actionLine),
                const SizedBox(height: 10),
                _Milestones(milestones: passport.milestones),
                if (footer != null) ...[
                  const SizedBox(height: 12),
                  footer!,
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  final String value;
  final String label;
  const _Stat({required this.value, required this.label});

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
            child: Text(value, style: LinesType.title(lines.ink, size: 34)),
          ),
          const SizedBox(height: 2),
          Text(label, style: LinesType.eyebrow(lines.quiet, size: 12)),
        ],
      ),
    );
  }
}

/// Six stations on one line; an earned one is filled with a day colour and
/// ticked, the rest are empty rings.
class _Milestones extends StatelessWidget {
  final List<PassportMilestone> milestones;
  const _Milestones({required this.milestones});

  static const _dot = 40.0;

  @override
  Widget build(BuildContext context) {
    final lines = LinesPalette.of(context);
    return Stack(
      children: [
        // The line behind the stations, through their centres.
        Positioned(
          left: 0,
          right: 0,
          top: _dot / 2 - 1,
          child: LayoutBuilder(builder: (context, c) {
            final cell = c.maxWidth / milestones.length;
            return Padding(
              padding: EdgeInsets.symmetric(horizontal: cell / 2),
              child: Container(height: 2, color: lines.rule),
            );
          }),
        ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var i = 0; i < milestones.length; i++)
              Expanded(
                child: Semantics(
                  label: '${milestones[i].label}, '
                      '${milestones[i].earned ? 'earned' : 'not yet'}',
                  excludeSemantics: true,
                  child: Column(
                    children: [
                      _Station(
                        earned: milestones[i].earned,
                        color: lines.day(i),
                        size: _dot,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        milestones[i].label,
                        key: ValueKey('milestone-$i'),
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        style: LinesType.body(
                          milestones[i].earned ? lines.ink : lines.quiet,
                          size: 11,
                          weight: milestones[i].earned
                              ? FontWeight.w600
                              : FontWeight.w400,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _Station extends StatelessWidget {
  final bool earned;
  final Color color;
  final double size;
  const _Station(
      {required this.earned, required this.color, required this.size});

  @override
  Widget build(BuildContext context) {
    final lines = LinesPalette.of(context);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: earned ? color : lines.surface,
        border: earned ? null : Border.all(color: lines.rule, width: 3),
      ),
      child: earned
          ? Icon(Icons.check_rounded, size: 22, color: lines.onDay(color))
          : null,
    );
  }
}
