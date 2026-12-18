import 'package:flutter_test/flutter_test.dart';
import 'package:purchases_flutter/purchases_flutter.dart' show PeriodUnit;
import 'package:voyza/utils/paywall_copy.dart';

void main() {
  final wed16Dec = DateTime(2026, 12, 16, 15, 40);
  const week = TrialLength(1, PeriodUnit.week);

  group('a trial in the words people count it in', () {
    test('a week is seven days, ending a week from today', () {
      expect(week.phrase, '7 days');
      expect(week.adjective, '7-day');
      expect(week.chargeDate(wed16Dec), DateTime(2026, 12, 23));
    });

    test('days and months, across the turn of the year', () {
      const days = TrialLength(3, PeriodUnit.day);
      expect(days.phrase, '3 days');
      expect(days.chargeDate(DateTime(2026, 12, 30)), DateTime(2027, 1, 2));
      const month = TrialLength(1, PeriodUnit.month);
      expect(month.phrase, '1 month');
      expect(month.adjective, '1-month');
      expect(month.chargeDate(wed16Dec), DateTime(2027, 1, 16));
      expect(const TrialLength(1, PeriodUnit.day).phrase, '1 day');
    });
  });

  group('the plan cards (board PW-3g)', () {
    test('each card says who it is for', () {
      expect(planCopy(PaywallPlan.tripPass).kind, 'For one trip');
      expect(planCopy(PaywallPlan.yearly).kind, 'For a few trips a year');
      expect(planCopy(PaywallPlan.monthly).kind, 'Month by month');
    });

    test('yearly: the trial first, then the price per month and the saving',
        () {
      final c = planCopy(PaywallPlan.yearly,
          trial: week, perMonth: r'$6.67', savePercent: 33);
      expect(c.name, 'Yearly');
      expect(c.badge, 'Best value');
      expect(c.per, 'a year');
      expect(c.lines, ['7 days free first', r'$6.67 a month · save 33%']);
    });

    test('yearly without a trial it can claim: no free days promised', () {
      final c = planCopy(PaywallPlan.yearly, perMonth: r'$6.67');
      expect(c.lines, ['Renews yearly, cancel any time', r'$6.67 a month']);
      expect(c.lines.join(' '), isNot(contains('free')));
    });

    test('the trip pass says it renews: the store sells it weekly', () {
      final c = planCopy(PaywallPlan.tripPass);
      expect(c.name, 'Trip pass');
      expect(c.per, 'a week');
      expect(c.lines, ['7 days of Pro', 'Renews weekly until you cancel']);
    });

    test('monthly, with and without its trial', () {
      expect(planCopy(PaywallPlan.monthly).lines,
          ['Renews monthly, cancel any time']);
      expect(
          planCopy(PaywallPlan.monthly,
                  trial: const TrialLength(3, PeriodUnit.day))
              .lines,
          ['3 days free first', 'Renews monthly, cancel any time']);
    });
  });

  group('the button and the small print follow the picked plan', () {
    test('a trial: what is free, the price after, and the day it is charged',
        () {
      expect(
          paywallButtonLabel(PaywallPlan.yearly, price: r'$79.99', trial: week),
          'Start 7-day free trial');
      expect(
          paywallSmallPrint(PaywallPlan.yearly,
              price: r'$79.99', trial: week, now: wed16Dec),
          r'7 days free, then $79.99 a year, charged on 23 Dec unless you '
          'cancel.');
    });

    test('no trial: charged today, and how often after', () {
      expect(paywallButtonLabel(PaywallPlan.yearly, price: r'$79.99'),
          r'Subscribe for $79.99 a year');
      expect(paywallButtonLabel(PaywallPlan.monthly, price: r'$9.99'),
          r'Subscribe for $9.99 a month');
      expect(paywallButtonLabel(PaywallPlan.tripPass, price: r'$4.99'),
          r'Get the trip pass for $4.99');
      expect(
          paywallSmallPrint(PaywallPlan.monthly,
              price: r'$9.99', now: wed16Dec),
          r'$9.99 charged today, then every month until you cancel.');
      expect(
          paywallSmallPrint(PaywallPlan.tripPass,
              price: r'$4.99', now: wed16Dec),
          r'$4.99 charged today, then every week until you cancel.');
    });

    test('lifetime: paid once, never a trial, nothing renews', () {
      const week = TrialLength(1, PeriodUnit.week);
      final c = planCopy(PaywallPlan.lifetime);
      expect(c.kind, 'Pay once');
      expect(c.per, 'once');
      expect(c.lines, contains('No subscription, nothing to cancel'));
      expect(
          paywallButtonLabel(PaywallPlan.lifetime,
              price: r'$99.99', trial: week),
          r'Buy once for $99.99');
      expect(
          paywallSmallPrint(PaywallPlan.lifetime,
              price: r'$99.99', trial: week, now: wed16Dec),
          r'$99.99 charged once. Nothing renews.');
    });
  });

  test('the cards stand in the order that sells best', () {
    expect(PaywallPlan.values, [
      PaywallPlan.yearly,
      PaywallPlan.monthly,
      PaywallPlan.tripPass,
      PaywallPlan.lifetime,
    ]);
  });

  group('the headline follows the door (boards UX-2b, UX-2c)', () {
    PaywallHeadline h(PaywallMoment? m) => paywallHeadline(m, freePlaces: 5);

    test('no moment keeps the general headline, with no line', () {
      expect(h(null).title, 'Pro for the way you travel');
      expect(h(null).line, isNull);
    });

    test('after the first Optimize: the time just saved, on its day', () {
      final x = h(
          const OptimizedDayMoment(saved: Duration(minutes: 40), dayNumber: 1));
      expect(x.title, 'You just saved 40 min on\u00a0Day\u00a01');
      expect(
          x.line,
          'Free plans stop at 5 places. Pro takes every place the trip needs '
          'and sorts them into days.');
      expect(h(const OptimizedDayMoment(saved: Duration(minutes: 65))).title,
          'You just saved 1 h 05');
    });

    test('a small or no saving says the day is in order instead', () {
      expect(
          h(const OptimizedDayMoment(saved: Duration(minutes: 4), dayNumber: 3))
              .title,
          'Day 3 is in order');
      expect(h(const OptimizedDayMoment(saved: Duration.zero)).title,
          'Your day is in order');
    });

    test('the 6th place: named, and added as soon as they pay', () {
      final x = h(const PlaceWaitingMoment(nth: 6, name: 'Fushimi Inari'));
      expect(x.title, 'Your 6th place is waiting');
      expect(x.line,
          'Free plans stop at 5. Pick a plan and Fushimi Inari is added straight away.');
      expect(h(const PlaceWaitingMoment(nth: 6)).line,
          'Free plans stop at 5. Pick a plan and it is added straight away.');
    });

    test('several places at once', () {
      final x = h(const PlaceWaitingMoment(nth: 5, count: 3, name: 'x'));
      expect(x.title, 'Your 3 new places are waiting');
      expect(x.line,
          'Free plans stop at 5. Pick a plan and they are added straight away.');
    });

    test('Auto-plan: how many places onto how many days', () {
      expect(h(const SortIntoDaysMoment(places: 24, days: 4)).title,
          'Sort 24 places into 4 days');
      expect(h(const SortIntoDaysMoment(places: 1, days: 1)).title,
          'Sort 1 place into 1 day');
    });

    test('ordinals', () {
      expect([1, 2, 3, 4, 6, 11, 12, 13, 21, 22, 23, 111].map(ordinal), [
        '1st',
        '2nd',
        '3rd',
        '4th',
        '6th',
        '11th',
        '12th',
        '13th',
        '21st',
        '22nd',
        '23rd',
        '111th',
      ]);
    });
  });
}
