import 'dart:async';

import 'package:flutter/material.dart';

import '../core/lines.dart';
import '../services/analytics_service.dart';

/// Severity buckets for [AppToast]. Each maps to one accent color used
/// for the leading dot.
enum ToastKind { success, error, warning, info }

/// App-wide toast service that replaces `ScaffoldMessenger.showSnackBar`.
///
/// Lines look (2026-12-18): a dark slab with a strip in the kind's colour,
/// the message and its action in capitals ("UNDO"). It lives in the root
/// [Overlay], above sheets and dialogs.
///
/// It is placed where it covers no button you reach for next (Sam,
/// 2026-12-18): under a screen's [ToastAnchor] (the map: under its top
/// bars), at the top of the screen over a sheet or dialog, and elsewhere at
/// the bottom, above the keyboard, the home bar and, inside the tabs, the
/// tab bar ([ToastClearance]).
///
/// For its first half second it takes no touch: a tap already on its way
/// lands where it was aimed, and sends the toast away. After that, a tap on
/// it dismisses it and its action button acts.
///
/// Only one toast is shown at a time — calling any of the four type
/// helpers while a toast is visible replaces it. A plain toast stays 2.5
/// seconds, one with an action 4 seconds, unless the caller says.
///
/// Usage:
/// ```dart
/// AppToast.success(context, 'Saved');
/// AppToast.error(context, 'Could not connect');
/// AppToast.warning(context, 'Trial ends in 3 days');
/// AppToast.info(context, 'Tip: long-press to reorder');
/// ```
class AppToast {
  AppToast._();

  static OverlayEntry? _currentEntry;
  static _AppToastState? _currentState;

  static const Duration _defaultDuration = Duration(milliseconds: 2500);
  static const Duration _actionDuration = Duration(seconds: 4);

  static void success(BuildContext context, String message,
          {Duration? duration,
          String? actionLabel,
          VoidCallback? onAction,
          String? secondLabel,
          VoidCallback? onSecond}) =>
      _show(context, ToastKind.success, message, duration,
          actionLabel: actionLabel,
          onAction: onAction,
          secondLabel: secondLabel,
          onSecond: onSecond);

  static void error(BuildContext context, String message,
      {Duration? duration, String? actionLabel, VoidCallback? onAction}) {
    // Frustration signal: which screen errors land on (never the text).
    AnalyticsService.instance.errorShown();
    _show(context, ToastKind.error, message, duration,
        actionLabel: actionLabel, onAction: onAction);
  }

  static void warning(BuildContext context, String message,
          {Duration? duration, String? actionLabel, VoidCallback? onAction}) =>
      _show(context, ToastKind.warning, message, duration,
          actionLabel: actionLabel, onAction: onAction);

  static void info(BuildContext context, String message,
          {Duration? duration, String? actionLabel, VoidCallback? onAction}) =>
      _show(context, ToastKind.info, message, duration,
          actionLabel: actionLabel, onAction: onAction);

  /// Generic entry point if the caller already has a [ToastKind] in hand
  /// (e.g. derived from an enum/state). Prefer the type-specific helpers
  /// above when possible — they read more clearly at the call site.
  static void show(
    BuildContext context,
    ToastKind kind,
    String message, {
    Duration? duration,
    String? actionLabel,
    VoidCallback? onAction,
  }) =>
      _show(context, kind, message, duration,
          actionLabel: actionLabel, onAction: onAction);

  static void dismiss() {
    _currentState?.startReverse();
  }

  /// [actionLabel]/[onAction] add an inline text action (e.g. "Undo")
  /// between the message and the close button; tapping it runs the
  /// callback and dismisses the toast. Pair it with a longer [duration].
  /// [secondLabel]/[onSecond] add a second one after it ("Change", "Undo").
  static void _show(
    BuildContext context,
    ToastKind kind,
    String message,
    Duration? duration, {
    String? actionLabel,
    VoidCallback? onAction,
    String? secondLabel,
    VoidCallback? onSecond,
  }) {
    // The root navigator's own context (kept to toast after a sheet has
    // closed) has its overlay below it, not above: take the navigator's.
    final overlay = Overlay.maybeOf(context, rootOverlay: true) ??
        Navigator.maybeOf(context, rootNavigator: true)?.overlay;
    if (overlay == null) return;

    // If a toast is already on screen, snap it off so the new one can
    // take its slot without two overlapping.
    _currentEntry?.remove();
    _currentEntry = null;
    _currentState = null;

    // Where it goes: over a sheet or dialog, at the top; under a screen's
    // anchor when one is showing; else at the bottom, above the tab bar
    // when shown from inside the tabs.
    final overPopup = ModalRoute.of(context) is PopupRoute;
    final anchorBottom = overPopup ? null : _ToastAnchorState.visibleBottom();
    final clearance =
        context.getInheritedWidgetOfExactType<ToastClearance>()?.bottom ?? 0;

    late OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => _AppToast(
        atTop: overPopup,
        anchorBottom: anchorBottom,
        clearance: clearance,
        kind: kind,
        message: message,
        actionLabel: actionLabel,
        onAction: onAction,
        secondLabel: secondLabel,
        onSecond: onSecond,
        duration: duration ??
            (actionLabel != null || secondLabel != null
                ? _actionDuration
                : _defaultDuration),
        onRemove: () {
          if (identical(_currentEntry, entry)) {
            _currentEntry = null;
            _currentState = null;
          }
          entry.remove();
        },
        onMounted: (state) {
          if (identical(_currentEntry, entry)) {
            _currentState = state;
          }
        },
      ),
    );
    _currentEntry = entry;
    overlay.insert(entry);
  }
}

/// Marks a subtree with a bar along the bottom of the screen (the main
/// tab bar): a toast shown from inside it sits [bottom] higher, above the
/// bar, instead of covering it.
class ToastClearance extends InheritedWidget {
  const ToastClearance({super.key, required this.bottom, required super.child});

  final double bottom;

  @override
  bool updateShouldNotify(ToastClearance oldWidget) =>
      oldWidget.bottom != bottom;
}

/// Marks where toasts go on a screen whose top and bottom are both busy:
/// while it is on screen (its tab showing, its route on top), a toast
/// hangs just below it. The map puts one under its top bars.
class ToastAnchor extends StatefulWidget {
  const ToastAnchor({super.key});

  @override
  State<ToastAnchor> createState() => _ToastAnchorState();
}

class _ToastAnchorState extends State<ToastAnchor> {
  static final List<_ToastAnchorState> _live = [];

  /// The bottom edge, on screen, of the last anchor that is showing.
  static double? visibleBottom() {
    for (final a in _live.reversed) {
      if (!a.mounted || !TickerMode.of(a.context)) continue;
      final route = ModalRoute.of(a.context);
      if (route != null && !route.isCurrent) continue;
      final box = a.context.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) continue;
      return box.localToGlobal(Offset(0, box.size.height)).dy;
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    _live.add(this);
  }

  @override
  void dispose() {
    _live.remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox(height: 0);
}

class _AppToast extends StatefulWidget {
  final bool atTop;
  final double? anchorBottom;
  final double clearance;
  final ToastKind kind;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;
  final String? secondLabel;
  final VoidCallback? onSecond;
  final Duration duration;
  final VoidCallback onRemove;
  final void Function(_AppToastState state) onMounted;

  const _AppToast({
    required this.atTop,
    required this.anchorBottom,
    required this.clearance,
    required this.kind,
    required this.message,
    this.actionLabel,
    this.onAction,
    this.secondLabel,
    this.onSecond,
    required this.duration,
    required this.onRemove,
    required this.onMounted,
  });

  @override
  State<_AppToast> createState() => _AppToastState();
}

class _AppToastState extends State<_AppToast>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _opacity;
  late final Animation<Offset> _offset;
  Timer? _timer;
  bool _dismissed = false;

  /// False for the first half second: touches go through it.
  bool _armed = false;

  bool get _fromTop => widget.atTop || widget.anchorBottom != null;

  @override
  void initState() {
    super.initState();
    // 520 ms in: the slide takes the first 220, the rest is the grace
    // before it takes touches. Out is quick, so it steps aside at once.
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 520),
      reverseDuration: const Duration(milliseconds: 140),
    )..addStatusListener((status) {
        final armed = status == AnimationStatus.completed;
        if (armed != _armed && mounted) setState(() => _armed = armed);
      });
    final shown = CurvedAnimation(
      parent: _ctrl,
      curve: const Interval(0, 0.42, curve: Curves.easeOut),
      reverseCurve: Curves.easeIn,
    );
    _opacity = shown;
    _offset = Tween<Offset>(
      begin: Offset(0, _fromTop ? -0.5 : 0.5),
      end: Offset.zero,
    ).animate(shown);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      widget.onMounted(this);
      _ctrl.forward();
      _timer = Timer(widget.duration, startReverse);
    });
  }

  void startReverse() {
    if (_dismissed || !mounted) return;
    _dismissed = true;
    _timer?.cancel();
    _ctrl.reverse().whenComplete(() {
      if (mounted) widget.onRemove();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _ctrl.dispose();
    super.dispose();
  }

  /// The strip's colour: the day colours green / red / amber, the accent
  /// for info.
  Color _kindColor(LinesPalette p) => switch (widget.kind) {
        ToastKind.success => p.day(2),
        ToastKind.error => p.day(0),
        ToastKind.warning => p.day(3),
        ToastKind.info => p.accent,
      };

  IconData get _kindIcon => switch (widget.kind) {
        ToastKind.success => Icons.check_rounded,
        ToastKind.error => Icons.error_outline_rounded,
        ToastKind.warning => Icons.warning_amber_rounded,
        ToastKind.info => Icons.info_outline_rounded,
      };

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    final media = MediaQuery.of(context);
    final double? top;
    final double? bottom;
    if (widget.anchorBottom != null) {
      top = widget.anchorBottom! + 8;
      bottom = null;
    } else if (widget.atTop) {
      top = media.viewPadding.top + 8;
      bottom = null;
    } else {
      // Above the keyboard when it is up; otherwise above the home bar
      // and, inside the tabs, the tab bar.
      final keyboard = media.viewInsets.bottom;
      top = null;
      bottom = keyboard > 0
          ? keyboard + 10
          : media.viewPadding.bottom + widget.clearance + 10;
    }
    // Inverted: ink slab, surface text (navy on light, pale on dark).
    final slab = p.ink;
    final onSlab = p.surface;

    final content = ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: ColoredBox(
        color: slab,
        child: Stack(
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 52),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 6, 6, 6),
                child: Row(
                  children: [
                    Icon(_kindIcon, size: 20, color: onSlab),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        widget.message,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: LinesType.body(onSlab,
                            size: 15, weight: FontWeight.w500),
                      ),
                    ),
                    for (final (label, action) in [
                      (widget.actionLabel, widget.onAction),
                      (widget.secondLabel, widget.onSecond),
                    ])
                      if (label != null)
                        TextButton(
                          onPressed: () {
                            action?.call();
                            startReverse();
                          },
                          style: TextButton.styleFrom(
                            foregroundColor: onSlab,
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            minimumSize: const Size(44, 44),
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(4)),
                            textStyle: LinesType.button(onSlab, size: 16),
                          ),
                          child: Text(label.toUpperCase()),
                        ),
                  ],
                ),
              ),
            ),
            // The kind's strip down the left edge.
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: 6,
              child: ColoredBox(color: _kindColor(p)),
            ),
          ],
        ),
      ),
    );

    // 16 in from the sides, like the map's bars.
    return Positioned(
      left: 16,
      right: 16,
      top: top,
      bottom: bottom,
      child: FadeTransition(
        opacity: _opacity,
        child: SlideTransition(
          position: _offset,
          child: Semantics(
            container: true,
            liveRegion: true,
            onDismiss: startReverse,
            child: Material(
              type: MaterialType.transparency,
              child: _armed
                  // Seen: a tap on it dismisses it; its action acts.
                  ? GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: startReverse,
                      child: content,
                    )
                  // Just shown: a tap already on its way goes through to
                  // what is under it, and the toast steps aside.
                  : Listener(
                      behavior: HitTestBehavior.translucent,
                      onPointerDown: (_) => startReverse(),
                      child: IgnorePointer(child: content),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
