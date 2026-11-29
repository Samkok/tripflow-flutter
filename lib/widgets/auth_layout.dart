import 'package:flutter/material.dart';

import '../screens/login_screen.dart';
import '../screens/signup_screen.dart';
import 'rotating_globe_background.dart';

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

/// The page both account screens share: the globe, a close button, the
/// VoyZa tile with a title and one line, the Sign in / Create account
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

  /// Links, ticks and focus rings on these pages. The app's cyan is too
  /// pale for text on white (under 2:1), so light mode uses a deeper blue
  /// from the logo; the main button keeps the cyan.
  static const _lightAccent = Color(0xFF1569C7);

  @override
  Widget build(BuildContext context) {
    final base = Theme.of(context);
    final theme = base.brightness == Brightness.light
        ? base.copyWith(
            colorScheme: base.colorScheme.copyWith(primary: _lightAccent))
        : base;
    return Theme(data: theme, child: _page(context, theme));
  }

  Widget _page(BuildContext context, ThemeData theme) {
    return Stack(
      children: [
        Positioned.fill(
          child: ColoredBox(
            color: theme.scaffoldBackgroundColor,
            child: const RotatingGlobeBackground(),
          ),
        ),
        Scaffold(
          backgroundColor: Colors.transparent,
          // Tap outside a field to close the keyboard. Translucent so the
          // fields and buttons still get their own taps first.
          body: GestureDetector(
            onTap: () => FocusScope.of(context).unfocus(),
            behavior: HitTestBehavior.translucent,
            child: SafeArea(
              child: Stack(
                children: [
                  Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 440),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const Center(child: _BrandTile()),
                            const SizedBox(height: 16),
                            Text(
                              title,
                              key: const Key('auth-title'),
                              textAlign: TextAlign.center,
                              style: theme.textTheme.headlineMedium?.copyWith(
                                fontSize: 28,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.4,
                                color: theme.colorScheme.onSurface,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              subtitle,
                              textAlign: TextAlign.center,
                              style: theme.textTheme.bodyLarge?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                                height: 1.35,
                              ),
                            ),
                            const SizedBox(height: 20),
                            AuthModeSwitch(
                              mode: mode,
                              enabled: switchEnabled,
                              onSwitch: (to) =>
                                  AuthRoutes.switchTo(context, to),
                            ),
                            const SizedBox(height: 20),
                            ...children,
                          ],
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    top: 4,
                    right: 4,
                    child: IconButton(
                      icon: const Icon(Icons.close_rounded),
                      tooltip: closeTooltip,
                      onPressed: onClose,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// The VoyZa app tile, lifted on a soft glow of its own blue.
class _BrandTile extends StatelessWidget {
  const _BrandTile();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 64,
      height: 64,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(15),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF1978DF).withValues(alpha: 0.35),
            blurRadius: 24,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Image.asset('assets/images/logo.png', width: 64, height: 64),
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
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final track = theme.colorScheme.onSurface.withValues(alpha: 0.07);
    final thumb = dark ? const Color(0xFF33435A) : Colors.white;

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
            child: Center(
              child: AnimatedDefaultTextStyle(
                duration: _slide,
                style: theme.textTheme.titleSmall!.copyWith(
                  fontSize: 15,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                  color: selected
                      ? theme.colorScheme.onSurface
                      : theme.colorScheme.onSurfaceVariant,
                ),
                child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
            ),
          ),
        ),
      );
    }

    return Opacity(
      opacity: widget.enabled ? 1 : 0.6,
      child: Container(
        height: 48,
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: track,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Stack(
          children: [
            AnimatedAlign(
              duration: _slide,
              curve: Curves.easeOutCubic,
              alignment: _shown == AuthMode.signIn
                  ? Alignment.centerLeft
                  : Alignment.centerRight,
              child: FractionallySizedBox(
                widthFactor: 0.5,
                heightFactor: 1,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: thumb,
                    borderRadius: BorderRadius.circular(10),
                    boxShadow: [
                      BoxShadow(
                        color:
                            Colors.black.withValues(alpha: dark ? 0.25 : 0.08),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Row(
              children: [
                label(AuthMode.signIn, 'Sign in'),
                label(AuthMode.signUp, 'Create account'),
              ],
            ),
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
    final theme = Theme.of(context);
    final line = theme.colorScheme.onSurface.withValues(alpha: 0.12);
    return Row(
      children: [
        Expanded(child: Divider(color: line, height: 1)),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Text(
            text,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.2,
            ),
          ),
        ),
        Expanded(child: Divider(color: line, height: 1)),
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
    return SizedBox(
      height: 52,
      child: ElevatedButton(
        onPressed: loading ? null : onPressed,
        style: ElevatedButton.styleFrom(
          elevation: 0,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          textStyle: Theme.of(context)
              .textTheme
              .titleMedium
              ?.copyWith(fontSize: 16, fontWeight: FontWeight.w700),
        ),
        child: loading
            ? const SizedBox.square(
                dimension: 22,
                child: CircularProgressIndicator(strokeWidth: 2.5),
              )
            : Text(label),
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
    final theme = Theme.of(context);
    final primary = theme.colorScheme.primary;
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: progress),
              duration: const Duration(milliseconds: 350),
              builder: (_, v, __) => LinearProgressIndicator(
                value: v,
                minHeight: 5,
                color: primary,
                backgroundColor: primary.withValues(alpha: 0.15),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            stage,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}
