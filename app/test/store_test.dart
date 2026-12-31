import 'dart:ffi';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sqlite3/open.dart';
import 'package:xiaoyao/domain.dart';
import 'package:xiaoyao/store.dart';

void main() {
  if (Platform.isWindows) {
    open.overrideFor(
      OperatingSystem.windows,
      () => DynamicLibrary.open('winsqlite3.dll'),
    );
  }
  late MedicineStore s;
  late Plan plan;
  final now = DateTime.now();
  Future<int> amount() async =>
      (await s.db.rawQuery('SELECT sum(remaining) AS n FROM batch')).single['n']
          as int;
  setUp(() async {
    final db = await databaseFactoryFfiNoIsolate.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(version: 5, onCreate: MedicineStore.create),
    );
    s = MedicineStore(db);
    await s.addMedicine(1, '模拟', '片', 100, 150, 480, now, Cycle.daily);
    plan = Plan.from((await db.query('plan')).single);
  });
  tearDown(() async => s.db.close());
  test(
    'uncertain, skipped and missed do not count as taken or debit inventory',
    () async {
      for (final mark in MedicineStore.marks) {
        await s.confirm(plan, now, now, mark: mark);
        final record = (await s.db.query(
          'intake',
          where: 'revoked IS NULL',
        )).single;
        expect(MedicineStore.taken(record), isFalse);
        await s.undo(record['id'] as int);
        expect(await amount(), 100);
      }
    },
  );
  test('duplicate slot is rejected, stopped slot may be replaced', () async {
    expect(await s.addSlot(1, 100, 480, Cycle.daily), isFalse);
    await s.stop(plan);
    expect(await s.addSlot(1, 100, 480, Cycle.daily), isTrue);
    expect(await s.addSlot(1, 50, 720, Cycle.weekly), isTrue);
    expect(await s.db.query('plan'), hasLength(3));
  });
  test('snooze replaces prior delay and refuses midnight rollover', () async {
    await s.postpone(plan, DateTime(2026, 12, 30, 12, 30));
    await s.postpone(plan, DateTime(2026, 12, 30, 12, 34));
    final until = DateTime(2026, 12, 30, 13, 45);
    await s.postpone(plan, DateTime(2026, 12, 30, 12, 34), target: until);
    expect(
      (await s.db.query('snooze')).single['until'],
      until.toUtc().toIso8601String(),
    );
    await expectLater(
      s.postpone(plan, until, target: until),
      throwsFormatException,
    );
    expect(await s.db.query('snooze'), hasLength(1));
    await expectLater(
      s.postpone(plan, DateTime(2026, 12, 30, 23, 55)),
      throwsFormatException,
    );
  });
  test(
    'shortage rolls back, deferred confirmation can be reconciled exactly once',
    () async {
      await expectLater(
        s.confirm(plan, now, now),
        throwsA(isA<InventoryShortage>()),
      );
      expect(await s.db.query('intake'), isEmpty);
      expect(await amount(), 100);
      await s.confirm(plan, now, now, defer: true);
      await s.refill(1, 100, dateKey(now));
      await s.reconcile(1);
      await s.reconcile(1);
      expect(await amount(), 50);
      await s.undo(1);
      await s.undo(1);
      expect(await amount(), 200);
      expect((await s.db.query('batch')).map((r) => r['remaining']), [
        100,
        100,
      ]);
    },
  );
  test('duplicate confirmation from concurrent entry points', () async {
    await s.refill(1, 500, null);
    final results = await Future.wait([
      s.confirm(plan, now, now),
      s.confirm(plan, now, now),
    ]);
    expect(results.where((r) => r).length, 1);
    expect(await amount(), 450);
  });
}
