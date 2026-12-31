import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:xiaoyao/domain.dart';
import 'package:xiaoyao/forecast.dart';
import 'package:xiaoyao/reminders.dart';

void main() {
  test(
    'overnight quiet hours use silent channel unless another due item needs sound',
    () {
      final rule = QuietHours.parse('1320-420')!;
      expect(rule.includes(1319), isFalse);
      expect(rule.includes(1320), isTrue);
      expect(rule.includes(419), isTrue);
      expect(rule.includes(420), isFalse);
      expect(QuietHours.parse('0-0'), isNull);
      final at = tz.TZDateTime(tz.UTC, 2026, 12, 30, 21, 55);
      final a = Plan(1, 1, 100, 1320, at, Cycle.daily, repeats: 0);
      final b = Plan(2, 2, 100, 1320, at, Cycle.daily, repeats: 0);
      for (final plans in [
        [a, b],
        [b, a],
      ]) {
        final both = ReminderService.buildSlots(
          at,
          plans,
          {},
          {},
          quiet: {1: rule},
        );
        expect(
          both.keys.every((id) => id < ReminderService.quietOffset),
          isTrue,
        );
        final solo = ReminderService.buildSlots(
          at,
          plans,
          {b.key(at)},
          {},
          quiet: {1: rule},
        );
        expect(solo.keys.first, greaterThan(ReminderService.quietOffset));
      }
    },
  );
  test('expired stock cannot mask the next expiry or supply alert', () {
    final at = tz.TZDateTime(tz.UTC, 2026, 12, 30, 8);
    final summary = forecast(
      now: at,
      lead: 7,
      batches: [
        const Batch(1, 30, '2026-12-29'),
        const Batch(2, 1, '2027-01-06'),
      ],
      plans: [],
      recorded: {},
      pauses: [],
    );
    final order = Supply(at, 1, 7, false, null);
    final slots = ReminderService.stockAlerts(at, [summary, order]);
    expect(
      slots.values.map(dateKey),
      unorderedEquals(['2026-12-30', '2027-01-06']),
    );
    expect(slots.values.every((v) => clockText(v) == '09:00'), isTrue);
    final later = tz.TZDateTime(tz.UTC, 2026, 12, 30, 11);
    expect(
      dateKey(ReminderService.stockAlerts(later, [order]).values.single),
      '2026-12-31',
    );
    expect(
      ReminderService.stockAlerts(at, [Supply(at, 1, 7, true, null)]),
      isEmpty,
    );
  });
  test('medicine repeat interval and disabled repeats', () {
    final at = tz.TZDateTime(tz.UTC, 2026, 12, 30, 7, 55);
    final a = Plan(1, 1, 100, 480, at, Cycle.daily, repeats: 0);
    final b = Plan(2, 2, 100, 540, at, Cycle.daily, repeats: 2, interval: 15);
    final slots = ReminderService.buildSlots(at, [a, b], {}, {});
    expect(slots.values.take(5).map(clockText), [
      '08:00',
      '09:00',
      '09:15',
      '09:30',
      '08:00',
    ]);
  });
  final now = tz.TZDateTime(tz.UTC, 2026, 12, 30, 7, 59);
  final p = Plan(1, 1, 100, 480, now, Cycle.daily);
  final q = Plan(2, 2, 100, 480, now, Cycle.daily);
  test('same time reminders coalesce, and confirming one keeps the other', () {
    final slots = ReminderService.buildSlots(now, [p, q], {p.key(now)}, {});
    expect(
      slots.values.where((t) => t.day == 30 && t.month == 12).map(clockText),
      ['08:00', '08:10', '08:20', '08:30'],
    );
    final finished = ReminderService.buildSlots(
      now,
      [p, q],
      {p.key(now), q.key(now)},
      {},
    );
    expect(finished.values.first.day, 31);
  });
  test('delay does not push notifications into tomorrow', () {
    final slots = ReminderService.buildSlots(
      now,
      [p],
      {},
      {1: tz.TZDateTime(tz.UTC, 2026, 12, 30, 23, 52)},
    );
    expect(slots.values.take(2).map(clockText), ['23:52', '08:00']);
  });
}
