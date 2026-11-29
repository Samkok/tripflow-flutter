import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/theme.dart';
import '../providers/onboarding_checklist_provider.dart';

/// ── Getting-started extras ───────────────────────────────────────────────
/// The checklist itself is the card on the Trips tab (getting_started_card
/// .dart, 2026-11-29; it replaced the amber "Getting started" chip and its
/// sheet). Here: the trip page's "add 2 places" badge and the full-screen
/// celebration when the four steps are done.

/// Floating n/3 badge for trip details while step 2 is the active goal —
/// the checklist lives on home, so this is the in-context reminder of what
/// "done" means here.
class AddLocationsProgressBadge extends ConsumerWidget {
  const AddLocationsProgressBadge({super.key, required this.count});

  /// Live location count of the trip on screen.
  final int count;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(checklistProvider);
    final active = s.loaded &&
        !s.skipped &&
        s.isDone(ChecklistStep.createTrip) &&
        !s.isDone(ChecklistStep.addLocations);
    if (!active) return const SizedBox.shrink();

    const accent = AppTheme.primaryColor;
    // 2 = TripBottomSheet.ahaThreshold — the badge's definition of done.
    final n = count.clamp(0, 2);
    // Material(transparency) matters: this badge floats OUTSIDE the
    // Scaffold, and a Text with no Material ancestor renders with the
    // framework's yellow double-underline fallback style.
    return IgnorePointer(
      child: Material(
        type: MaterialType.transparency,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: const Color(0xF01B2A3F),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: accent.withValues(alpha: 0.6)),
            boxShadow: const [
              BoxShadow(color: Colors.black38, blurRadius: 8),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < 2; i++) ...[
                Container(
                  width: 9,
                  height: 9,
                  margin: const EdgeInsets.only(right: 5),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: i < n ? accent : Colors.white24,
                  ),
                ),
              ],
              const SizedBox(width: 3),
              Text(
                n >= 2
                    ? 'Done!'
                    : 'Add ${2 - n} more place${2 - n == 1 ? '' : 's'} · $n/2',
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// ── Completion celebration ───────────────────────────────────────────────
/// Full-screen takeover in the app's own palette: green scalloped seal with
/// a bold check, sparkles, eyebrow + big title, and one cyan CTA pinned to
/// the bottom. Entrance is staggered (seal pops, text rises, button fades).
Future<void> showChecklistCompleteCelebration(BuildContext context) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    useSafeArea: false,
    builder: (_) => const Dialog.fullscreen(
      child: _ChecklistCelebrationScreen(),
    ),
  );
}

class _ChecklistCelebrationScreen extends StatefulWidget {
  const _ChecklistCelebrationScreen();

  @override
  State<_ChecklistCelebrationScreen> createState() =>
      _ChecklistCelebrationScreenState();
}

class _ChecklistCelebrationScreenState
    extends State<_ChecklistCelebrationScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c;
  late final Animation<double> _seal;
  late final Animation<double> _text;
  late final Animation<double> _button;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 1100));
    _seal = CurvedAnimation(
        parent: _c, curve: const Interval(0, 0.45, curve: Curves.easeOutBack));
    _text = CurvedAnimation(
        parent: _c,
        curve: const Interval(0.35, 0.75, curve: Curves.easeOutCubic));
    _button = CurvedAnimation(
        parent: _c, curve: const Interval(0.6, 1, curve: Curves.easeOut));
    _c.forward();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    const green = Color(0xFF23A55A);
    return ColoredBox(
      color: theme.scaffoldBackgroundColor,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Spacer(flex: 3),
              ScaleTransition(
                scale: _seal,
                child: const SizedBox(
                  height: 230,
                  child: CustomPaint(painter: _SealBadgePainter()),
                ),
              ),
              const Spacer(flex: 2),
              FadeTransition(
                opacity: _text,
                child: SlideTransition(
                  position:
                      Tween(begin: const Offset(0, 0.12), end: Offset.zero)
                          .animate(_text),
                  child: Column(
                    children: [
                      const Text(
                        'Congratulations!',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            color: green,
                            fontSize: 17,
                            fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        "You're all set",
                        textAlign: TextAlign.center,
                        style: theme.textTheme.headlineLarge
                            ?.copyWith(fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 14),
                      Text(
                        'Trip created, places added, route optimized — '
                        'planning that usually takes an evening, done in '
                        'minutes. This is how every trip works from here.',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyLarge?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                            height: 1.45),
                      ),
                    ],
                  ),
                ),
              ),
              const Spacer(flex: 4),
              FadeTransition(
                opacity: _button,
                child: FilledButton(
                  onPressed: () => Navigator.of(context).pop(),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 17),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(28)),
                    textStyle: const TextStyle(
                        fontSize: 17, fontWeight: FontWeight.w700),
                  ),
                  child: const Text('Start exploring'),
                ),
              ),
              const SizedBox(height: 12),
            ],
          ),
        ),
      ),
    );
  }
}

/// Green scalloped seal + 3D check + sparkles (the attachment's badge,
/// redrawn in code so it needs no asset and follows device pixel ratio).
class _SealBadgePainter extends CustomPainter {
  const _SealBadgePainter();

  Path _seal(Offset c, double r) {
    const scallops = 12;
    const amp = 0.055;
    final path = Path();
    for (var i = 0; i <= 240; i++) {
      final t = i / 240 * 2 * math.pi;
      final rr = r * (1 + amp * math.cos(scallops * t));
      final p = c + Offset(math.cos(t), math.sin(t)) * rr;
      i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
    }
    return path..close();
  }

  Path _sparkle(Offset c, double r) {
    final path = Path();
    for (var i = 0; i < 8; i++) {
      final t = i * math.pi / 4 - math.pi / 2;
      final rr = i.isEven ? r : r * 0.32;
      final p = c + Offset(math.cos(t), math.sin(t)) * rr;
      i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
    }
    return path..close();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    const green = Color(0xFF23A55A);
    const greenDark = Color(0xFF17753F);
    const sparkle = Color(0xFF2EC4B6);
    final r = size.height * 0.36;

    // Seal: dark offset layer first for the sticker-like depth.
    canvas.drawPath(
        _seal(c + const Offset(7, 9), r), Paint()..color = greenDark);
    canvas.drawPath(_seal(c, r), Paint()..color = green);

    // Check mark, with its own darker offset for the 3D look.
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = r * 0.30
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final check = Path()
      ..moveTo(c.dx - r * 0.42, c.dy + r * 0.02)
      ..lineTo(c.dx - r * 0.08, c.dy + r * 0.36)
      ..lineTo(c.dx + r * 0.48, c.dy - 0.38 * r);
    canvas.drawPath(check.shift(const Offset(4, 6)), stroke..color = greenDark);
    canvas.drawPath(check, stroke..color = Colors.white);

    // Sparkles — same trio of positions as the reference.
    canvas.drawPath(_sparkle(c + Offset(r * 1.28, -r * 1.18), r * 0.16),
        Paint()..color = sparkle);
    canvas.drawPath(_sparkle(c + Offset(-r * 1.42, r * 0.30), r * 0.12),
        Paint()..color = sparkle);
    canvas.drawPath(_sparkle(c + Offset(r * 1.38, r * 1.05), r * 0.20),
        Paint()..color = sparkle);
  }

  @override
  bool shouldRepaint(covariant _SealBadgePainter oldDelegate) => false;
}
