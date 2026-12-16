import 'package:flutter/material.dart';

import '../screens/login_screen.dart';
import '../screens/signup_screen.dart';
import '../core/lines.dart';

/// The two faces of the account screens.
enum AuthMode { signIn, signUp }

/// Moving between the account screens (Sign in, Create account, Forgot
/// password) without stacking them.
///
/// Each of those screens marks its own route ([mark]). [switchTo] then shows
/// the requested screen in place of every account screen on top of the
/// stack, and keeps whatever opened them underneath (Settings, a sheet, the
/// app). An account screen that was the first screen stays the first one,
/// so "Continue as guest" and the close button still behave as on a root.
///
/// The old links popped back instead: Create account opened from Settings
/// "went to Sign in" by returning to Settings.
abstract final class AuthRoutes {
  static final _marked = Expando<bool>('authRoute');

  /// Call from an account screen's didChangeDependencies.
  static void mark(BuildContext context) {
    final route = ModalRoute.of(context);
    if (route != null) _marked[route] = true;
  }

  static bool isAuthRoute(Route<dynamic> route) => _marked[route] == true;

  static void switchTo(BuildContext context, AuthMode mode) {
    Navigator.of(context).pushAndRemoveUntil(
      PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 220),
        reverseTransitionDuration: const Duration(milliseconds: 180),
        pageBuilder: (_, __, ___) => mode == AuthMode.signIn
            ? const LoginScreen()
            : const SignupScreen(),
        transitionsBuilder: (_, animation, __, child) => FadeTransition(
          opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
          child: child,
        ),
      ),
      (route) => !isAuthRoute(route),
    );
  }
}

/// The page both account screens share (Lines board "B · Sign in"): a
/// back or close button with the three-stop route mark across from it, the
/// title in capitals with one line under it, the Sign in / Create account
/// switch, then the screen's own content. Kept to a phone column on
/// tablets.
class AuthScaffold extends StatelessWidget {
  const AuthScaffold({
    super.key,
    required this.mode,
    required this.title,
    required this.subtitle,
    required this.onClose,
    required this.closeTooltip,
    required this.children,
    this.switchEnabled = true,
  });

  final AuthMode mode;
  final String title;
  final String subtitle;
  final VoidCallback onClose;
  final String closeTooltip;
  final bool switchEnabled;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    // Opened over another screen: back. The first screen of the app: a
    // close that continues as a guest.
    final canPop = ModalRoute.of(context)?.canPop ?? false;
    return Scaffold(
      backgroundColor: p.surface,
      // Tap outside a field to close the keyboard. Translucent so the
      // fields and buttons still get their own taps first.
      body: GestureDetector(
        onTap: () => FocusScope.of(context).unfocus(),
        behavior: HitTestBehavior.translucent,
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 6, 20, 24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Transform.translate(
                          offset: const Offset(-10, 0),
                          child: IconButton(
                            icon: Icon(
                              canPop
                                  ? Icons.arrow_back_rounded
                                  : Icons.close_rounded,
                              color: p.ink,
                            ),
                            tooltip: closeTooltip,
                            onPressed: onClose,
                          ),
                        ),
                        const Spacer(),
                        const AuthRouteMark(),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Text(
                      title.toUpperCase(),
                      key: const Key('auth-title'),
                      style: LinesType.title(p.ink, size: 44),
                    ),
                    const SizedBox(height: 8),
                    Text(subtitle, style: LinesType.body(p.quiet, size: 15)),
                    const SizedBox(height: 18),
                    AuthModeSwitch(
                      mode: mode,
                      enabled: switchEnabled,
                      onSwitch: (to) => AuthRoutes.switchTo(context, to),
                    ),
                    const SizedBox(height: 18),
                    ...children,
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Three stops on a line, the last one filled: the app's route, small, as
/// the account pages' mark.
class AuthRouteMark extends StatelessWidget {
  const AuthRouteMark({super.key});

  static const _dot = 26.0;

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    Widget stop(int n) {
      final last = n == 3;
      return Container(
        width: _dot,
        height: _dot,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: last ? p.ink : p.surface,
          border: Border.all(color: last ? p.ink : p.actionLine, width: 3),
        ),
        child: Text('$n',
            style:
                LinesType.heading(last ? p.surface : p.actionText, size: 14)),
      );
    }

    return ExcludeSemantics(
      child: SizedBox(
        width: 150,
        height: _dot,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Positioned(
              left: 6,
              right: 6,
              child: Container(height: 4, color: p.actionLine),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [stop(1), stop(2), stop(3)],
            ),
          ],
        ),
      ),
    );
  }
}

/// "Sign in | Create account". The thumb slides to the tapped side first,
/// then the other screen fades in already showing it, so the two screens
/// read as one page with two tabs.
class AuthModeSwitch extends StatefulWidget {
  const AuthModeSwitch({
    super.key,
    required this.mode,
    required this.onSwitch,
    this.enabled = true,
  });

  final AuthMode mode;
  final ValueChanged<AuthMode> onSwitch;
  final bool enabled;

  @override
  State<AuthModeSwitch> createState() => _AuthModeSwitchState();
}

class _AuthModeSwitchState extends State<AuthModeSwitch> {
  static const _slide = Duration(milliseconds: 180);
  late AuthMode _shown = widget.mode;

  void _tap(AuthMode to) {
    if (!widget.enabled || to == _shown) return;
    setState(() => _shown = to);
    Future<void>.delayed(_slide, () {
      if (mounted) widget.onSwitch(to);
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);

    Widget label(AuthMode m, String text) {
      final selected = _shown == m;
      return Expanded(
        child: Semantics(
          button: true,
          selected: selected,
          child: GestureDetector(
            key: Key('auth-switch-${m.name}'),
            behavior: HitTestBehavior.opaque,
            onTap: () => _tap(m),
            child: AnimatedContainer(
              duration: _slide,
              curve: Curves.easeOut,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: selected ? p.action : p.surface,
                border: m == AuthMode.signUp
                    ? Border(left: BorderSide(color: p.ink, width: 2))
                    : null,
              ),
              child: Text(
                text.toUpperCase(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style:
                    LinesType.button(selected ? p.onAction : p.ink, size: 17),
              ),
            ),
          ),
        ),
      );
    }

    return Opacity(
      opacity: widget.enabled ? 1 : 0.6,
      child: Container(
        height: 44,
        decoration: BoxDecoration(
          border: Border.all(color: p.ink, width: 2),
          borderRadius: BorderRadius.circular(4),
        ),
        clipBehavior: Clip.antiAlias,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            label(AuthMode.signIn, 'Sign in'),
            label(AuthMode.signUp, 'Create account'),
          ],
        ),
      ),
    );
  }
}

/// A rule with a few words in it ("or with email").
class AuthDivider extends StatelessWidget {
  const AuthDivider(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    return Row(
      children: [
        Expanded(child: Container(height: 1, color: p.rule)),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Text(text.toUpperCase(),
              style: LinesType.eyebrow(p.quiet, size: 12)),
        ),
        Expanded(child: Container(height: 1, color: p.rule)),
      ],
    );
  }
}

/// The page's one main action, the height of the provider buttons.
class AuthPrimaryButton extends StatelessWidget {
  const AuthPrimaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.loading = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    return SizedBox(
      height: 52,
      child: ElevatedButton(
        onPressed: loading ? null : onPressed,
        style: ElevatedButton.styleFrom(
          elevation: 0,
          backgroundColor: p.action,
          foregroundColor: p.onAction,
          disabledBackgroundColor: p.action.withValues(alpha: 0.7),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
        ),
        child: loading
            ? SizedBox.square(
                dimension: 22,
                child: CircularProgressIndicator(
                    strokeWidth: 2.5, color: p.onAction),
              )
            : Text(label.toUpperCase(),
                style: LinesType.button(p.onAction, size: 18)),
      ),
    );
  }
}

/// Which step of signing in is running, under the main button: signing in
/// does real work (subscription, notifications, sync), so a slow network
/// should never read as a frozen app.
class AuthProgress extends StatelessWidget {
  const AuthProgress({super.key, required this.stage, required this.progress});

  final String stage;
  final double progress;

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TweenAnimationBuilder<double>(
            tween: Tween(end: progress),
            duration: const Duration(milliseconds: 350),
            builder: (_, v, __) => LinearProgressIndicator(
              value: v,
              minHeight: 4,
              color: p.actionLine,
              backgroundColor: p.rule,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            stage,
            textAlign: TextAlign.center,
            style: LinesType.body(p.quiet, size: 13),
          ),
        ],
      ),
    );
  }
}
