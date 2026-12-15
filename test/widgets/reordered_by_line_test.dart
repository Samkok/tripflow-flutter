import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:voyza/core/theme.dart';
import 'package:voyza/models/day_plan.dart';
import 'package:voyza/models/trip_collaborator.dart';
import 'package:voyza/providers/auth_provider.dart';
import 'package:voyza/providers/day_plan_provider.dart';
import 'package:voyza/providers/trip_collaborator_provider.dart';
import 'package:voyza/repositories/day_plan_repository.dart';
import 'package:voyza/widgets/reordered_by_line.dart';

final _day = DateTime(2027, 5, 1);

TripCollaborator _member(String userId, String email,
        {String permission = 'write'}) =>
    TripCollaborator(
      id: 'c-$userId',
      tripId: 't1',
      userId: userId,
      email: email,
      permission: permission,
      invitedBy: 'owner',
      invitedAt: DateTime(2027),
      createdAt: DateTime(2027),
      updatedAt: DateTime(2027),
    );

DayPlan _plan({String? by, List<String>? previous}) => DayPlan(
      tripId: 't1',
      day: _day,
      stopOrder: const ['b', 'a'],
      routed: true,
      previousOrder: previous,
      previousRouted: previous == null ? null : true,
      updatedBy: by,
    );

void main() {
  final mia = _member('mia', 'mia.chen@example.com');

  group('who the day line names', () {
    String? name(DayPlan? plan,
            {String? me = 'me',
            List<TripCollaborator>? members,
            String owner = 'owner'}) =>
        reorderedByName(
            plan: plan,
            me: me,
            ownerId: owner,
            collaborators: members ?? [mia]);

    test('a buddy, by the first word of their email', () {
      expect(name(_plan(by: 'mia')), 'Mia');
    });
    test('the owner, who is not in the members list', () {
      expect(name(_plan(by: 'owner')), 'the trip owner');
    });
    test('someone no longer on the trip', () {
      expect(name(_plan(by: 'gone')), 'a travel buddy');
    });
    test('nothing for your own change, an unsigned order or a solo trip', () {
      expect(name(_plan(by: 'me')), isNull);
      expect(name(_plan()), isNull);
      expect(name(null), isNull);
      expect(name(_plan(by: 'mia'), members: const []), isNull);
      expect(name(_plan(by: 'mia'), me: null), isNull, reason: 'a guest');
    });
    test('names from emails', () {
      expect(memberName('mia.chen@example.com'), 'Mia');
      expect(memberName('LEO_88@example.com'), 'Leo');
      expect(memberName('travel+kyoto@example.com'), 'Travel');
      expect(memberName('2027@example.com'), 'a travel buddy');
    });
  });

  group('the line under a day', () {
    late DayPlanRepository repo;
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      repo = DayPlanRepository(client: () => null, currentUserId: () => null);
    });

    Future<void> pump(WidgetTester tester, DayPlan plan,
        {required bool canEdit}) async {
      await tester.pumpWidget(ProviderScope(
        overrides: [
          currentUserIdProvider.overrideWithValue('me'),
          tripCollaboratorsProvider.overrideWith((ref, id) async => [mia]),
          dayPlanRepositoryProvider.overrideWithValue(repo),
        ],
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: ReorderedByLine(
                tripId: 't1',
                ownerId: 'owner',
                day: _day,
                plan: plan,
                canEdit: canEdit),
          ),
        ),
      ));
      await tester.pumpAndSettle();
    }

    testWidgets('a buddy\'s change, with Undo for someone who can edit',
        (tester) async {
      final plan = _plan(by: 'mia', previous: const ['a', 'b']);
      await repo.save(plan);
      await pump(tester, plan, canEdit: true);
      expect(find.text('Reordered by Mia'), findsOneWidget);

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      final undone = await repo.get('t1', _day);
      expect(undone?.stopOrder, ['a', 'b'], reason: 'the order before Mia');
      expect(undone?.previousOrder, ['b', 'a'], reason: 'Mia\'s, for redo');
    });

    testWidgets('view-only members see who, without Undo', (tester) async {
      await pump(tester, _plan(by: 'mia', previous: const ['a', 'b']),
          canEdit: false);
      expect(find.text('Reordered by Mia'), findsOneWidget);
      expect(find.text('Undo'), findsNothing);
    });

    testWidgets('a change that kept the order says "Changed by"',
        (tester) async {
      await pump(tester, _plan(by: 'mia', previous: null), canEdit: true);
      expect(find.text('Changed by Mia'), findsOneWidget);
      expect(find.text('Undo'), findsNothing);
    });

    testWidgets('no line for your own change', (tester) async {
      await pump(tester, _plan(by: 'me', previous: const ['a', 'b']),
          canEdit: true);
      expect(find.byKey(const Key('reordered-by')), findsNothing);
    });
  });
}
