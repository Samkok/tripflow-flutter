import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// One stop in a day's list that another stop of the same day can be
/// dropped on (flow plan, step 3: drag to reorder). A stop coming from
/// above lands after this one, from below before it; a line shows where
/// while it hovers. Stops from other days are left to the day's own drop
/// target (moving between days works as before).
class StopReorderTarget<T extends Object> extends StatelessWidget {
  const StopReorderTarget({
    super.key,
    required this.index,
    required this.indexOf,
    required this.onMove,
    required this.child,
    this.enabled = true,
  });

  /// This stop's position in the list as shown.
  final int index;

  /// A dragged stop's position in the same list; -1 when it is not there.
  final int Function(T data) indexOf;

  /// Called on drop: [after] is true when the stop goes after this one.
  final void Function(T data, {required bool after}) onMove;

  final Widget child;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    if (!enabled) return child;
    final line = Theme.of(context).colorScheme.primary;
    return DragTarget<T>(
      onWillAcceptWithDetails: (d) {
        final from = indexOf(d.data);
        return from >= 0 && from != index;
      },
      onAcceptWithDetails: (d) {
        HapticFeedback.lightImpact();
        onMove(d.data, after: indexOf(d.data) < index);
      },
      builder: (context, candidates, _) {
        final hovering = candidates.isNotEmpty;
        final data = hovering ? candidates.first : null;
        final after = data != null && indexOf(data) < index;
        Widget bar(bool show) => AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              height: show ? 4 : 0,
              margin: EdgeInsets.symmetric(vertical: show ? 3 : 0),
              decoration: BoxDecoration(
                color: line,
                borderRadius: BorderRadius.circular(2),
              ),
            );
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            bar(hovering && !after),
            child,
            bar(hovering && after),
          ],
        );
      },
    );
  }
}

/// The handle a stop is dragged by on the map's list. [label] names the
/// stop on the card that follows the finger.
class StopDragHandle<T extends Object> extends StatelessWidget {
  const StopDragHandle({
    super.key,
    required this.data,
    required this.label,
    this.onDragStarted,
    this.onDragEnded,
    this.onDragUpdate,
  });

  final T data;
  final String label;
  final VoidCallback? onDragStarted;
  final VoidCallback? onDragEnded;

  /// Where the finger is, on screen, while the stop is carried.
  final ValueChanged<Offset>? onDragUpdate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyMedium?.color?.withValues(alpha: 0.5);
    final icon = Icon(Icons.drag_indicator, size: 22, color: muted);
    return Draggable<T>(
      data: data,
      onDragStarted: () {
        HapticFeedback.mediumImpact();
        onDragStarted?.call();
      },
      onDragUpdate:
          onDragUpdate == null ? null : (d) => onDragUpdate!(d.globalPosition),
      onDragEnd: (_) => onDragEnded?.call(),
      feedback: Material(
        color: Colors.transparent,
        child: Container(
          constraints: const BoxConstraints(maxWidth: 260),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: theme.cardColor,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: theme.colorScheme.primary, width: 1.5),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.4),
                blurRadius: 16,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleSmall
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
        ),
      ),
      childWhenDragging: Opacity(opacity: 0.35, child: icon),
      child: Tooltip(
        message: 'Drag to change the order',
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
          child: icon,
        ),
      ),
    );
  }
}

/// How far a list scrolls in one 16 ms tick while a stop is carried at
/// screen height [y] over a list spanning [top]..[bottom]: nothing in the
/// middle, up to [maxStep] px in the [zone] at either end, faster the
/// deeper the finger goes. Negative scrolls up.
double dragScrollStep(double y,
    {required double top,
    required double bottom,
    double zone = 130,
    double maxStep = 16}) {
  if (y < top + zone) {
    return -maxStep * ((top + zone - y) / zone).clamp(0.0, 1.0);
  }
  if (y > bottom - zone) {
    return maxStep * ((y - (bottom - zone)) / zone).clamp(0.0, 1.0);
  }
  return 0;
}
