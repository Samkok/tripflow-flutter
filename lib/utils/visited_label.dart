import 'package:voyza/models/location_model.dart';

/// What a visited stop says under its name on the day's line (board
/// App-11): "Visited 09:34".
///
/// The time is shown only when the tick happened on a day the stop is
/// planned for. A stop ticked the next morning, or one ticked before the
/// app kept the moment ([LocationModel.doneAt] null), just says "Visited":
/// the moment of a late tick is not when the place was seen.
String visitedLabel(LocationModel stop, String Function(int minute) clock) {
  final at = stop.doneAt?.toLocal();
  if (at == null || !stop.isActiveOnDate(at)) return 'Visited';
  return 'Visited ${clock(at.hour * 60 + at.minute)}';
}
