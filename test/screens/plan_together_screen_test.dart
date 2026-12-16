import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyza/core/theme.dart';
import 'package:voyza/models/day_plan.dart';
import 'package:voyza/models/trip_collaborator.dart';
import 'package:voyza/models/user_profile.dart';
import 'package:voyza/providers/auth_provider.dart';
import 'package:voyza/providers/day_plan_provider.dart';
import 'package:voyza/providers/subscription_provider.dart';
import 'package:voyza/providers/trip_collaborator_provider.dart';
import 'package:voyza/providers/trip_invite_provider.dart';
import 'package:voyza/screens/plan_together_screen.dart';

import '../helpers/fakes.dart';
import '../helpers/pump.dart';
import '../helpers/shots.dart';

final _now = DateTime.now();

TripCollaborator _member(String userId, String email, String permission,
        {required DateTime joined}) =>
    TripCollaborator(
      id: 'c-$userId',
      tripId: 't1',
      userId: userId,
      email: email,
      permission: permission,
      invitedBy: 'u1',
      invitedAt: joined,
      createdAt: joined,
      updatedAt: joined,
    );

UserProfile _profile(String userId, String first) => UserProfile(
      id: 'p-$userId',
      userId: userId,
      firstName: first,
      email: '$first@example.com',
      createdAt: _now,
      updatedAt: _now,
    );

void main() {
  // Once, outside the tests' fake clocks: a memoised future made inside
  // one test's clock never resumes in the next.
  setUpAll(loadAppFonts);

  group('the line under a member', () {
    final start = DateTime(2026, 12, 18);
    final now = DateTime(2026, 12, 15, 12);

    test('their latest reorder, with the day number', () {
      final plans = {
        'a': DayPlan(
            tripId: 't1',
            day: DateTime(2026, 12, 19),
            updatedBy: 'u2',
            updatedAt: DateTime(2026, 12, 14, 9)),
        'b': DayPlan(
            tripId: 't1',
            day: DateTime(2026, 12, 18),
            updatedBy: 'u2',
            updatedAt: DateTime(2026, 12, 10)),
        'c': DayPlan(
            tripId: 't1',
            day: DateTime(2026, 12, 20),
            updatedBy: 'u3',
            updatedAt: DateTime(2026, 12, 15, 11, 58)),
      };
      String line(String id) => memberActivityLine(
          userId: id,
          joinedAt: DateTime(2026, 12, 1),
          plans: plans,
          tripStart: start,
          now: now);
      expect(line('u2'), 'Reordered Day 2 yesterday');
      expect(line('u3'), 'Reordered Day 3 2 min ago');
      expect(line('u4'), 'Joined on 1 Dec');
    });

    test('nothing known, nothing said', () {
      expect(
          memberActivityLine(
              userId: 'u2',
              joinedAt: null,
              plans: const {},
              tripStart: start,
              now: now),
          '');
    });

    test('how long ago, in words', () {
      expect(sinceLabel(now.subtract(const Duration(seconds: 20)), now),
          'just now');
      expect(sinceLabel(now.subtract(const Duration(minutes: 5)), now),
          '5 min ago');
      expect(sinceLabel(DateTime(2026, 12, 15, 8), now), 'today');
      expect(sinceLabel(DateTime(2026, 12, 14, 23), now), 'yesterday');
      expect(sinceLabel(DateTime(2026, 12, 12), now), '3 days ago');
      expect(sinceLabel(DateTime(2026, 12, 2), now), 'on 2 Dec');
    });
  });

  testWidgets('the owner sees roles, the invite ways and everyone on the trip',
      (tester) async {
    await useMockPrefs();
    final trip = sampleTrip(
        name: 'Kyoto', start: DateTime(2026, 12, 18), countryCode: 'JP');
    final boundary = GlobalKey();
    await pumpVoyza(
      tester,
      PlanTogetherScreen(trip: trip),
      scaffold: false,
      theme: AppTheme.lightTheme,
      boundaryKey: boundary,
      overrides: [
        currentUserIdProvider.overrideWithValue('u1'),
        isProProvider.overrideWithValue(true),
        proOwnerTripIdsProvider.overrideWith((ref) async => const {}),
        tripCollaboratorsProvider('t1').overrideWith((ref) async => [
              _member('u2', 'mia@example.com', 'write',
                  joined: _now.subtract(const Duration(days: 6))),
              _member('u3', 'ken@example.com', 'read',
                  joined: _now.subtract(const Duration(days: 3))),
            ]),
        pendingInvitesProvider('t1').overrideWith((ref) async => [
              {
                'id': 'i1',
                'email': 'jo@example.com',
                'permission': 'read',
              },
            ]),
        dayPlansProvider('t1').overrideWith((ref) => Stream.value({
              'd2': DayPlan(
                tripId: 't1',
                day: DateTime(2026, 12, 19),
                updatedBy: 'u2',
                updatedAt: _now.subtract(const Duration(days: 1)),
              ),
            })),
        userProfileByIdProvider.overrideWith((ref, id) async => switch (id) {
              'u1' => _profile('u1', 'Sam'),
              'u2' => _profile('u2', 'Mia'),
              _ => null,
            }),
      ],
    );
    await tester.pumpAndSettle();

    expect(find.text('PLAN TOGETHER'), findsOneWidget);
    expect(find.text('NEW BUDDIES CAN'), findsOneWidget);
    expect(find.text('Send invite link'), findsOneWidget);
    expect(find.text('Invite by email'), findsOneWidget);
    expect(find.text('ON THIS TRIP · 3'), findsOneWidget);
    expect(find.text('You'), findsOneWidget);
    expect(
        find.text('Pro · buddies add places without a limit'), findsOneWidget);
    expect(find.text('Mia'), findsOneWidget);
    expect(find.text('Reordered Day 2 yesterday'), findsOneWidget);
    expect(find.text('ken@example.com'), findsOneWidget,
        reason: 'no first name: the email');
    expect(find.text('Joined 3 days ago'), findsOneWidget);
    expect(find.text('CAN EDIT'), findsOneWidget);
    expect(find.text('CAN VIEW'), findsOneWidget);
    expect(find.text('jo@example.com'), findsOneWidget);

    // The role switch says what the other role means.
    expect(find.text('Editors can add places, drag stops and optimize.'),
        findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('role-view')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Viewers see the plan'), findsOneWidget);

    if (const bool.fromEnvironment('SHOTS')) {
      await tester.tap(find.byKey(const ValueKey('role-edit')));
      await tester.pumpAndSettle();
      await exportShot(tester, boundary, 'build/shots/plan_together.png');
    }
  });

  testWidgets('a buddy sees the members but no ways to invite', (tester) async {
    await useMockPrefs();
    final trip = sampleTrip(name: 'Kyoto', userId: 'u9');
    await pumpVoyza(
      tester,
      PlanTogetherScreen(trip: trip),
      scaffold: false,
      theme: AppTheme.lightTheme,
      overrides: [
        currentUserIdProvider.overrideWithValue('u2'),
        isProProvider.overrideWithValue(false),
        proOwnerTripIdsProvider.overrideWith((ref) async => {'t1'}),
        tripCollaboratorsProvider('t1').overrideWith((ref) async => [
              _member('u2', 'mia@example.com', 'write', joined: _now),
            ]),
        dayPlansProvider('t1').overrideWith((ref) => Stream.value(const {})),
        userProfileByIdProvider.overrideWith((ref, id) async => null),
      ],
    );
    await tester.pumpAndSettle();

    expect(find.text('Send invite link'), findsNothing);
    expect(find.text('Only the trip owner can invite people.'), findsOneWidget);
    expect(find.text('Trip owner'), findsOneWidget);
    expect(
        find.text('Pro · buddies add places without a limit'), findsOneWidget,
        reason: "the owner's Pro reaches the buddies");
    expect(find.text('You'), findsOneWidget);
    expect(find.byType(PopupMenuButton<String>), findsNothing,
        reason: 'only the owner changes roles');
  });
}
