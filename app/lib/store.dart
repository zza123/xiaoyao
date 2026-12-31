import 'dart:convert';
import 'dart:math';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:sqflite_sqlcipher/sqflite.dart' hide Batch;
import 'domain.dart';

class InventoryShortage implements Exception {}

class MedicineStore {
  static const marks = ['已跳过', '不确定', '确认漏服', '未携带'];
  static bool taken(Map<String, Object?>? e) =>
      e != null && !marks.contains(e['status']);
  final Database db;
  MedicineStore(this.db);
  static Future<MedicineStore> open() async {
    const vault = FlutterSecureStorage();
    const key = 'medicine.db.v1';
    final path = '${await getDatabasesPath()}/medicine.db';
    var pass = await vault.read(key: key);
    if (pass == null) {
      if (await databaseExists(path)) throw StateError('本地密钥不可用，已保留原数据库');
      final random = Random.secure();
      pass = base64UrlEncode(List.generate(32, (_) => random.nextInt(256)));
      await vault.write(key: key, value: pass);
    }
    final database = await openDatabase(
      path,
      password: pass,
      version: 5,
      onUpgrade: upgrade,
      onConfigure: (db) async {
        if ((await db.rawQuery('PRAGMA cipher_version')).isEmpty) {
          throw StateError('加密服务不可用');
        }
        await db.execute('PRAGMA foreign_keys=ON');
      },
      onCreate: create,
    );
    return MedicineStore(database);
  }

  static Future<void> create(Database db, int version) async {
    for (final statement in [
      'CREATE TABLE member(id INTEGER PRIMARY KEY,name TEXT NOT NULL UNIQUE)',
      "INSERT INTO member VALUES(1,'自己')",
      'CREATE TABLE medicine(id INTEGER PRIMARY KEY,member INTEGER NOT NULL REFERENCES member(id),name TEXT NOT NULL,unit TEXT NOT NULL,repeats INTEGER NOT NULL DEFAULT 3 CHECK(repeats BETWEEN 0 AND 10),interval INTEGER NOT NULL DEFAULT 10 CHECK(interval BETWEEN 1 AND 180))',
      'CREATE TABLE plan(id INTEGER PRIMARY KEY,medicine INTEGER NOT NULL REFERENCES medicine(id),dose INTEGER NOT NULL CHECK(dose>0),minute INTEGER NOT NULL CHECK(minute BETWEEN 0 AND 1439),start TEXT NOT NULL,cycle TEXT NOT NULL)',
      'CREATE TABLE batch(id INTEGER PRIMARY KEY,medicine INTEGER NOT NULL REFERENCES medicine(id),remaining INTEGER NOT NULL CHECK(remaining>=0),expiry TEXT)',
      'CREATE TABLE intake(id INTEGER PRIMARY KEY,plan INTEGER NOT NULL REFERENCES plan(id),day TEXT NOT NULL,actual TEXT NOT NULL,created TEXT NOT NULL,status TEXT NOT NULL,revoked TEXT)',
      'CREATE UNIQUE INDEX active_event ON intake(plan,day) WHERE revoked IS NULL',
      'CREATE TABLE ledger(id INTEGER PRIMARY KEY,batch INTEGER NOT NULL REFERENCES batch(id),event INTEGER REFERENCES intake(id),delta INTEGER NOT NULL,reason TEXT NOT NULL,created TEXT NOT NULL)',
      'CREATE TABLE preference(name TEXT PRIMARY KEY,value TEXT NOT NULL)',
      'CREATE TABLE snooze(plan INTEGER NOT NULL REFERENCES plan(id),day TEXT NOT NULL,until TEXT NOT NULL,PRIMARY KEY(plan,day))',
      'CREATE TABLE stopped(plan INTEGER PRIMARY KEY REFERENCES plan(id),day TEXT NOT NULL)',
    ]) {
      await db.execute(statement);
    }
    if (version >= 2) await upgrade(db, 1, version);
  }

  static Future<void> upgrade(Database db, int old, int next) async {
    if (old < 3 && next >= 3) {
      await db.execute(
        "ALTER TABLE batch ADD COLUMN location TEXT NOT NULL DEFAULT '家里'",
      );
      await db.execute(
        "ALTER TABLE medicine ADD COLUMN lead INTEGER NOT NULL DEFAULT 7 CHECK(lead BETWEEN 0 AND 90)",
      );
      await db.execute(
        "CREATE TABLE purchase(id INTEGER PRIMARY KEY,batch INTEGER NOT NULL REFERENCES batch(id),price INTEGER CHECK(price>=0),shop TEXT NOT NULL,day TEXT NOT NULL)",
      );
    }
    if (old < 4 && next >= 4) {
      await db.execute(
        'CREATE TABLE sharing(medicine INTEGER PRIMARY KEY REFERENCES medicine(id),owner INTEGER NOT NULL REFERENCES medicine(id),CHECK(owner!=medicine))',
      );
      await db.execute(
        'CREATE VIEW pool AS SELECT m.id medicine, coalesce(s.owner,m.id) root FROM medicine m LEFT JOIN sharing s ON m.id=s.medicine',
      );
      await db.execute(
        'CREATE VIEW visible_batch AS SELECT b.id,v.medicine,b.remaining,b.expiry,b.location FROM batch b JOIN pool a ON a.medicine=b.medicine JOIN pool v ON v.root=a.root',
      );
      await db.execute(
        "CREATE TABLE attachment(id INTEGER PRIMARY KEY, medicine INTEGER NOT NULL REFERENCES medicine(id),kind TEXT NOT NULL CHECK(kind IN ('box','photo','pdf')), title TEXT NOT NULL,body TEXT NOT NULL,notes TEXT NOT NULL,star INTEGER NOT NULL CHECK(star IN (0,1)))",
      );
    }
    if (old < 5 && next >= 5) {
      await db.execute(
        "CREATE TABLE profile(medicine INTEGER PRIMARY KEY REFERENCES medicine(id),details TEXT NOT NULL,threshold INTEGER CHECK(threshold>=0),tracking INTEGER NOT NULL CHECK(tracking IN (0,1)),verify INTEGER NOT NULL CHECK(verify IN (0,1)))",
      );
      await db.execute(
        "CREATE TABLE routine(id INTEGER PRIMARY KEY,medicine INTEGER NOT NULL REFERENCES medicine(id),label TEXT NOT NULL,shift INTEGER NOT NULL CHECK(shift BETWEEN -720 AND 720),dose INTEGER NOT NULL CHECK(dose>0),active INTEGER NOT NULL CHECK(active IN (0,1)))",
      );
      await db.execute(
        "CREATE TABLE anchor(routine INTEGER NOT NULL REFERENCES routine(id),day TEXT NOT NULL,minute INTEGER NOT NULL CHECK(minute BETWEEN 0 AND 1439),plan INTEGER NOT NULL REFERENCES plan(id),PRIMARY KEY(routine,day))",
      );
      await db.execute(
        "CREATE TABLE detached(event INTEGER NOT NULL REFERENCES intake(id),batch INTEGER NOT NULL REFERENCES batch(id),PRIMARY KEY(event,batch))",
      );
    }
    if (old < 2) {
      await db.execute(
        'ALTER TABLE intake ADD COLUMN quantity INTEGER CHECK(quantity>0)',
      );
      await db.execute('ALTER TABLE intake ADD COLUMN note TEXT');
      await db.execute(
        'CREATE TABLE pause(id INTEGER PRIMARY KEY,plan INTEGER NOT NULL REFERENCES plan(id),start TEXT NOT NULL,finish TEXT NOT NULL CHECK(finish>=start))',
      );
      await db.execute(
        'CREATE TABLE recovery(id INTEGER PRIMARY KEY,created TEXT NOT NULL,reason TEXT NOT NULL,body TEXT NOT NULL)',
      );
    }
  }

  static String stamp() => DateTime.now().toUtc().toIso8601String();
  Future<int> share(int source, int person) => db.transaction((tx) async {
    final item = (await tx.rawQuery(
      'SELECT m.*,p.root FROM medicine m JOIN pool p ON p.medicine=m.id WHERE m.id=?',
      [source],
    )).single;
    final existing = await tx.rawQuery(
      'SELECT m.id FROM medicine m JOIN pool p ON p.medicine=m.id WHERE m.member=? AND (p.root=? OR (m.name=? AND m.unit=?))',
      [person, item['root'], item['name'], item['unit']],
    );
    if (existing.isNotEmpty) throw const FormatException('该成员已有同名同单位药品，未合并库存');
    if ((await tx.query(
      'profile',
      where: 'medicine=? AND tracking=0',
      whereArgs: [source],
    )).isNotEmpty) {
      throw const FormatException('请先开启库存管理');
    }
    final id = await tx.insert('medicine', {
      'member': person,
      'name': item['name'],
      'unit': item['unit'],
      'lead': item['lead'],
    });
    await tx.insert('sharing', {'medicine': id, 'owner': item['root']});
    return id;
  });
  Future<void> postpone(Plan plan, DateTime at, {DateTime? target}) async {
    final until = target ?? at.add(const Duration(minutes: 10));
    if (!until.isAfter(at) || plan.on(at).isAfter(at)) {
      throw const FormatException('请选择到点后的未来时间');
    }
    if (dateKey(until) != dateKey(at)) {
      throw const FormatException('已接近午夜，本次提醒不可跨天延后');
    }
    await db.insert('snooze', {
      'day': dateKey(at),
      'plan': plan.id,
      'until': until.toUtc().toIso8601String(),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> stop(Plan plan) async {
    await db.insert('stopped', {
      'day': dateKey(DateTime.now()),
      'plan': plan.id,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  Future<bool> addSlot(
    int medicine,
    int dose,
    int minute,
    Cycle cycle,
  ) => db.transaction((tx) async {
    if (dose <= 0) throw const FormatException('用量必须大于零');
    final clash = await tx.rawQuery(
      "SELECT p.id FROM plan p LEFT JOIN stopped s ON s.plan=p.id WHERE p.medicine=? AND p.minute=? AND s.plan IS NULL AND p.cycle NOT IN ('prn','once')",
      [medicine, minute],
    );
    if (clash.isNotEmpty) return false;
    await tx.insert('plan', {
      'medicine': medicine,
      'dose': dose,
      'minute': minute,
      'cycle': cycle.name,
      'start': dateKey(DateTime.now()),
    });
    return true;
  });

  Future<int> addMedicine(
    int member,
    String name,
    String unit,
    int stock,
    int dose,
    int minute,
    DateTime start,
    Cycle cycle,
  ) => db.transaction((tx) async {
    if (name.trim().isEmpty || unit.trim().isEmpty || stock < 0 || dose <= 0) {
      throw const FormatException('请核对药品和数量');
    }
    final mid = await tx.insert('medicine', {
      'member': member,
      'name': name.trim(),
      'unit': unit.trim(),
    });
    if (cycle != Cycle.prn) {
      await tx.insert('plan', {
        'medicine': mid,
        'dose': dose,
        'minute': minute,
        'start': dateKey(start),
        'cycle': cycle.name,
      });
    }
    if (stock > 0) await _refill(tx, mid, stock, null);
    return mid;
  });
  Future<void> refill(
    int mid,
    int amount,
    String? expiry, {
    String location = '家里',
    int? price,
    String shop = '',
    String? day,
  }) => db.transaction((tx) async {
    final id = await _refill(tx, mid, amount, expiry, location: location);
    await tx.insert('purchase', {
      'batch': id,
      'price': price,
      'shop': shop.trim(),
      'day': day ?? dateKey(DateTime.now()),
    });
  });
  static Future<int> _refill(
    Transaction tx,
    int mid,
    int amount,
    String? expiry, {
    String location = '家里',
    String reason = '补充',
  }) async {
    if (amount <= 0) throw const FormatException('增加数量须大于零');
    final batch = await tx.insert('batch', {
      'medicine': mid,
      'remaining': amount,
      'expiry': expiry,
      if (location.trim().isNotEmpty && location.trim() != '家里')
        'location': location.trim(),
    });
    await tx.insert('ledger', {
      'batch': batch,
      'delta': amount,
      'reason': reason,
      'created': stamp(),
    });
    return batch;
  }

  Future<void> adjust(
    int batch,
    int amount, {
    String? destination,
    String reason = '实物校准',
  }) => db.transaction((tx) async {
    final row = (await tx.query(
      'batch',
      where: 'id=?',
      whereArgs: [batch],
    )).single;
    final left = row['remaining'] as int;
    if (amount < 0) throw const FormatException('数量不能为负数');
    if (destination != null) {
      destination = destination!.trim();
      if (destination!.isEmpty ||
          destination == row['location'] ||
          amount == 0 ||
          amount > left) {
        throw const FormatException('请核对目标位置和转移数量');
      }
      await _refill(
        tx,
        row['medicine'] as int,
        amount,
        row['expiry'] as String?,
        location: destination!,
        reason: "从${row['location']}转入",
      );
    }
    final delta = destination == null ? amount - left : -amount;
    if (delta == 0) return;
    await tx.update(
      'batch',
      {'remaining': left + delta},
      where: 'id=?',
      whereArgs: [batch],
    );
    await tx.insert('ledger', {
      'batch': batch,
      'delta': delta,
      'reason': destination == null ? reason : '转至$destination',
      'created': stamp(),
    });
  });

  static Future<void> _debit(
    Transaction tx,
    Plan p,
    int event,
    int amount,
  ) async {
    final rows = await tx.query(
      'visible_batch',
      where: 'medicine=?',
      whereArgs: [p.medicine],
    );
    final parts = allocate(rows.map(Batch.from), amount, DateTime.now());
    if (parts.isEmpty) throw InventoryShortage();
    for (final e in parts.entries) {
      await tx.rawUpdate('UPDATE batch SET remaining=remaining-? WHERE id=?', [
        e.value,
        e.key,
      ]);
      await tx.insert('ledger', {
        'batch': e.key,
        'event': event,
        'delta': -e.value,
        'reason': '确认',
        'created': stamp(),
      });
    }
  }

  Future<bool> confirm(
    Plan p,
    DateTime day,
    DateTime actual, {
    bool defer = false,
    bool calibrated = false,
    String? mark,
    int? quantity,
    String? note,
  }) => db.transaction(
    (tx) => _record(
      tx,
      p,
      day,
      actual,
      defer: defer,
      calibrated: calibrated,
      mark: mark,
      quantity: quantity,
      note: note,
    ),
  );

  Future<void> confirmGroup(int member, DateTime day, List<Plan> selected) =>
      db.transaction((tx) async {
        final at = DateTime.now();
        if (selected.isEmpty || days(at, day) != 0) {
          throw const FormatException('请重新核对今日计划');
        }
        for (final p in selected) {
          final allowed = await tx.rawQuery(
            """
        SELECT p.id FROM plan p JOIN medicine m ON p.medicine=m.id
        WHERE m.member=? AND p.id=? AND p.medicine=? AND p.dose=? AND p.minute=?
        AND NOT EXISTS(SELECT 1 FROM stopped s WHERE s.plan=p.id)
        AND NOT EXISTS(SELECT 1 FROM pause h WHERE h.plan=p.id AND ? BETWEEN h.start AND h.finish)
      """,
            [member, p.id, p.medicine, p.dose, p.minute, dateKey(day)],
          );
          if (allowed.isEmpty ||
              p.minute != selected.first.minute ||
              p.on(day).isAfter(at) ||
              !await _record(tx, p, day, at)) {
            throw const FormatException('计划或记录已变化，本批未保存，请重新核对');
          }
        }
      });
  Future<bool> _record(
    Transaction tx,
    Plan p,
    DateTime day,
    DateTime actual, {
    bool defer = false,
    bool calibrated = false,
    String? mark,
    int? quantity,
    String? note,
  }) async {
    final amount = quantity ?? p.dose;
    if (amount <= 0 || amount > p.dose || (quantity != null && mark != null)) {
      throw const FormatException('实际数量需大于零且不超过计划量');
    }
    if (mark != null && !marks.contains(mark)) throw ArgumentError.value(mark);
    if (!(p.applies(day) || p.cycle == Cycle.prn && days(day, p.start) == 0) ||
        actual.isAfter(DateTime.now()) ||
        days(day, DateTime.now()) > 0) {
      throw const FormatException('请核对计划和实际时间');
    }
    if ((await tx.query(
      'intake',
      where: 'plan=? AND day=? AND revoked IS NULL',
      whereArgs: [p.id, dateKey(day)],
    )).isNotEmpty) {
      return false;
    }
    final disabled = (await tx.query(
      'profile',
      where: 'medicine=? AND tracking=0',
      whereArgs: [p.medicine],
    )).isNotEmpty;
    final id = await tx.insert('intake', {
      'plan': p.id,
      'day': dateKey(day),
      'actual': actual.toUtc().toIso8601String(),
      'created': stamp(),
      'status':
          mark ??
          (calibrated
              ? '已校准'
              : disabled
              ? '不计库存'
              : defer
              ? '待核对'
              : '已扣减'),
      'quantity': ?quantity,
      'note': ?note,
    });
    if (!defer && !disabled && !calibrated && mark == null) {
      await _debit(tx, p, id, amount);
    }
    return true;
  }

  Future<void> asNeeded(
    int medicine,
    int amount,
    DateTime at, {
    bool defer = false,
  }) => db.transaction((tx) async {
    if (amount <= 0 || at.isAfter(DateTime.now())) {
      throw const FormatException('请检查数量和实际时间');
    }
    final minute = at.hour * 60 + at.minute;
    final same = await tx.rawQuery(
      "SELECT p.id FROM plan p JOIN intake i ON i.plan=p.id WHERE p.medicine=? AND p.cycle='prn' AND p.start=? AND p.minute=? AND i.revoked IS NULL",
      [medicine, dateKey(at), minute],
    );
    if (same.isNotEmpty) throw const FormatException('同一分钟已有按需记录，请先核对');
    final id = await tx.insert('plan', {
      'medicine': medicine,
      'dose': amount,
      'minute': minute,
      'start': dateKey(at),
      'cycle': 'prn',
    });
    await _record(
      tx,
      Plan(id, medicine, amount, minute, at, Cycle.prn),
      at,
      at,
      defer: defer,
    );
  });
  Future<void> separate(int medicine) => db.transaction((tx) async {
    await tx.delete('sharing', where: 'medicine=?', whereArgs: [medicine]);
    await tx.execute(
      """INSERT OR IGNORE INTO detached(event,batch)
      SELECT l.event,l.batch FROM ledger l JOIN intake i ON l.event=i.id JOIN plan p ON i.plan=p.id
      JOIN batch b ON l.batch=b.id JOIN pool a ON a.medicine=p.medicine JOIN pool c ON c.medicine=b.medicine
      WHERE a.root!=c.root AND (p.medicine=? OR b.medicine=?)""",
      [medicine, medicine],
    );
  });
  Future<void> reconcile(int event) => db.transaction((tx) async {
    final plans = await tx.rawQuery(
      "SELECT p.*,i.quantity FROM plan p JOIN intake i ON p.id=i.plan WHERE i.id=? AND i.revoked IS NULL AND i.status='待核对'",
      [event],
    );
    if (plans.isEmpty) return;
    final p = Plan.from(plans.first);
    await _debit(tx, p, event, plans.first['quantity'] as int? ?? p.dose);
    await tx.update(
      'intake',
      {'status': '已扣减'},
      where: 'id=?',
      whereArgs: [event],
    );
  });
  Future<void> undo(int event) => db.transaction((tx) async {
    if (await tx.update(
          'intake',
          {'revoked': stamp()},
          where: 'id=? AND revoked IS NULL',
          whereArgs: [event],
        ) ==
        0) {
      return;
    }
    for (final r in await tx.query(
      'ledger',
      where: 'event=? AND delta<0',
      whereArgs: [event],
    )) {
      final n = -(r['delta'] as int);
      await tx.rawUpdate('UPDATE batch SET remaining=remaining+? WHERE id=?', [
        n,
        r['batch'],
      ]);
      await tx.insert('ledger', {
        'batch': r['batch'],
        'event': event,
        'delta': n,
        'reason': '撤销',
        'created': stamp(),
      });
    }
  });
  Future<void> set(String name, String value) async {
    await db.insert('preference', {
      'name': name,
      'value': value,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<String?> get(String name) async {
    final rows = await db.query(
      'preference',
      where: 'name=?',
      whereArgs: [name],
    );
    return rows.isEmpty ? null : rows.first['value'] as String;
  }
}
