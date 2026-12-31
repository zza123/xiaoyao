import 'dart:convert';
import 'dart:typed_data';
import 'package:xiaoyao/leaflets.dart';
import 'dart:ffi' show DynamicLibrary;
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' hide Batch;
import 'package:sqlite3/open.dart';
import 'package:xiaoyao/domain.dart';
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
  late MedicineStore store;
  late Records records;
  late Plan p;
  final now = DateTime.now();
  setUp(() async {
    final db = await databaseFactoryFfiNoIsolate.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: MedicineStore.create,
        onConfigure: (db) => db.execute('PRAGMA foreign_keys=ON'),
      ),
    );
    store = MedicineStore(db);
    records = Records(store);
    await store.addMedicine(1, '甲', '片', 1000, 100, 480, now, Cycle.daily);
    p = Plan.from((await db.query('plan')).first);

    await MedicineStore.upgrade(db, 1, 5);
  });
  tearDown(() async => store.db.close());
  test(
    'same-time selection is atomic and only selected medicines are debited',
    () async {
      for (final name in ['乙', '丙', '丁']) {
        await store.addMedicine(
          1,
          name,
          '片',
          name == '丁' ? 0 : 500,
          100,
          0,
          now,
          Cycle.daily,
        );
      }
      final list = (await store.db.query(
        'plan',
        where: 'minute=0',
        orderBy: 'id',
      )).map(Plan.from).toList();
      await expectLater(
        store.confirmGroup(1, now, list),
        throwsA(isA<InventoryShortage>()),
      );
      expect(await store.db.query('intake'), isEmpty);
      await store.confirmGroup(1, now, list.take(2).toList());
      expect((await store.db.query('intake')).length, 2);
      await expectLater(
        store.confirmGroup(1, now, [list.first]),
        throwsFormatException,
      );
      await records.check();
      expect(
        (await store.db.query(
          'batch',
          orderBy: 'id',
        )).map((r) => r['remaining']),
        [1000, 400, 400],
      );
    },
  );
  test('large local snapshot preserves Unicode across cursor chunks', () async {
    final value = '说明书甲' * 200000;
    final id = await store.db.insert('recovery', {
      'body': value,
      'created': MedicineStore.stamp(),
      'reason': '测试',
    });
    expect(await records.localSnapshot(id), value);
  });
  test(
    'shared supply uses one balance, combined demand and reversible deductions',
    () async {
      final person = await store.db.insert('member', {'name': '家人'});
      final id = await store.share(1, person);
      await expectLater(store.share(1, person), throwsFormatException);
      expect(await store.addSlot(id, 100, 600, Cycle.daily), isTrue);
      final other = Plan.from(
        (await store.db.query(
          'plan',
          where: 'medicine=?',
          whereArgs: [id],
        )).single,
      );
      final forecasts = await supplies(store, now);
      expect(forecasts[id]!.shortOn, nextDay(now, 5));
      expect(forecasts[1]!.shortOn, forecasts[id]!.shortOn);
      await store.confirm(other, now, now);
      expect((await store.db.query('batch')).single['remaining'], 900);
      await store.refill(id, 100, null);
      await records.restore(await records.export());
      await store.undo((await store.db.query('intake')).single['id'] as int);
      await records.check();
      for (final m in [1, id]) {
        expect(
          (await store.db.rawQuery(
            'SELECT sum(remaining) n FROM visible_batch WHERE medicine=?',
            [m],
          )).single['n'],
          1100,
        );
      }
    },
  );
  test(
    'attachments survive restore, older backup has empty attachment and sharing lists',
    () async {
      final old = jsonDecode(await records.export());
      old['format'] = 2;
      old.remove('attachment');
      old.remove('sharing');
      await addFile(store, 1, 'box', '模拟药盒', Uint8List.fromList([1, 2, 3]));
      await expectLater(
        addFile(store, 1, 'pdf', '过大', Uint8List(1400001)),
        throwsFormatException,
      );
      final saved = await records.export();
      await records.restore(jsonEncode(old));
      expect(await store.db.query('attachment'), isEmpty);
      await records.restore(saved);
      expect((await store.db.query('attachment')).single['body'], 'AQID');
    },
  );
  test(
    'location transfer is atomic and purchase history survives restore',
    () async {
      await store.refill(
        1,
        500,
        '2030-01-01',
        location: '公司',
        shop: '测试药房',
        price: 1234,
      );
      await store.adjust(2, 150, destination: '随身包');
      await expectLater(
        store.adjust(2, 900, destination: '家里'),
        throwsFormatException,
      );
      final copy = await records.export();
      await store.adjust(2, 0, reason: '清理');
      await records.restore(copy);
      final batches = await store.db.query('batch', orderBy: 'id');
      expect(batches.map((r) => r['remaining']), [1000, 350, 150]);
      expect(batches.last['expiry'], '2030-01-01');
      expect(batches.last['location'], '随身包');
      expect((await store.db.query('purchase')).single['price'], 1234);
      await records.check();
    },
  );
  test(
    'old backup imports with default location and alert lead time',
    () async {
      final old = jsonDecode(await records.export());
      old['format'] = 1;
      old.remove('purchase');
      old['batch'][0].remove('location');
      old['medicine'][0].remove('lead');
      await records.restore(jsonEncode(old));
      expect((await store.db.query('batch')).first['location'], '家里');
      expect((await store.db.query('medicine')).first['lead'], 7);
    },
  );
  test('forecast skips recorded days, pauses and expired stock', () {
    final f = forecast(
      now: now,
      lead: 7,
      plans: [p],
      batches: [Batch(1, 200, dateKey(now)), const Batch(2, 100)],
      recorded: {p.key(now)},
      pauses: [
        {
          'plan': 1,
          'start': dateKey(nextDay(now, 1)),
          'finish': dateKey(nextDay(now, 1)),
        },
      ],
    );
    expect(f.shortOn, nextDay(now, 3));
    expect(f.needsOrder(now), isTrue);
    expect(f.missing, 100);
  });
  Future<int> left() async =>
      (await store.db.query('batch')).first['remaining'] as int;
  test(
    'migrate, restore and undo partial dose without affecting the original quantity',
    () async {
      await store.confirm(p, now, now, quantity: 25, note: '复核');
      expect(await left(), 975);
      final copy = await records.export();
      await store.undo(1);
      expect(await left(), 1000);
      await records.restore(copy);
      expect(await left(), 975);
      final rows = await records.report(1, null, now, now);
      expect(rows.last[4], '0.25 片');
      expect(rows.last[8], '复核');
      await store.undo(1);
      expect(await left(), 1000);
      await records.check();
    },
  );
  test(
    'invalid ledger and unsupported fields do not replace live data',
    () async {
      final data = jsonDecode(await records.export());
      data['batch'][0]['remaining'] = 123;
      await expectLater(
        records.restore(jsonEncode(data)),
        throwsFormatException,
      );
      expect(await left(), 1000);
      expect(await store.db.query('recovery'), isEmpty);
      data['medicine'][0]['other'] = 'x';
      await expectLater(
        records.restore(jsonEncode(data)),
        throwsFormatException,
      );
      await records.check();
    },
  );
  test('deferred partial intake reconciles only actual dose', () async {
    await store.confirm(p, now, now, quantity: 50, defer: true);
    await store.reconcile(1);
    expect(await left(), 950);
    await records.check();
  });
  test(
    'snapshots once per day and at most seven, recover previous state',
    () async {
      await records.daily();
      await records.daily();
      expect(await store.db.query('recovery'), hasLength(1));
      final initial = await records.export();
      await store.confirm(p, now, now);
      await records.restore(initial);
      final before = (await store.db.query(
        'recovery',
        orderBy: 'id DESC',
      )).first;
      await records.restore(before['body'] as String);
      expect(await left(), 900);
      for (var i = 0; i < 8; i++) {
        await records.restore(initial);
      }
      expect(await store.db.query('recovery'), hasLength(7));
    },
  );
  test(
    'pause includes end date and report filters member and medicine',
    () async {
      await store.db.insert('pause', {
        'plan': 1,
        'start': dateKey(now),
        'finish': dateKey(nextDay(now, 1)),
      });
      final r = await store.db.query('pause');
      expect(onPause(r, 1, nextDay(now, 1)), isTrue);
      expect(onPause(r, 1, nextDay(now, 2)), isFalse);
      await expectLater(
        records.report(2, null, now, now),
        throwsFormatException,
      );
      await expectLater(records.report(1, 2, now, now), throwsFormatException);
    },
  );
}
