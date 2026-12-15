import 'package:flutter_test/flutter_test.dart';
import 'package:voyza/utils/trip_invite_link.dart';

const _token = '0123456789abcdef0123';

void main() {
  group('invite tokens', () {
    test('twenty hex characters, any case, trimmed', () {
      expect(normalizeTripInviteToken(' 0123456789ABCDEF0123 '), _token);
      expect(normalizeTripInviteToken('0123456789abcdef012'), isNull);
      expect(normalizeTripInviteToken('0123456789abcdef012g'), isNull);
      expect(normalizeTripInviteToken(null), isNull);
    });

    test('the sent link carries the token in the path, never a query', () {
      expect(tripInviteLink(_token), 'https://voyza.xtremon.com/j/$_token');
      expect(tripInviteLink('nope'), isNull);
      expect(tripInviteLink(_token)!.contains('?'), isFalse);
    });
  });

  group('reading an incoming link', () {
    test('the web address and the app form both give the token', () {
      expect(
          tripInviteTokenFromUri(
              Uri.parse('https://voyza.xtremon.com/j/$_token')),
          _token);
      expect(
          tripInviteTokenFromUri(
              Uri.parse('https://www.voyza.xtremon.com/j/$_token/')),
          _token);
      expect(tripInviteTokenFromUri(Uri.parse('voyza://join/$_token')), _token);
      expect(
          tripInviteTokenFromUri(
              Uri.parse('VOYZA://JOIN/${_token.toUpperCase()}')),
          _token);
    });

    test('other links are not invites', () {
      for (final link in [
        'https://voyza.xtremon.com/c/ABC123',
        'voyza://copy/ABC123',
        'https://voyza.xtremon.com/j/',
        'https://voyza.xtremon.com/j/$_token/extra',
        'https://example.com/j/$_token',
        'voyza://reset-password?code=abc',
        'voyza://join/short',
      ]) {
        expect(tripInviteTokenFromUri(Uri.parse(link)), isNull, reason: link);
      }
    });
  });

  test('the message says the role and ends with the link', () {
    final edit = tripInviteMessage(
        tripName: ' Kyoto ', link: 'https://x/j/1', canEdit: true);
    expect(edit, contains('Plan "Kyoto" with me'));
    expect(edit, contains('add places and change the plan'));
    expect(edit.endsWith('https://x/j/1'), isTrue);
    final view =
        tripInviteMessage(tripName: '', link: 'https://x/j/1', canEdit: false);
    expect(view, contains('Plan my trip with me'));
    expect(view, contains('follow the plan'));
  });

  group('the preview before joining', () {
    test('reads the server row', () {
      final p = TripInvitePreview.fromRow({
        'trip_name': 'Lisbon',
        'permission': 'write',
        'owner_first_name': ' Mia ',
        'country_code': 'PT',
        'start_date': '2027-04-18',
        'end_date': '2027-04-20',
        'dates_tbd': false,
        'place_count': 12,
        'member_count': 3,
      })!;
      expect(p.canEdit, isTrue);
      expect(p.headline, 'Mia invited you');
      expect(p.facts, '18–20 Apr · 3 days · 12 places');
      expect(p.memberCount, 3);
      expect(p.roleLine, contains('add places'));
    });

    test('undated trips show no dates; no owner name, no name', () {
      final p = TripInvitePreview.fromRow({
        'trip_name': 'Seoul',
        'permission': 'read',
        'owner_first_name': '',
        'start_date': '2100-01-01',
        'end_date': '2100-01-03',
        'dates_tbd': true,
        'place_count': 1,
      })!;
      expect(p.canEdit, isFalse);
      expect(p.headline, "You're invited");
      expect(p.facts, '1 place');
      expect(p.memberCount, 1);
    });

    test('dates across months and a one-day trip', () {
      TripInvitePreview at(String a, String b) => TripInvitePreview.fromRow({
            'trip_name': 'x',
            'start_date': a,
            'end_date': b,
          })!;
      expect(at('2027-03-30', '2027-04-02').facts,
          '30 Mar – 2 Apr · 4 days · 0 places');
      expect(at('2027-03-30', '2027-03-30').facts, '30 Mar · 1 day · 0 places');
    });

    test('nothing to show without a trip name', () {
      expect(TripInvitePreview.fromRow(null), isNull);
      expect(TripInvitePreview.fromRow({'permission': 'write'}), isNull);
    });
  });
}
