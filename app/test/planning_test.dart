import 'dart:ffi' show DynamicLibrary;
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' hide Batch;
import 'package:sqlite3/open.dart';
import 'package:xiaoyao/domain.dart';
import 'package:xiaoyao/planning.dart';
import 'package:xiaoyao/store.dart';
import 'package:xiaoyao/records.dart';
import 'package:xiaoyao/forecast.dart';

void main() {
  if (Platform.isWindows) {
    open.overrideFor(
      OperatingSystem.windows,
      () => DynamicLibrary.open('winsqlite3.dll'),
    );
  }
  final today = dateOnly(DateTime.now());
  late MedicineStore s;
  late int id;
  setUp(() async {
    final db = await databaseFactoryFfiNoIsolate.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: 5,
        onCreate: MedicineStore.create,
        onConfigure: (db) => db.execute('PRAGMA foreign_keys=ON'),
      ),
    );
    s = MedicineStore(db);
    id = await s.addMedicine(1, '样品', '片', 600, 1, 480, today, Cycle.prn);
  });
  tearDown(() async => s.db.close());
  test('as-needed records do not generate reminders or missed days', () async {
    expect(await s.db.query('plan'), isEmpty);
    await s.asNeeded(id, 125, today);
    await expectLater(s.asNeeded(id, 125, today), throwsFormatException);
    final p = Plan.from((await s.db.query('plan')).single);
    expect(p.applies(today), isFalse);
    expect((await supplies(s, today))[id]!.shortOn, isNull);
    await s.undo(1);
    expect((await s.db.query('batch')).single['remaining'], 600);
    await Records(s).check();
  });
  test('uneven hourly interval keeps its phase across midnight', () async {
    final series = hourSeries(
      id,
      100,
      today,
      1380,
      7,
      dateKey(nextDay(today, 8)),
    );
    await insertSeries(s, series);
    final plans = (await s.db.query('plan')).map(Plan.from);
    final times = <int>[];
    for (int i = 0; i <= 10; i++) {
      for (final p in plans) {
        if (p.applies(nextDay(today, i))) times.add(i * 1440 + p.minute);
      }
    }
    times.sort();
    expect(times, [for (int t = 1380; t < 9 * 1440; t += 420) t]);
    await expectLater(insertSeries(s, series), throwsFormatException);
    await Records(s).restore(await Records(s).export());
  });
  test(
    'custom rules skip missing dates, match leap days and honor course boundaries',
    () {
      final d = DateTime(2028, 1, 1);
      final rule = ScheduleRule('每月指定日', picks: [29, 31], finish: '2028-02-29');
      expect(rule.matches(d, DateTime(2028, 2, 29)), isTrue);
      expect(rule.matches(d, DateTime(2028, 3, 31)), isFalse);
      expect(
        ScheduleRule(
          '自选日期',
          picks: [20280229],
        ).matches(d, DateTime(2028, 2, 29)),
        isTrue,
      );
      expect(
        () => ScheduleRule('自选日期', picks: [20270229]),
        throwsFormatException,
      );
      final repeat = ScheduleRule('循环服停', every: 2, picks: [3]);
      expect(List.generate(6, (i) => repeat.matches(d, nextDay(d, i))), [
        true,
        true,
        false,
        false,
        false,
        true,
      ]);
    },
  );
  test(
    'event does not create a task until a time is supplied, only once per day',
    () async {
      await s.db.insert('routine', {
        'medicine': id,
        'label': '早餐',
        'shift': -30,
        'dose': 100,
        'active': 1,
      });
      final r = (await s.db.query('routine')).single;
      expect(await s.db.query('plan'), isEmpty);
      await triggerEvent(s, r, today.add(const Duration(hours: 8)));
      await expectLater(triggerEvent(s, r, today), throwsFormatException);
      await Records(s).restore(await Records(s).export());
      final p = Plan.from((await s.db.query('plan')).single);
      expect(p.minute, 450);
      expect(p.applies(nextDay(today, 1)), isFalse);
    },
  );
  test(
    'separation preserves old withdrawals and reverses them to the original batch',
    () async {
      final person = await s.db.insert('member', {'name': '家人'});
      final child = await s.share(id, person);
      await s.asNeeded(child, 100, today);
      await s.separate(child);
      await Records(s).restore(await Records(s).export());
      expect(
        await s.db.query(
          'visible_batch',
          where: 'medicine=?',
          whereArgs: [child],
        ),
        isEmpty,
      );
      await s.undo(1);
      expect((await s.db.query('batch')).single['remaining'], 600);
      await Records(s).check();
    },
  );
  test(
    'stock threshold works without a fixed plan and disabling tracking prevents debits',
    () async {
      await s.db.insert('profile', {
        'medicine': id,
        'details': '{}',
        'tracking': 1,
        'verify': 0,
        'threshold': 600,
      });
      expect((await supplies(s, today))[id]!.needsOrder(today), isTrue);
      await s.db.update('profile', {'tracking': 0});
      await s.asNeeded(id, 100, today);
      expect((await s.db.query('batch')).single['remaining'], 600);
      expect((await supplies(s, today)).containsKey(id), isFalse);
      await Records(s).restore(await Records(s).export());
    },
  );
}
