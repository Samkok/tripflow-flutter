import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart';

import '../utils/trip_invite_link.dart';
import '../utils/trip_share_link.dart';

/// Opens the copy flow for a share code that arrived through a link.
/// Returns true when it took the request (the wizard is on screen), false
/// to keep the code for later — nobody is signed in yet.
typedef TripCopyLinkHandler = bool Function(String shareCode);

/// Opens the join sheet for an invite token that arrived through a link.
/// Returns true when it took the request, false to keep the token for
/// after a sign-in.
typedef TripJoinLinkHandler = bool Function(String token);

/// Listens for trip links and hands them to the app once the app can show
/// something: copy links (`https://voyza.xtremon.com/c/<CODE>`,
/// `voyza://copy/<CODE>`) and Plan together invites
/// (`https://voyza.xtremon.com/j/<TOKEN>`, `voyza://join/<TOKEN>`).
///
/// A link can arrive before there is anywhere to put a screen: it may be
/// what launched the app, and the splash REPLACES itself with the home
/// screen — a route pushed over the splash would be the one replaced. So a
/// link waits until the home screen is mounted, and keeps waiting while
/// nobody is signed in (copying or joining a trip needs an account).
///
/// Links that are not trip links — sign-in callbacks, referral links — are
/// ignored; supabase_flutter listens to the same stream for its own.
class TripLinkService {
  TripLinkService({Stream<Uri>? links}) : _links = links;

  static final TripLinkService instance = TripLinkService();

  /// Injected in tests; the platform's link stream otherwise.
  final Stream<Uri>? _links;

  StreamSubscription<Uri>? _subscription;
  TripCopyLinkHandler? _handler;
  TripJoinLinkHandler? _joinHandler;
  int _homeScreens = 0;
  String? _pendingCode;
  String? _pendingJoin;

  /// The code waiting to be opened, if any.
  String? get pendingCode => _pendingCode;

  /// The invite token waiting to be opened, if any.
  String? get pendingJoinToken => _pendingJoin;

  /// Whether any link waits.
  bool get hasPending => _pendingCode != null || _pendingJoin != null;

  /// Starts listening. Safe to call again — the handlers are replaced, the
  /// subscription is kept.
  void start({
    required TripCopyLinkHandler onCopyTrip,
    TripJoinLinkHandler? onJoinTrip,
  }) {
    _handler = onCopyTrip;
    _joinHandler = onJoinTrip;
    _subscription ??= (_links ?? AppLinks().uriLinkStream).listen(
      handleLink,
      onError: (Object e) => debugPrint('TripLinkService: link stream: $e'),
    );
    _deliver();
  }

  /// One incoming link. The newest trip link wins: a second tap before the
  /// first was opened replaces it.
  void handleLink(Uri uri) {
    final token = tripInviteTokenFromUri(uri);
    if (token != null) {
      debugPrint('TripLinkService: invite link');
      _pendingJoin = token;
      _deliver();
      return;
    }
    final code = tripShareCodeFromUri(uri);
    if (code == null) return;
    debugPrint('TripLinkService: trip link for $code');
    _pendingCode = code;
    _deliver();
  }

  /// The home screen is on the navigator. Counted, not flagged: signing in
  /// replaces one home screen with another, and the new one mounts before
  /// the old one is disposed.
  void homeScreenMounted() {
    _homeScreens++;
    _deliver();
  }

  void homeScreenDisposed() {
    if (_homeScreens > 0) _homeScreens--;
  }

  /// Tries the waiting link again — after a sign-in, say.
  void retryPending() => _deliver();

  /// The invite was used (or let go) outside the handler — joined from a
  /// sheet that signed the person in itself.
  void clearPendingJoin(String token) {
    if (_pendingJoin == token) _pendingJoin = null;
  }

  void _deliver() {
    if (_homeScreens == 0) return;
    final token = _pendingJoin;
    final joinHandler = _joinHandler;
    if (token != null && joinHandler != null) {
      _pendingJoin = null;
      final taken = joinHandler(token);
      if (!taken) _pendingJoin ??= token;
    }
    final code = _pendingCode;
    final handler = _handler;
    if (code == null || handler == null) return;
    _pendingCode = null;
    final taken = handler(code);
    // Kept for later unless a newer link arrived while the handler ran.
    if (!taken) _pendingCode ??= code;
  }

  Future<void> dispose() async {
    await _subscription?.cancel();
    _subscription = null;
    _handler = null;
    _joinHandler = null;
    _pendingCode = null;
    _pendingJoin = null;
    _homeScreens = 0;
  }
}
