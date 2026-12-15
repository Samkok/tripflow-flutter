import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/analytics_service.dart';
import 'static_glow.dart';

/// What the Add trip menu was closed with.
enum AddTripChoice { newTrip, copyWithCode }

/// The Trips tab's floating "Add trip" button. A tap opens a small menu
/// above it with the two ways to get a trip: plan a new one, or copy one
/// with a code. The menu dims the screen (the tab bar included); a tap
/// outside it, the Close button or Back dismisses it.
///
/// Same look as the trip page's "Add Location" button: an extended pill in
/// the primary colour with black content and a soft static glow.
class AddTripFab extends StatelessWidget {
  const AddTripFab({
    super.key,
    required this.onNewTrip,
    required this.onCopyTrip,
    this.hasTrips = true,
  });

  final VoidCallback onNewTrip;
  final VoidCallback onCopyTrip;

  /// Whether the list behind it has trips (sent with add_trip_menu_opened).
  final bool hasTrips;

  static const double radius = 16;

  Future<void> _open(BuildContext pillContext) async {
    final box = pillContext.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final anchor = box.localToGlobal(Offset.zero) & box.size;
    HapticFeedback.selectionClick();
    AnalyticsService.instance.addTripMenuOpened(hasTrips: hasTrips);
    final choice = await Navigator.of(pillContext, rootNavigator: true).push(
      AddTripMenuRoute(
        anchor: anchor,
        barrierLabel:
            MaterialLocalizations.of(pillContext).modalBarrierDismissLabel,
      ),
    );
    switch (choice) {
      case AddTripChoice.newTrip:
        onNewTrip();
      case AddTripChoice.copyWithCode:
        onCopyTrip();
      case null:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    return StaticGlow(
      shape: BoxShape.rectangle,
      borderRadius: BorderRadius.circular(radius),
      glowColor: Theme.of(context).colorScheme.primary,
      child: Builder(
        builder: (pillContext) => _pill(
          context,
          icon: const Icon(Icons.add_rounded),
          label: 'Add trip',
          onPressed: () => _open(pillContext),
        ),
      ),
    );
  }
}

Widget _pill(
  BuildContext context, {
  required Widget icon,
  required String label,
  required VoidCallback onPressed,
}) {
  return FloatingActionButton.extended(
    // Several tabs keep FABs alive in one route (IndexedStack): a shared
    // default hero tag would break the next page transition.
    heroTag: null,
    onPressed: onPressed,
    icon: icon,
    label: Text(label),
    backgroundColor: Theme.of(context).colorScheme.primary,
    foregroundColor: Theme.of(context).colorScheme.onPrimary,
    shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AddTripFab.radius)),
  );
}

/// The menu, drawn over a dimming barrier. Its Close button sits exactly on
/// the Add trip button ([anchor], in global coordinates), so the button
/// seems to turn into it.
class AddTripMenuRoute extends PopupRoute<AddTripChoice> {
  AddTripMenuRoute({required this.anchor, required this.barrierLabel});

  final Rect anchor;

  @override
  final String barrierLabel;

  @override
  Color get barrierColor => Colors.black.withValues(alpha: 0.45);

  @override
  bool get barrierDismissible => true;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 220);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 160);

  @override
  Widget buildPage(BuildContext context, Animation<double> animation,
      Animation<double> secondaryAnimation) {
    return AddTripMenu(anchor: anchor, animation: animation);
  }
}

/// The menu's content. Public so a test can render it without a tap.
class AddTripMenu extends StatelessWidget {
  const AddTripMenu({
    super.key,
    required this.anchor,
    required this.animation,
  });

  final Rect anchor;
  final Animation<double> animation;

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    void pick(AddTripChoice? c) => Navigator.of(context).pop(c);

    // Items rise in from the button, the nearest one first.
    Widget reveal(int fromButton, Widget child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: Interval(0.08 * fromButton, 0.75 + 0.08 * fromButton,
            curve: Curves.easeOutCubic),
      );
      if (reduceMotion) return FadeTransition(opacity: curved, child: child);
      return FadeTransition(
        opacity: curved,
        child: SlideTransition(
          position: Tween(begin: const Offset(0, 0.35), end: Offset.zero)
              .animate(curved),
          child: ScaleTransition(
            alignment: Alignment.centerRight,
            scale: Tween(begin: 0.9, end: 1.0).animate(curved),
            child: child,
          ),
        ),
      );
    }

    return Stack(
      children: [
        Positioned(
          right: screen.width - anchor.right,
          bottom: screen.height - anchor.bottom,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              reveal(
                1,
                _MenuItem(
                  icon: Icons.content_paste_go_rounded,
                  label: 'Copy a trip with a code',
                  caption: 'Someone shared a trip code with you',
                  filled: false,
                  onTap: () => pick(AddTripChoice.copyWithCode),
                ),
              ),
              const SizedBox(height: 14),
              reveal(
                0,
                _MenuItem(
                  icon: Icons.add_location_alt_rounded,
                  label: 'Plan a new trip',
                  caption: 'Start from a name and dates',
                  filled: true,
                  onTap: () => pick(AddTripChoice.newTrip),
                ),
              ),
              const SizedBox(height: 18),
              SizedBox.fromSize(
                size: anchor.size,
                child: _pill(
                  context,
                  icon: RotationTransition(
                    // + turns into ×.
                    turns: Tween(begin: 0.0, end: 0.125).animate(
                        CurvedAnimation(
                            parent: animation, curve: Curves.easeOutBack)),
                    child: const Icon(Icons.add_rounded),
                  ),
                  label: 'Close',
                  onPressed: () => pick(null),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _MenuItem extends StatelessWidget {
  const _MenuItem({
    required this.icon,
    required this.label,
    required this.caption,
    required this.filled,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String caption;
  final bool filled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final primary = theme.colorScheme.primary;
    final surface = theme.colorScheme.surface;
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Material(
              color: surface,
              elevation: 3,
              shadowColor: Colors.black54,
              borderRadius: BorderRadius.circular(14),
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: onTap,
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(label,
                          style: theme.textTheme.titleSmall
                              ?.copyWith(fontWeight: FontWeight.w700)),
                      const SizedBox(height: 1),
                      Text(caption,
                          style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant)),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Material(
              color: filled ? primary : surface,
              elevation: 3,
              shadowColor: Colors.black54,
              shape: const CircleBorder(),
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: onTap,
                child: SizedBox(
                  width: 48,
                  height: 48,
                  child: Icon(icon,
                      size: 24, color: filled ? Colors.black : primary),
                ),
              ),
            ),
            // Line the circles up with the middle of the Add trip pill.
            const SizedBox(width: 4),
          ],
        ),
      ),
    );
  }
}
