import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:voyza/main.dart' show Bootstrap;
import 'package:voyza/screens/main_screen.dart';
import 'package:voyza/core/lines.dart';
import 'package:voyza/providers/location_provider.dart'
    show initialSyncCompleteProvider;

class SplashScreen extends ConsumerStatefulWidget {
  const SplashScreen({super.key});

  @override
  ConsumerState<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends ConsumerState<SplashScreen> {
  @override
  void initState() {
    super.initState();
    _initializeApp();
  }

  Future<void> _initializeApp() async {
    // Wait for the bootstrap future from main.dart (dotenv,
    // SharedPreferences, Hive, Supabase, LocationRepository). Splash is the
    // first route, so awaiting here keeps every downstream screen safe to
    // touch any of those services.
    //
    // Add a minimum delay so the logo doesn't flash on a hot restart where
    // bootstrap completes in <50ms — skipped entirely when there's no
    // cached Hive data (i.e. fresh install — bootstrap is the slow path
    // anyway).
    final minDelay = Bootstrap.hasCachedLocations
        ? Duration.zero
        : const Duration(milliseconds: 500);

    await Future.wait([
      Bootstrap.future.catchError((_) {
        // Bootstrap failed (e.g. dotenv missing, Hive corrupted beyond
        // recovery). Surface a debugPrint and proceed to navigate anyway —
        // downstream screens will show their own errors. Without this catch
        // the user is stranded on the splash forever.
      }),
      Future.delayed(minDelay),
    ]);

    if (!mounted) return;

    // Seed initialSyncCompleteProvider so the map screen's sync overlay
    // doesn't flash for returning users whose Hive cache is already
    // populated. Previously done via ProviderScope.override in main.dart,
    // but the override required Hive to be open before runApp — which is
    // the ANR-prone work we just moved AFTER runApp.
    ref.read(initialSyncCompleteProvider.notifier).state =
        Bootstrap.hasCachedLocations;

    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (context) => const MainScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Board "B · splash": the route mark and VOYZA on blue (navy in dark),
    // a stripe of day colours along the bottom.
    final p = LinesPalette.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final stripe = dark
        ? [p.day(0), p.day(1), p.day(2), p.day(3), p.day(4)]
        : [p.day(0), p.accent, p.day(2), p.day(3), p.day(4)];
    return Scaffold(
      backgroundColor: dark ? p.surface : p.action,
      body: Stack(
        children: [
          Center(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 40),
              child: Semantics(
                label: 'VoyZa',
                excludeSemantics: true,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _RouteMark(dark: dark),
                    const SizedBox(height: 26),
                    Text(
                      'VOYZA',
                      style: LinesType.title(Colors.white, size: 64)
                          .copyWith(letterSpacing: 3.8, height: 60 / 64),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: 10,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final c in stripe) Expanded(child: ColoredBox(color: c)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The route mark: a line from "you are here" through stops 1 and 2 to the
/// last stop, 3. 220 × 200, as on the board.
class _RouteMark extends StatelessWidget {
  const _RouteMark({required this.dark});

  final bool dark;

  static const _navy = Color(0xFF0F1F33);
  static const _blue = Color(0xFF1A6FDC);

  @override
  Widget build(BuildContext context) {
    final line = dark ? _blue : Colors.white;
    final num = dark ? const Color(0xFF6FAEFF) : _blue;
    Widget stop(double x, double y, String n,
        {double r = 17, Color fill = Colors.white, Color? ring, Color? text}) {
      return Positioned(
        left: x - r,
        top: y - r,
        width: r * 2,
        height: r * 2,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: fill,
            shape: BoxShape.circle,
            border: ring == null ? null : Border.all(color: ring, width: 4),
          ),
          child: Center(
            child: Text(
              n,
              style: LinesType.heading(text ?? num, size: r == 17 ? 22 : 24)
                  .copyWith(height: 1),
            ),
          ),
        ),
      );
    }

    return SizedBox(
      width: 220,
      height: 200,
      child: Stack(
        children: [
          Positioned.fill(
            child: CustomPaint(painter: _RouteLinePainter(line, dark)),
          ),
          stop(128, 128, '1', ring: num),
          stop(168, 74, '2', ring: num),
          stop(84, 38, '3',
              r: 19,
              fill: dark ? Colors.white : _navy,
              text: dark ? _navy : Colors.white),
        ],
      ),
    );
  }
}

class _RouteLinePainter extends CustomPainter {
  const _RouteLinePainter(this.line, this.dark);

  final Color line;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    // The board's SVG path, its smooth curves written out.
    final path = Path()
      ..moveTo(34, 168)
      ..cubicTo(80, 150, 110, 150, 128, 128)
      ..cubicTo(146, 106, 170, 92, 168, 74)
      ..cubicTo(166, 56, 120, 46, 84, 38);
    canvas.drawPath(
      path,
      Paint()
        ..color = line
        ..style = PaintingStyle.stroke
        ..strokeWidth = 7
        ..strokeCap = StrokeCap.round,
    );
    // You are here: a disc with a navigation arrow.
    canvas.drawCircle(const Offset(34, 168), 17,
        Paint()..color = dark ? const Color(0xFF1A6FDC) : Colors.white);
    final arrow = Path()
      ..moveTo(26, 168)
      ..lineTo(44, 160)
      ..lineTo(36, 178)
      ..lineTo(34, 170)
      ..close();
    canvas.drawPath(
        arrow, Paint()..color = dark ? Colors.white : const Color(0xFF1A6FDC));
  }

  @override
  bool shouldRepaint(_RouteLinePainter old) =>
      old.line != line || old.dark != dark;
}
