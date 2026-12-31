import 'dart:convert';

// Store quantities in hundredths of the chosen unit.
int units(String text) {
  final parts = text.trim().split('.');
  if (!RegExp(r'^\d{1,7}(\.\d{1,2})?$').hasMatch(text.trim())) {
    throw const FormatException('数量请填非负数，最多两位小数');
  }
  return int.parse(parts.first) * 100 +
      (parts.length == 1 ? 0 : int.parse(parts.last.padRight(2, '0')));
}

String display(int value) =>
    (value / 100).toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');
String dateKey(DateTime d) => d.toIso8601String().substring(0, 10);
String clockText(DateTime d) => d.toIso8601String().substring(11, 16);
DateTime dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);
DateTime nextDay(DateTime d, int n) => DateTime(d.year, d.month, d.day + n);
int days(DateTime date, DateTime start) => DateTime.utc(
  date.year,
  date.month,
  date.day,
).difference(DateTime.utc(start.year, start.month, start.day)).inDays;

enum Cycle {
  daily('每天'),
  alternate('隔天'),
  weekly('每周同一天'),
  course('连续 7 天'),
  rotating('服 7 天停 7 天'),
  weekdays('周一至周五'),
  monthly('每月同日'),
  once('仅一次'),
  prn('按需记录'),
  custom('自定义');

  final String label;
  const Cycle(this.label);
  bool matches(DateTime start, DateTime d) {
    final n = days(d, start);
    if (n < 0) return false;
    return switch (this) {
      daily => true,
      alternate => n.isEven,
      weekly => n % 7 == 0,
      course => n < 7,
      rotating => n % 14 < 7,
      weekdays => d.weekday <= 5,
      monthly => d.day == start.day,
      once => n == 0,
      prn || custom => false,
    };
  }
}

typedef Row = Map<String, Object?>;

class ScheduleRule {
  final String type;
  final int every;
  final String finish;
  final List<int> picks;
  static const types = ['每隔天数', '指定星期', '每月指定日', '自选日期', '循环服停'];
  ScheduleRule(
    this.type, {
    this.every = 1,
    this.finish = '',
    this.picks = const [],
  }) {
    if (!types.contains(type) ||
        every < 1 ||
        every > 3650 ||
        picks.length > 366) {
      throw const FormatException('周期参数无效');
    }
    if (finish.isNotEmpty && dateKey(DateTime.parse(finish)) != finish) {
      throw const FormatException('结束日期无效');
    }
    if (type != '每隔天数' && picks.isEmpty) {
      throw const FormatException('请先选择日期或周期');
    }
    for (final n in picks) {
      if (n < 1 ||
          n >
              switch (type) {
                '指定星期' => 7,
                '每月指定日' => 31,
                '自选日期' => 99991231,
                _ => 3650,
              }) {
        throw const FormatException('日期或周期超出范围');
      }
      if (type == '自选日期' &&
          dateKey(
                DateTime(n ~/ 10000, n ~/ 100 % 100, n % 100),
              ).replaceAll('-', '') !=
              '$n') {
        throw const FormatException('日历日期无效');
      }
    }
  }
  factory ScheduleRule.decode(String encoded) {
    final value = jsonDecode(encoded) as Map<String, dynamic>;
    return ScheduleRule(
      value['type'],
      every: value['every'],
      finish: value['finish'],
      picks: (value['picks'] as List).cast<int>(),
    );
  }
  String encode() => jsonEncode({
    'type': type,
    'every': every,
    'finish': finish,
    'picks': picks,
  });
  bool matches(DateTime start, DateTime day) {
    final n = days(day, start);
    if (n < 0 || finish.isNotEmpty && dateKey(day).compareTo(finish) > 0) {
      return false;
    }
    return switch (type) {
      '指定星期' => picks.contains(day.weekday),
      '每月指定日' => picks.contains(day.day),
      '自选日期' => picks.contains(day.year * 10000 + day.month * 100 + day.day),
      '循环服停' => n % (every + picks.first) < every,
      _ => n % every == 0,
    };
  }
}

bool onPause(List<Row> ranges, int id, DateTime day) {
  final key = dateKey(day);
  return ranges.any(
    (r) =>
        r['plan'] == id &&
        (r['start'] as String).compareTo(key) <= 0 &&
        (r['finish'] as String).compareTo(key) >= 0,
  );
}

class Plan {
  final int id, medicine, dose, minute;
  final DateTime start;
  final Cycle cycle;
  final ScheduleRule? rule;
  final int repeats, interval;
  Plan(
    this.id,
    this.medicine,
    this.dose,
    this.minute,
    this.start,
    this.cycle, {
    this.repeats = 3,
    this.rule,
    this.interval = 10,
  });
  factory Plan.from(Row r) => Plan(
    r['id'] as int,
    r['medicine'] as int,
    r['dose'] as int,
    r['minute'] as int,
    DateTime.parse(r['start'] as String),
    (r['cycle'] as String).startsWith('{')
        ? Cycle.custom
        : Cycle.values.byName(r['cycle'] as String),
    rule: (r['cycle'] as String).startsWith('{')
        ? ScheduleRule.decode(r['cycle'] as String)
        : null,
    repeats: r['repeats'] as int? ?? 3,
    interval: r['interval'] as int? ?? 10,
  );
  DateTime on(DateTime date) =>
      DateTime(date.year, date.month, date.day, minute ~/ 60, minute % 60);
  bool applies(DateTime d) =>
      rule?.matches(start, d) ?? cycle.matches(start, d);
  String get label => rule?.type ?? cycle.label;
  String key(DateTime d) => '$id/${dateKey(d)}';
}

class Batch {
  final int id, remaining;
  final String? expiry;
  const Batch(this.id, this.remaining, [this.expiry]);
  factory Batch.from(Row r) =>
      Batch(r['id'] as int, r['remaining'] as int, r['expiry'] as String?);
  bool usable(DateTime d) =>
      expiry == null || expiry!.compareTo(dateKey(d)) >= 0;
}

Map<int, int> allocate(Iterable<Batch> batches, int amount, DateTime date) {
  if (amount <= 0) throw ArgumentError.value(amount);
  final sorted =
      batches.where((b) => b.usable(date) && b.remaining > 0).toList()..sort(
        (a, b) =>
            (a.expiry ?? '9999-12-31').compareTo(b.expiry ?? '9999-12-31'),
      );
  final result = <int, int>{};
  for (final batch in sorted) {
    final use = amount < batch.remaining ? amount : batch.remaining;
    result[batch.id] = use;
    amount -= use;
    if (amount == 0) return result;
  }
  return {};
}

int requiredFor(Iterable<Plan> plans, DateTime from, int count) {
  if (count < 1 || count > 366) throw RangeError.range(count, 1, 366);
  var total = 0;
  for (var i = 0; i < count; i++) {
    for (final p in plans) {
      if (p.applies(nextDay(from, i))) total += p.dose;
    }
  }
  return total;
}
