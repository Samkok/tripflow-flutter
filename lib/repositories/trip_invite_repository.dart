import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../services/supabase_service.dart';
import '../utils/trip_invite_link.dart';

/// Why an invite could not be used.
enum TripInviteError {
  /// Turned off by the owner, or never existed.
  invalidLink,

  /// Only the trip's owner makes and turns off invite links.
  notOwner,

  /// No account yet.
  notSignedIn,

  /// The server's answer did not come (offline, or the database change
  /// for invite links is not in place yet).
  unreachable,
}

class TripInviteException implements Exception {
  const TripInviteException(this.error);
  final TripInviteError error;

  @override
  String toString() => 'TripInviteException($error)';
}

/// The server side of invite links (supabase/migrations/
/// 20261217090000_trip_invite_links.sql) and of "the owner has Pro"
/// (20261217100000_pro_owner_trip_ids.sql).
class TripInviteRepository {
  TripInviteRepository({SupabaseClient? client}) : _injected = client;

  final SupabaseClient? _injected;
  SupabaseClient get _client => _injected ?? SupabaseService.instance.client;

  /// The trip's live link for one role, made on first ask. Owner only.
  Future<String> inviteLink(String tripId, {required bool canEdit}) async {
    try {
      final token = await _client.rpc('get_trip_invite_link', params: {
        'p_trip_id': tripId,
        'p_permission': canEdit ? 'write' : 'read',
      });
      final link = tripInviteLink(token is String ? token : null);
      if (link == null) {
        throw const TripInviteException(TripInviteError.unreachable);
      }
      return link;
    } catch (e) {
      throw _map(e);
    }
  }

  /// Turns off the trip's invite links (both roles). People who already
  /// joined stay; the next "Send invite link" makes a new one.
  Future<void> turnOffLinks(String tripId) async {
    try {
      await _client.rpc('revoke_trip_invite_link', params: {
        'p_trip_id': tripId,
      });
    } catch (e) {
      throw _map(e);
    }
  }

  /// What the invite is for, before joining. Works signed out. Null when
  /// the link was turned off or never existed.
  Future<TripInvitePreview?> preview(String token) async {
    try {
      final rows = await _client.rpc('preview_trip_invite', params: {
        'p_token': token,
      });
      final row = rows is List && rows.isNotEmpty ? rows.first : null;
      return TripInvitePreview.fromRow(
          row is Map ? Map<String, dynamic>.from(row) : null);
    } catch (e) {
      throw _map(e);
    }
  }

  /// Joins the trip behind [token]. [joined] is false when nothing
  /// changed: the owner's own link, or already on the trip (an edit link
  /// still lifts a viewer to editor).
  Future<({String tripId, bool joined})> accept(String token) async {
    try {
      final rows = await _client.rpc('accept_trip_invite', params: {
        'p_token': token,
      });
      final row = rows is List && rows.isNotEmpty ? rows.first : rows;
      final id = row is Map ? row['trip_id'] : null;
      if (id is! String || id.isEmpty) {
        throw const TripInviteException(TripInviteError.unreachable);
      }
      return (tripId: id, joined: row['joined'] == true);
    } catch (e) {
      throw _map(e);
    }
  }

  /// Trips the signed-in person is a buddy in whose owner has Pro: the
  /// free place limit does not apply there (flow plan 4.3, "Account,
  /// prompts and paywall", point 7). Empty when it cannot be learned.
  Future<Set<String>> proOwnerTripIds() async {
    try {
      final rows = await _client.rpc('pro_owner_trip_ids');
      if (rows is! List) return const {};
      return {
        for (final r in rows)
          if (r is String)
            r
          else if (r is Map && r['pro_owner_trip_ids'] is String)
            r['pro_owner_trip_ids'] as String,
      };
    } catch (e) {
      debugPrint('TripInviteRepository.proOwnerTripIds: $e');
      return const {};
    }
  }

  static TripInviteException _map(Object e) {
    if (e is TripInviteException) return e;
    final text = e.toString();
    debugPrint('TripInviteRepository: $text');
    if (text.contains('invalid_link')) {
      return const TripInviteException(TripInviteError.invalidLink);
    }
    if (text.contains('not_owner')) {
      return const TripInviteException(TripInviteError.notOwner);
    }
    if (text.contains('not_authenticated')) {
      return const TripInviteException(TripInviteError.notSignedIn);
    }
    return const TripInviteException(TripInviteError.unreachable);
  }
}
