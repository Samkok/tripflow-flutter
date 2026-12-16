import 'package:flutter/widgets.dart';

/// Was a faint wireframe globe behind many screens. The Lines look
/// (decided 2026-12-15, replacing the old look in one go) has plain
/// surfaces, so it draws nothing now; each screen drops the call when it
/// moves to Lines in its plan step. The globe's drawing is in git history.
class RotatingGlobeBackground extends StatelessWidget {
  const RotatingGlobeBackground({super.key, this.animate = true});

  /// Inert, kept so the call sites compile unchanged.
  final bool animate;

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
