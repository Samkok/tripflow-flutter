import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'supabase_service.dart';

/// Sign in with Apple token revocation, the app's half (App Review
/// guideline 5.1.1(v): deleting an account must revoke its Apple tokens,
/// which removes VoyZa from Settings → Apple ID → Sign in with Apple).
///
/// Right after an Apple sign-in, Apple's one-time authorization code goes to
/// the Edge Function apple-token-store, which swaps it for a refresh token
/// kept on the server. Deleting the account revokes that token server-side
/// (migration 20261129150429_apple_token_revocation): the app does nothing
/// at deletion unless no token is on file, when it has the person confirm
/// with Apple once more (AuthService.confirmAppleBeforeDeletion).
class AppleTokenService {
  AppleTokenService({
    Future<Object?> Function(String function, Map<String, dynamic> body)?
        invoke,
    Future<Object?> Function(String fn)? rpc,
  })  : _invoke = invoke,
        _rpc = rpc;

  static final instance = AppleTokenService();

  final Future<Object?> Function(String, Map<String, dynamic>)? _invoke;
  final Future<Object?> Function(String)? _rpc;

  SupabaseClient get _supabase => SupabaseService.instance.client;

  /// Hands Apple's authorization code (valid 5 minutes, single use) to the
  /// server. True when the server kept a token. Never throws.
  Future<bool> storeAuthorizationCode(String code) async {
    if (code.isEmpty) return false;
    try {
      final data = await (_invoke?.call('apple-token-store', {'code': code}) ??
              _supabase.functions.invoke('apple-token-store',
                  body: {'code': code}).then((r) => r.data))
          .timeout(const Duration(seconds: 20));
      return data is Map && data['ok'] == true;
    } catch (e) {
      debugPrint('AppleTokenService: Apple token not stored ($e)');
      return false;
    }
  }

  /// Whether the server holds an Apple token for the signed-in account;
  /// null when it could not tell (offline, say).
  Future<bool?> isStored() async {
    try {
      final v = await (_rpc?.call('apple_token_stored') ??
              _supabase.rpc('apple_token_stored'))
          .timeout(const Duration(seconds: 10));
      return v == true;
    } catch (e) {
      debugPrint('AppleTokenService: could not check the Apple token ($e)');
      return null;
    }
  }

  /// Before deleting: ask for Apple's confirmation only for an account that
  /// signs in with Apple, on a device that can show Apple's sheet, when the
  /// server says it has no token. "Could not tell" (null) never asks: the
  /// deletion itself needs the server anyway.
  static bool shouldConfirmBeforeDeletion({
    required List<String> providers,
    required bool appleAvailable,
    required bool? stored,
  }) =>
      providers.contains('apple') && appleAvailable && stored == false;
}
