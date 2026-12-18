import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../core/lines.dart';

/// What the person started on the paywall.
enum PurchaseKind { subscribe, trial, restore }

/// Where a purchase is: in the store's own window, being turned on in the
/// app, or done.
enum PurchaseStep { store, unlocking, done }

/// The store this device buys through, as people know it.
String get purchaseStoreName => defaultTargetPlatform == TargetPlatform.android
    ? 'Google Play'
    : 'App Store';

/// While a purchase or a restore runs (Sam, 2026-12-18: say that it is
/// being processed): the steps, ticked off as they finish, over a bar, and
/// a last "YOU'RE PRO" before the paywall closes. Covers the paywall so
/// nothing on it can be tapped twice.
class PurchaseProgressPanel extends StatelessWidget {
  const PurchaseProgressPanel({
    super.key,
    required this.kind,
    required this.step,
    String? store,
  }) : store = store ?? '';

  final PurchaseKind kind;
  final PurchaseStep step;

  /// "App Store" or "Google Play"; empty takes [purchaseStoreName].
  final String store;

  String get _store => store.isEmpty ? purchaseStoreName : store;

  String get _title => switch ((kind, step)) {
        (PurchaseKind.trial, PurchaseStep.done) => 'Your free trial is on',
        (_, PurchaseStep.done) => "You're Pro",
        (PurchaseKind.subscribe, _) => 'Processing your payment',
        (PurchaseKind.trial, _) => 'Starting your free trial',
        (PurchaseKind.restore, _) => 'Restoring your purchases',
      };

  /// The two steps' lines, as they read while waiting or running, and
  /// once done.
  (String, String) get _storeLine => switch (kind) {
        PurchaseKind.restore => (
            'Looking for your purchases in the $_store',
            'Found in the $_store',
          ),
        _ => ('Waiting for the $_store', 'Confirmed by the $_store'),
      };

  (String, String) get _unlockLine => switch (kind) {
        PurchaseKind.subscribe => ('Turning on Pro', 'Pro is on'),
        PurchaseKind.trial => ('Turning on your trial', 'Your trial is on'),
        PurchaseKind.restore => ('Turning Pro back on', 'Pro is back on'),
      };

  String? get _note => switch (step) {
        PurchaseStep.store => kind == PurchaseKind.restore
            ? 'Keep the app open, this takes a few seconds.'
            : 'Finish in the $_store window. Keep the app open.',
        PurchaseStep.unlocking =>
          'Almost there. Keep the app open, this takes a few seconds.',
        PurchaseStep.done => null,
      };

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    final storeState = step == PurchaseStep.store ? _Mark.now : _Mark.done;
    final unlockState = switch (step) {
      PurchaseStep.store => _Mark.waiting,
      PurchaseStep.unlocking => _Mark.now,
      PurchaseStep.done => _Mark.done,
    };
    final (storeNow, storeDone) = _storeLine;
    final (unlockNow, unlockDone) = _unlockLine;
    final note = _note;

    return ColoredBox(
      color: p.surface,
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Semantics(
                liveRegion: true,
                container: true,
                child: Container(
                  key: const ValueKey('purchase-progress'),
                  padding: const EdgeInsets.fromLTRB(20, 20, 20, 22),
                  decoration: BoxDecoration(
                    color: p.surface,
                    border: Border.all(color: p.ink, width: 2),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text('VOYZA PRO',
                          style: LinesType.eyebrow(p.actionText, size: 12)),
                      const SizedBox(height: 4),
                      Text(
                        _title.toUpperCase(),
                        key: const ValueKey('purchase-progress-title'),
                        style: LinesType.title(p.ink, size: 30)
                            .copyWith(height: 0.95),
                      ),
                      const SizedBox(height: 16),
                      // Unknown length while the store has it; then how far.
                      LinearProgressIndicator(
                        value: switch (step) {
                          PurchaseStep.store => null,
                          PurchaseStep.unlocking => 0.66,
                          PurchaseStep.done => 1,
                        },
                        minHeight: 6,
                        color: p.action,
                        backgroundColor: p.paleStrong,
                        borderRadius: BorderRadius.circular(3),
                      ),
                      const SizedBox(height: 14),
                      _StepLine(
                        key: const ValueKey('purchase-step-store'),
                        mark: storeState,
                        text: storeState == _Mark.done ? storeDone : storeNow,
                      ),
                      const SizedBox(height: 10),
                      _StepLine(
                        key: const ValueKey('purchase-step-unlock'),
                        mark: unlockState,
                        text:
                            unlockState == _Mark.done ? unlockDone : unlockNow,
                      ),
                      if (note != null) ...[
                        const SizedBox(height: 16),
                        Text(note,
                            key: const ValueKey('purchase-progress-note'),
                            style: LinesType.body(p.quiet, size: 13)),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

enum _Mark { done, now, waiting }

/// A filled tick once done, a spinner while running, an empty ring while
/// it waits (the Optimize wait's marks).
class _StepLine extends StatelessWidget {
  const _StepLine({super.key, required this.mark, required this.text});

  final _Mark mark;
  final String text;

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    final Widget icon = switch (mark) {
      _Mark.done => Container(
          width: 24,
          height: 24,
          decoration: BoxDecoration(color: p.action, shape: BoxShape.circle),
          child: Icon(Icons.check_rounded, size: 16, color: p.onAction),
        ),
      _Mark.now => SizedBox.square(
          dimension: 24,
          child: Padding(
            padding: const EdgeInsets.all(2),
            child: CircularProgressIndicator(
              strokeWidth: 3,
              color: p.action,
              backgroundColor: p.paleStrong,
            ),
          ),
        ),
      _Mark.waiting => Container(
          width: 24,
          height: 24,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: p.rule, width: 2),
          ),
        ),
    };
    final now = mark == _Mark.now;
    return Row(
      children: [
        icon,
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            text,
            style: LinesType.body(mark == _Mark.waiting ? p.quiet : p.ink,
                size: 16, weight: now ? FontWeight.w600 : FontWeight.w400),
          ),
        ),
      ],
    );
  }
}
