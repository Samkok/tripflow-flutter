import 'package:flutter/material.dart';

/// A soft colored halo drawn behind [child] to make a primary affordance
/// stand out — e.g. the share-route FAB or the New Trip button. Circular by
/// default (sized to a FAB); pass [shape]/[borderRadius] for a rounded rect.
///
/// STATIC by design. This replaced a pulsing version (the blurred shadow
/// animated between [minBlur]/[maxBlur] for ~20 s after every mount).
/// Measured on the simulator, a single pulsing glow held the whole app at
/// ~46 fps / ~60 % CPU with ~7 ms of raster per frame — re-blurring a large
/// shadow every vsync on top of the screen's backdrop blurs — and it
/// restarted on every screen open. A fixed halo at the midpoint of the old
/// range keeps the emphasis and costs one rasterization.
///
/// The min/max parameters are kept so call-site tuning still means the same
/// thing: the halo sits at the midpoint of each range.
class StaticGlow extends StatelessWidget {
  final Widget child;
  final Color glowColor;
  final BoxShape shape;
  final BorderRadius? borderRadius;
  final double minBlur;
  final double maxBlur;
  final double maxSpread;
  final double minAlpha;
  final double maxAlpha;

  const StaticGlow({
    super.key,
    required this.child,
    required this.glowColor,
    this.shape = BoxShape.circle,
    this.borderRadius,
    this.minBlur = 10,
    this.maxBlur = 34,
    this.maxSpread = 7,
    this.minAlpha = 0.45,
    this.maxAlpha = 0.95,
  });

  /// The Lines look (decided 2026-12-15) draws no halos: emphasis comes
  /// from black or day-coloured fills. So this shows [child] alone; each
  /// screen drops the wrapper as it moves to Lines in its plan step.
  @override
  Widget build(BuildContext context) => child;
}
