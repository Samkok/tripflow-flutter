/// The words on the paywall (board PW-3g, "Pro for the way you travel"):
/// the headline for the door it was opened from (boards UX-2b, UX-2c),
/// each plan card's lines, the button and the small print under it.
///
/// No trip, city or country is ever named here (Sam, 2026-12-16): the
/// plans and the small print are the same at every door. Only the headline
/// and the line under it speak to what just happened (Sam, 2026-12-18).
///
/// Every price and trial length comes from the store; nothing here is
/// hard-coded money. The button and the small print follow the picked
/// card, and a trial is only ever promised when the paywall is sure the
/// person can still claim it (see trial_offer_provider.dart).
library;

import 'package:intl/intl.dart';
import 'package:purchases_flutter/purchases_flutter.dart' show PeriodUnit;

import 'passport.dart';

/// The plans on the paywall, in the order the cards stand, which is the
/// order that sells best (reports/Travel app paywall design 2026.md):
/// Yearly first and picked (the top card and the default are kept by
/// most buyers), Monthly right under it so the saving can be checked,
/// the trip pass for a single trip, and Lifetime last, never picked
/// first.
enum PaywallPlan {
  yearly,
  monthly,

  /// The store's weekly plan, sold as the trip pass. It is an
  /// auto-renewing subscription today, and the words say so.
  tripPass,

  /// A one-time purchase: nothing renews.
  lifetime,
}

/// A free trial's length as the store states it: "1 week", "3 days".
class TrialLength {
  const TrialLength(this.count, this.unit);

  final int count;
  final PeriodUnit unit;

  /// Weeks are said in days ("7 days"), the way people count a trial.
  int? get _days => switch (unit) {
        PeriodUnit.day => count,
        PeriodUnit.week => count * 7,
        _ => null,
      };

  /// "7 days", "1 month".
  String get phrase {
    final days = _days;
    if (days != null) return '$days ${days == 1 ? 'day' : 'days'}';
    final word = unit == PeriodUnit.year ? 'year' : 'month';
    return '$count ${count == 1 ? word : '${word}s'}';
  }

  /// "7-day", "1-month": for "Start 7-day free trial".
  String get adjective {
    final days = _days;
    if (days != null) return '$days-day';
    return '$count-${unit == PeriodUnit.year ? 'year' : 'month'}';
  }

  /// The first day the store charges, for a trial starting on [start].
  DateTime chargeDate(DateTime start) {
    final days = _days;
    if (days != null) {
      return DateTime(start.year, start.month, start.day + days);
    }
    final months = unit == PeriodUnit.year ? count * 12 : count;
    return DateTime(start.year, start.month + months, start.day);
  }
}

/// What one plan says. Kind, name and badge are written in capitals on
/// screen; here they are kept in sentence case.
class PlanCopy {
  const PlanCopy({
    required this.kind,
    required this.name,
    required this.per,
    required this.lines,
    this.badge,
  });

  /// Who the plan is for: "For one trip".
  final String kind;
  final String name;

  /// Next to the price: "a year".
  final String per;
  final List<String> lines;
  final String? badge;
}

String _per(PaywallPlan plan) => switch (plan) {
      PaywallPlan.tripPass => 'a week',
      PaywallPlan.yearly => 'a year',
      PaywallPlan.monthly => 'a month',
      PaywallPlan.lifetime => 'once',
    };

String _every(PaywallPlan plan) => switch (plan) {
      PaywallPlan.tripPass => 'week',
      PaywallPlan.yearly => 'year',
      PaywallPlan.monthly => 'month',
      PaywallPlan.lifetime => '',
    };

/// The card for [plan]. [trial] only when it can be claimed. For the
/// yearly plan, [perMonth] ("$6.67") and [savePercent] (against twelve
/// monthly payments) go on a second, smaller line: the billed price stays
/// the biggest number on the card, as Apple asks.
PlanCopy planCopy(
  PaywallPlan plan, {
  TrialLength? trial,
  String? perMonth,
  int? savePercent,
}) {
  final free = trial == null ? null : '${trial.phrase} free first';
  switch (plan) {
    case PaywallPlan.tripPass:
      return PlanCopy(
        kind: 'For one trip',
        name: 'Trip pass',
        per: _per(plan),
        lines: [
          free ?? '7 days of Pro',
          'Renews weekly until you cancel',
        ],
      );
    case PaywallPlan.yearly:
      final anchor = perMonth == null
          ? null
          : '$perMonth a month'
              '${savePercent == null ? '' : ' · save $savePercent%'}';
      return PlanCopy(
        kind: 'For a few trips a year',
        name: 'Yearly',
        per: _per(plan),
        badge: 'Best value',
        lines: [
          free ?? 'Renews yearly, cancel any time',
          if (anchor != null) anchor,
        ],
      );
    case PaywallPlan.monthly:
      return PlanCopy(
        kind: 'Month by month',
        name: 'Monthly',
        per: _per(plan),
        lines: [
          if (free != null) free,
          'Renews monthly, cancel any time',
        ],
      );
    case PaywallPlan.lifetime:
      return PlanCopy(
        kind: 'Pay once',
        name: 'Lifetime',
        per: _per(plan),
        lines: const [
          'Every Pro feature, for good',
          'No subscription, nothing to cancel',
        ],
      );
  }
}

/// The big button for the picked plan, in sentence case.
String paywallButtonLabel(
  PaywallPlan plan, {
  required String price,
  TrialLength? trial,
}) {
  if (plan == PaywallPlan.lifetime) return 'Buy once for $price';
  if (trial != null) return 'Start ${trial.adjective} free trial';
  return switch (plan) {
    PaywallPlan.tripPass => 'Get the trip pass for $price',
    _ => 'Subscribe for $price ${_per(plan)}',
  };
}

/// The line under the button: what is charged, when, and that it renews.
/// The charge date is worked out on the day they look, from [now].
String paywallSmallPrint(
  PaywallPlan plan, {
  required String price,
  TrialLength? trial,
  required DateTime now,
}) {
  if (plan == PaywallPlan.lifetime) {
    return '$price charged once. Nothing renews.';
  }
  if (trial != null) {
    final date = DateFormat('d MMM').format(trial.chargeDate(now));
    return '${trial.phrase} free, then $price ${_per(plan)}, charged on '
        '$date unless you cancel.';
  }
  return '$price charged today, then every ${_every(plan)} until you cancel.';
}

/// What happened at the door that opened the paywall, for its headline
/// (boards UX-2b, UX-2c). Without one the headline stays "Pro for the way
/// you travel".
sealed class PaywallMoment {
  const PaywallMoment();
}

/// The first Optimize: [saved] is the result card's number (zero when
/// they kept their own order or it saved nothing), on day [dayNumber]
/// (null when the trip has no first day to count from).
class OptimizedDayMoment extends PaywallMoment {
  const OptimizedDayMoment({required this.saved, this.dayNumber});

  final Duration saved;
  final int? dayNumber;
}

/// Adding past the free places: [count] new places, the first of them
/// their [nth] place; [name] when there is a single one.
class PlaceWaitingMoment extends PaywallMoment {
  const PlaceWaitingMoment({required this.nth, this.count = 1, this.name});

  final int nth;
  final int count;
  final String? name;
}

/// Auto-plan's Apply: [places] places onto [days] days.
class SortIntoDaysMoment extends PaywallMoment {
  const SortIntoDaysMoment({required this.places, required this.days});

  final int places;
  final int days;
}

/// The paywall's headline and the one line under it (none at the doors
/// that keep the general headline).
class PaywallHeadline {
  const PaywallHeadline(this.title, [this.line]);

  /// In sentence case; written in capitals.
  final String title;
  final String? line;
}

/// The headline everywhere no moment is known: the You tab, the trial
/// banner, copying a trip.
const generalPaywallHeadline = PaywallHeadline('Pro for the way you travel');

/// Below this, a saving is not the headline: "Day 1 is in order" instead.
const headlineSavingFloor = Duration(minutes: 5);

/// "1st", "2nd", "3rd", "6th", "11th", "22nd".
String ordinal(int n) {
  final teen = n % 100;
  if (teen >= 11 && teen <= 13) return '${n}th';
  return switch (n % 10) {
    1 => '${n}st',
    2 => '${n}nd',
    3 => '${n}rd',
    _ => '${n}th',
  };
}

/// The headline for [moment]. [freePlaces] is the free plan's allowance.
/// Honest by construction: Optimize stays free, so the line says what Pro
/// adds, and a place is only promised when paying adds it.
PaywallHeadline paywallHeadline(PaywallMoment? moment,
    {required int freePlaces}) {
  switch (moment) {
    case null:
      return generalPaywallHeadline;
    case OptimizedDayMoment(:final saved, :final dayNumber):
      // Non-breaking: "on Day 1" wraps as one piece.
      final onDay = dayNumber == null ? '' : ' on\u00a0Day\u00a0$dayNumber';
      final title = saved >= headlineSavingFloor
          ? 'You just saved ${Passport.savedLabel(saved)}$onDay'
          : dayNumber == null
              ? 'Your day is in order'
              : 'Day $dayNumber is in order';
      return PaywallHeadline(
        title,
        'Free plans stop at $freePlaces places. Pro takes every place the '
        'trip needs and sorts them into days.',
      );
    case PlaceWaitingMoment(:final nth, :final count, :final name):
      if (count > 1) {
        return PaywallHeadline(
          'Your $count new places are waiting',
          'Free plans stop at $freePlaces. Pick a plan and they are added '
              'straight away.',
        );
      }
      final what = (name == null || name.trim().isEmpty) ? 'it' : name.trim();
      return PaywallHeadline(
        'Your ${ordinal(nth)} place is waiting',
        'Free plans stop at $freePlaces. Pick a plan and $what is added '
            'straight away.',
      );
    case SortIntoDaysMoment(:final places, :final days):
      String n(int v, String one) => v == 1 ? '1 $one' : '$v ${one}s';
      return PaywallHeadline(
        'Sort ${n(places, 'place')} into ${n(days, 'day')}',
        'Looking at the plan is free. Pro puts every place on its day in '
            'one tap.',
      );
  }
}
