import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/lines.dart';
import '../providers/optimize_progress_provider.dart';
import '../utils/trip_dates.dart';

/// Board UX-7b: while [day] is being optimized and the wait is longer than
/// a blink ([optimizeBlink]), the real steps, ticked off as they finish.
/// Until then, and for any other day, [fallback] (the button with its own
/// spinner) stays, so a quick Optimize never flashes a panel.
///
/// [compact] fits the folded map sheet's one row of buttons: the step
/// running now over a thin bar of how far along it is.
class OptimizeWaitPanel extends ConsumerStatefulWidget {
  const OptimizeWaitPanel({
    super.key,
    required this.day,
    required this.color,
    required this.fallback,
    this.dayLabel,
    this.compact = false,
    this.margin = EdgeInsets.zero,
  });

  final DateTime day;

  /// "Day 3" or "Apr 16", as the screen names the day.
  final String? dayLabel;

  /// The day's colour: the edge, the bar and the ticks.
  final Color color;
  final Widget fallback;
  final bool compact;
  final EdgeInsets margin;

  @override
  ConsumerState<OptimizeWaitPanel> createState() => _OptimizeWaitPanelState();
}

class _OptimizeWaitPanelState extends ConsumerState<OptimizeWaitPanel> {
  Timer? _timer;
  DateTime? _timing;
  bool _shown = false;

  /// Starts the blink timer once per run; past it the panel shows.
  void _track(OptimizeProgress? run) {
    final started = run?.startedAt;
    if (started == _timing) return;
    _timer?.cancel();
    _timing = started;
    _shown = false;
    if (started == null) return;
    final left = optimizeBlink - DateTime.now().difference(started);
    if (left <= Duration.zero) {
      _shown = true;
      return;
    }
    _timer = Timer(left, () {
      if (mounted) setState(() => _shown = true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final run = ref.watch(optimizeProgressProvider);
    final mine = run != null && dayKey(run.day) == dayKey(widget.day);
    _track(mine ? run : null);
    if (!mine || !_shown) return widget.fallback;
    final p = LinesPalette.of(context);
    final box = widget.compact ? _compact(p, run) : _full(p, run);
    return Padding(
      padding: widget.margin,
      child: Semantics(liveRegion: true, container: true, child: box),
    );
  }

  String _stepOf(OptimizeProgress run) =>
      '${(run.done + 1).clamp(1, OptimizeProgress.stepCount)} OF '
      '${OptimizeProgress.stepCount}';

  Widget _bar(OptimizeProgress run, double height) => LinearProgressIndicator(
        value: run.done / OptimizeProgress.stepCount,
        minHeight: height,
        color: widget.color,
        backgroundColor: widget.color.withValues(alpha: 0.2),
        borderRadius: BorderRadius.circular(height / 2),
      );

  Widget _full(LinesPalette p, OptimizeProgress run) {
    final label = widget.dayLabel;
    return Container(
      key: const ValueKey('optimize-wait-panel'),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      decoration: BoxDecoration(
        color: p.surface,
        border: Border.all(color: widget.color, width: 2),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label == null
                      ? 'Putting the day in order'
                      : 'Putting $label in order',
                  style: LinesType.heading(p.ink, size: 18),
                ),
              ),
              Text(_stepOf(run), style: LinesType.eyebrow(p.quiet, size: 12)),
            ],
          ),
          const SizedBox(height: 8),
          _bar(run, 6),
          for (final step in OptimizeStep.values) ...[
            const SizedBox(height: 9),
            _StepLine(
              state: step.index < run.done
                  ? _StepState.done
                  : step == run.current
                      ? _StepState.now
                      : _StepState.waiting,
              text: run.lineFor(step),
              color: widget.color,
            ),
          ],
        ],
      ),
    );
  }

  Widget _compact(LinesPalette p, OptimizeProgress run) {
    final step = run.current;
    return Container(
      key: const ValueKey('optimize-wait-row'),
      height: 48,
      decoration: BoxDecoration(
        color: p.surface,
        border: Border.all(color: widget.color, width: 2),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Column(
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  _Spinner(color: widget.color, size: 18),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      step == null ? 'Drawing the route…' : run.lineFor(step),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: LinesType.body(p.ink,
                          size: 14, weight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
          ),
          _bar(run, 4),
        ],
      ),
    );
  }
}

enum _StepState { done, now, waiting }

/// One step: a filled tick once done, a spinner while running, an empty
/// ring while it waits (board UX-7b).
class _StepLine extends StatelessWidget {
  const _StepLine(
      {required this.state, required this.text, required this.color});

  final _StepState state;
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    final Widget mark = switch (state) {
      _StepState.done => Container(
          width: 22,
          height: 22,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          child: Icon(Icons.check_rounded, size: 15, color: p.onDay(color)),
        ),
      _StepState.now => _Spinner(color: color, size: 22),
      _StepState.waiting => Container(
          width: 22,
          height: 22,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: p.rule, width: 2),
          ),
        ),
    };
    final now = state == _StepState.now;
    return Row(
      children: [
        mark,
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: LinesType.body(now ? p.ink : p.quiet,
                size: 15, weight: now ? FontWeight.w600 : FontWeight.w400),
          ),
        ),
      ],
    );
  }
}

class _Spinner extends StatelessWidget {
  const _Spinner({required this.color, required this.size});
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => SizedBox.square(
        dimension: size,
        child: Padding(
          padding: const EdgeInsets.all(2),
          child: CircularProgressIndicator(
            strokeWidth: size > 20 ? 3 : 2.4,
            color: color,
            backgroundColor: color.withValues(alpha: 0.2),
          ),
        ),
      );
}
