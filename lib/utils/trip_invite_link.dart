/// Invite links: "Plan together" sends one, and whoever opens it and signs
/// in joins the trip as an editor or a viewer (flow plan 4.3, "Plan
/// together and share", points 2 and 3).
///
/// * `https://voyza.xtremon.com/j/<TOKEN>` is what gets sent. The page
///   behind it shows the trip and hands it to the app; with the app
///   installed (and the site's link files in place) the app opens directly.
/// * `voyza://join/<TOKEN>` is what that page hands to the installed app.
///
/// The token is the trip's invite key for one role, made by the server
/// (`get_trip_invite_link`). Like trip share codes it travels in the PATH:
/// supabase_flutter reads a `?code=` query as a sign-in callback.
library;

/// Sent links start with this; the token follows.
const String tripInviteLinkBase = 'https://voyza.xtremon.com/j/';

const String _appScheme = 'voyza';
const String _appHost = 'join';
const Set<String> _webHosts = {'voyza.xtremon.com', 'www.voyza.xtremon.com'};
const String _webPath = 'j';

/// Twenty lower-case hex characters, as the server makes them.
final RegExp _tokenShape = RegExp(r'^[0-9a-f]{20}$');

/// The token as given, lower-cased, or null when it is not one. Shape only:
/// whether it still works is the server's answer.
String? normalizeTripInviteToken(String? raw) {
  if (raw == null) return null;
  final token = raw.trim().toLowerCase();
  return _tokenShape.hasMatch(token) ? token : null;
}

/// The address to send for [token], or null when it is not a token.
String? tripInviteLink(String? token) {
  final t = normalizeTripInviteToken(token);
  return t == null ? null : '$tripInviteLinkBase$t';
}

/// The invite token inside an incoming link, or null when the link is not
/// an invite (trip copy links, sign-in callbacks, anything else).
String? tripInviteTokenFromUri(Uri uri) {
  final scheme = uri.scheme.toLowerCase();
  final host = uri.host.toLowerCase();
  final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
  if (scheme == _appScheme && host == _appHost) {
    return segments.length == 1
        ? normalizeTripInviteToken(segments.single)
        : null;
  }
  if ((scheme == 'https' || scheme == 'http') && _webHosts.contains(host)) {
    if (segments.length == 2 && segments.first.toLowerCase() == _webPath) {
      return normalizeTripInviteToken(segments.last);
    }
  }
  return null;
}

/// What the share sheet sends with an invite link: who it is for, what
/// they can do, and the link.
String tripInviteMessage({
  required String tripName,
  required String link,
  required bool canEdit,
}) {
  final name = tripName.trim();
  final subject = name.isEmpty ? 'my trip' : '"$name"';
  final role = canEdit
      ? 'You can add places and change the plan with me'
      : 'You can follow the plan as it changes';
  return 'Plan $subject with me on VoyZa. $role:\n$link';
}

/// What the invite page and the app show before someone joins.
class TripInvitePreview {
  const TripInvitePreview({
    required this.tripName,
    required this.canEdit,
    this.ownerFirstName,
    this.countryCode,
    this.startDate,
    this.endDate,
    this.datesTbd = false,
    this.placeCount = 0,
    this.memberCount = 1,
  });

  final String tripName;
  final bool canEdit;
  final String? ownerFirstName;
  final String? countryCode;
  final DateTime? startDate;
  final DateTime? endDate;
  final bool datesTbd;
  final int placeCount;

  /// The owner and everyone already on the trip.
  final int memberCount;

  static TripInvitePreview? fromRow(Map<String, dynamic>? row) {
    if (row == null) return null;
    final name = row['trip_name'];
    if (name is! String) return null;
    DateTime? date(Object? v) =>
        v is String && v.isNotEmpty ? DateTime.tryParse(v) : null;
    int count(Object? v) => v is num ? v.toInt() : 0;
    final first = row['owner_first_name'];
    return TripInvitePreview(
      tripName: name,
      canEdit: row['permission'] == 'write',
      ownerFirstName:
          first is String && first.trim().isNotEmpty ? first.trim() : null,
      countryCode: row['country_code'] as String?,
      startDate: date(row['start_date']),
      endDate: date(row['end_date']),
      datesTbd: row['dates_tbd'] == true,
      placeCount: count(row['place_count']),
      memberCount: count(row['member_count']).clamp(1, 1 << 20),
    );
  }

  /// "Mia invited you" / "You're invited".
  String get headline =>
      ownerFirstName == null ? "You're invited" : '$ownerFirstName invited you';

  /// "18–20 Dec · 3 days · 12 places" (no dates for an undated trip).
  String get facts {
    final parts = <String>[];
    final start = startDate, end = endDate;
    if (!datesTbd && start != null && end != null) {
      const months = [
        'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
        'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
      ];
      final days = DateTime.utc(end.year, end.month, end.day)
              .difference(DateTime.utc(start.year, start.month, start.day))
              .inDays +
          1;
      final range = start.month == end.month && start.year == end.year
          ? (start.day == end.day
              ? '${start.day} ${months[start.month - 1]}'
              : '${start.day}–${end.day} ${months[end.month - 1]}')
          : '${start.day} ${months[start.month - 1]} – '
              '${end.day} ${months[end.month - 1]}';
      parts.add(range);
      parts.add(days == 1 ? '1 day' : '$days days');
    }
    parts.add(placeCount == 1 ? '1 place' : '$placeCount places');
    return parts.join(' · ');
  }

  /// What joining lets them do.
  String get roleLine => canEdit
      ? 'You can add places, drag stops and optimize.'
      : 'You can see the plan and every change to it.';
}
