import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The steps Optimize really takes, in order (board UX-7b). Each one
/// ticks off when the run gets past it in TripNotifier.
enum OptimizeStep { read, group, route, compare }

/// Below this an Optimize reads as instant: the button's own spinner is
/// enough, and a panel that flashes up and away would only distract.
const optimizeBlink = Duration(milliseconds: 1500);

/// A running Optimize: its day, when it was tapped, and how many of
/// [OptimizeStep] are done. Null while none runs.
class OptimizeProgress {
  const OptimizeProgress({
    required this.day,
    required this.startedAt,
    this.done = 0,
    this.stops = 0,
    this.startLabel,
  });

  final DateTime day;
  final DateTime startedAt;

  /// Steps finished, 0 to [stepCount].
  final int done;

  /// The day's stops Optimize read (0 until it has).
  final int stops;

  /// Where the day starts, as the step line says it: "your stay",
  /// "where you are" or the stop's name.
  final String? startLabel;

  static int get stepCount => OptimizeStep.values.length;

  /// The step running now; null once all are done.
  OptimizeStep? get current =>
      done < stepCount ? OptimizeStep.values[done] : null;

  OptimizeProgress copyWith({int? done, int? stops, String? startLabel}) =>
      OptimizeProgress(
        day: day,
        startedAt: startedAt,
        done: done ?? this.done,
        stops: stops ?? this.stops,
        startLabel: startLabel ?? this.startLabel,
      );

  /// The line for [step]: what it found once done, what it does while it
  /// runs (with "…").
  String lineFor(OptimizeStep step) {
    final running = step.index >= done;
    final line = switch (step) {
      OptimizeStep.read => running || stops == 0
          ? 'Reading the day’s stops'
          : '$stops ${stops == 1 ? 'stop' : 'stops'} read'
              '${startLabel == null ? '' : ', starting from $startLabel'}',
      OptimizeStep.group => 'Grouping places that sit close together',
      OptimizeStep.route => 'Finding the shortest way between them',
      OptimizeStep.compare => 'Comparing it with your own order',
    };
    return step == current ? '$line…' : line;
  }
}

/// The Optimize run in progress, for the wait panel (board UX-7b). Set
/// from the tap, advanced by TripNotifier, cleared when the run ends.
final optimizeProgressProvider =
    StateProvider<OptimizeProgress?>((ref) => null);
