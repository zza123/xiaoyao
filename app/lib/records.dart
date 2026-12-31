import 'dart:convert';
import 'dart:typed_data';
import 'package:sqflite_sqlcipher/sqflite.dart' hide Batch;
import 'store.dart';
import 'domain.dart';

class Records {
  final MedicineStore store;
  Records(this.store);
  static const tables = [
    'member',
    'medicine',
    'plan',
    'batch',
    'intake',
    'ledger',
    'preference',
    'snooze',
    'stopped',
    'pause',
    'purchase',
    'sharing',
    'attachment',
    'profile',
    'routine',
    'anchor',
    'detached',
  ];
  static const portablePreferences = ['theme', 'large', 'dark'];
  static bool portable(Object? key) =>
      portablePreferences.contains(key) ||
      (key is String && RegExp(r'^quiet:[1-9][0-9]*$').hasMatch(key));
  static const maxBytes = 16 * 1024 * 1024 - 52;
  static const columns = {
    'profile': 'medicine details threshold tracking verify',
    'routine': 'id medicine label shift dose active',
    'anchor': 'routine day minute plan',
    'detached': 'event batch',
    'sharing': 'medicine owner',
    'attachment': 'id medicine kind title body notes star',
    'member': 'id name',
    'medicine': 'id member name unit repeats interval lead',
    'plan': 'id medicine dose minute start cycle',
    'batch': 'id medicine remaining expiry location',
    'purchase': 'id batch price shop day',
    'intake': 'id plan day actual created status revoked quantity note',
    'ledger': 'id batch event delta reason created',
    'preference': 'name value',
    'snooze': 'plan day until',
    'stopped': 'plan day',
    'pause': 'id plan start finish',
  };
  static Future<String> snapshot(DatabaseExecutor tx) async {
    final data = <String, Object>{
      'format': 4,
      'created': MedicineStore.stamp(),
    };
    for (final table in tables) {
      final rows = await tx.query(table);
      data[table] = table == 'preference'
          ? rows.where((r) => portable(r['name'])).toList()
          : rows;
    }
    return jsonEncode(data);
  }

  Future<String> export() => store.db.transaction(snapshot);

  // Keep each cursor row small even for snapshots containing multiple photos.
  Future<String> localSnapshot(int id) => store.db.transaction((tx) async {
    const size = 256 * 1024;
    final bytes = BytesBuilder(copy: false);
    while (true) {
      final rows = await tx.rawQuery(
        'SELECT substr(CAST(body AS BLOB), ?, ?) AS part FROM recovery WHERE id=?',
        [bytes.length + 1, size, id],
      );
      if (rows.isEmpty) throw const FormatException('快照不存在');
      final part = rows.single['part'] as List<int>;
      bytes.add(part);
      if (bytes.length > maxBytes) throw const FormatException('快照超过 16 MB');
      if (part.length < size) return utf8.decode(bytes.takeBytes());
    }
  });

  static Map<String, dynamic> parse(String json) {
    if (utf8.encode(json).length > maxBytes) {
      throw const FormatException('备份超过 16 MB');
    }
    final data = jsonDecode(json) as Map<String, dynamic>;
    if (data['format'] == 1) {
      for (final batch in data['batch']) {
        batch['location'] = '家里';
      }
      for (final medicine in data['medicine']) {
        medicine['lead'] = 7;
      }
      data['purchase'] = [];
      data['format'] = 2;
    }
    if (data['format'] == 2) {
      data['sharing'] = [];
      data['attachment'] = [];
      data['format'] = 3;
    }
    if (data['format'] == 3) {
      for (final k in ['profile', 'routine', 'anchor', 'detached']) {
        data[k] = [];
      }
      data['format'] = 4;
    }
    if (data['format'] != 4) throw const FormatException('备份版本不支持');
    DateTime.parse(data['created'] as String);
    for (final name in tables) {
      final allowed = columns[name]!.split(' ');
      for (final r in (data[name] as List).cast<Map<String, dynamic>>()) {
        if (r.length != allowed.length || !allowed.every(r.containsKey)) {
          throw const FormatException('备份字段不完整');
        }
        for (final k in allowed) {
          final v = r[k];
          if (v == null &&
              [
                'expiry',
                'quantity',
                'note',
                'revoked',
                'event',
                'price',
                'threshold',
              ].contains(k)) {
            continue;
          }
          if ([
            'id',
            'owner',
            'threshold',
            'tracking',
            'verify',
            'active',
            'routine',
            'shift',
            'star',
            'member',
            'plan',
            'medicine',
            'dose',
            'minute',
            'batch',
            'event',
            'remaining',
            'quantity',
            'delta',
            'lead',
            'price',
            'interval',
            'repeats',
          ].contains(k)) {
            if (v is! int) throw const FormatException('数量格式不正确');
          } else if (v is! String) {
            throw const FormatException('文本格式不正确');
          }
          if (['start', 'finish', 'day', 'expiry'].contains(k) &&
              dateKey(DateTime.parse(v as String)) != v) {
            throw const FormatException('日期无效');
          }
          if (['created', 'revoked', 'actual', 'until'].contains(k)) {
            DateTime.parse(v as String);
          }
        }
        if (name == 'plan') Plan.from(r);
        if (name == 'profile' &&
            jsonDecode(r['details']) is! Map<String, dynamic>) {
          throw const FormatException('药品资料格式无效');
        }
        if (name == 'attachment') {
          final body = base64Decode(r['body'] as String);
          if (body.isEmpty || body.length > 1400000) {
            throw const FormatException('附件大小异常');
          }
        }
        if (name == 'preference' && !portable(r['name'])) {
          throw const FormatException('设置不受支持');
        }
        if (name == 'intake' &&
            ![
              ...MedicineStore.marks,
              '待核对',
              '已扣减',
              '已校准',
              '不计库存',
            ].contains(r['status'])) {
          throw const FormatException('不支持的记录状态');
        }
      }
    }
    if (!(data['member'] as List).any((r) => r['id'] == 1)) {
      throw const FormatException('缺少默认成员');
    }
    return data;
  }

  static Future<void> validate(DatabaseExecutor tx) async {
    if ((await tx.rawQuery(
          'SELECT s.medicine FROM sharing s JOIN medicine a ON s.owner=a.id JOIN medicine b ON s.medicine=b.id WHERE a.name!=b.name OR a.unit!=b.unit OR a.member=b.member OR EXISTS(SELECT 1 FROM sharing x WHERE x.medicine=s.owner)',
        )).isNotEmpty ||
        (await tx.rawQuery(
          'SELECT root,member FROM pool JOIN medicine ON medicine.id=pool.medicine GROUP BY root,member HAVING count(*)>1',
        )).isNotEmpty) {
      throw const FormatException('共享药箱关联异常');
    }
    if ((await tx.rawQuery('PRAGMA quick_check')).first.values.first != 'ok' ||
        (await tx.rawQuery('PRAGMA foreign_key_check')).isNotEmpty) {
      throw const FormatException('数据库关联异常');
    }
    final invalid = await tx.rawQuery(
      'SELECT b.id FROM batch b LEFT JOIN ledger l ON l.batch=b.id GROUP BY b.id HAVING b.remaining!=coalesce(sum(l.delta),0) LIMIT 1',
    );
    if (invalid.isNotEmpty) throw const FormatException('库存流水不平衡');
    final inconsistent = await tx.rawQuery(
      """SELECT i.id FROM intake i JOIN plan p ON i.plan=p.id LEFT JOIN ledger l ON l.event=i.id LEFT JOIN batch b ON b.id=l.batch
      GROUP BY i.id HAVING coalesce(i.quantity,p.dose)>p.dose OR max((SELECT root FROM pool WHERE medicine=b.medicine)!=(SELECT root FROM pool WHERE medicine=p.medicine) AND NOT EXISTS(SELECT 1 FROM detached d WHERE d.batch=b.id AND d.event=i.id))=1 OR
      coalesce(sum(l.delta),0)!=CASE WHEN i.revoked IS NULL AND i.status='已扣减' THEN -coalesce(i.quantity,p.dose) ELSE 0 END LIMIT 1""",
    );
    if (inconsistent.isNotEmpty) throw const FormatException('服药记录与扣减流水不匹配');
  }

  Future<void> check() => store.db.transaction(validate);
  Future<String> diagnostics() => store.db.transaction((tx) async {
    await validate(tx);
    final result = <String>['数据库、批次和扣减流水检查通过'];
    for (final item in {
      '疑似重复药品分组':
          'SELECT count(*) n FROM (SELECT member,name,unit FROM medicine GROUP BY member,name,unit HAVING count(*)>1)',
      '未设置计划的药品':
          'SELECT count(*) n FROM medicine m WHERE NOT EXISTS(SELECT 1 FROM plan p WHERE p.medicine=m.id)',
      '库存待核对记录':
          "SELECT count(*) n FROM intake WHERE revoked IS NULL AND status='待核对'",
      '空附件': "SELECT count(*) n FROM attachment WHERE length(body)=0",
    }.entries) {
      final n = (await tx.rawQuery(item.value)).single['n'];
      result.add('${item.key}  $n');
    }
    final latest = (await tx.rawQuery(
      'SELECT created FROM recovery ORDER BY id DESC LIMIT 1',
    )).firstOrNull;
    result.add(
      latest == null
          ? '尚无本机快照'
          : "最新本机快照  ${dateKey(DateTime.parse(latest['created'] as String).toLocal())}",
    );
    final bytes =
        (await tx.rawQuery(
              'SELECT coalesce(sum(length(body)),0) n FROM attachment',
            )).single['n']
            as int;
    result.add('附件空间  ${(bytes * 100 / 12000000).toStringAsFixed(1)}% 已用');
    return result.join('\n');
  });
  static Future<void> savePoint(DatabaseExecutor tx, String reason) async {
    final body = await snapshot(tx);
    await tx.insert('recovery', {
      'body': body,
      'created': MedicineStore.stamp(),
      'reason': reason,
    });
    await tx.execute(
      'DELETE FROM recovery WHERE id NOT IN (SELECT id FROM recovery ORDER BY id DESC LIMIT 7)',
    );
  }

  Future<void> daily() => store.db.transaction((tx) async {
    final last = await tx.query(
      'recovery',
      columns: ['created'],
      orderBy: 'id DESC',
      limit: 1,
    );
    if (last.isNotEmpty &&
        dateKey(DateTime.parse(last.first['created'] as String).toLocal()) ==
            dateKey(DateTime.now())) {
      return;
    }
    if ((await tx.query('medicine', limit: 1)).isNotEmpty) {
      await savePoint(tx, '每日快照');
    }
  });
  Future<void> restore(String body) async {
    final data = parse(body);
    await store.db.transaction((tx) async {
      await savePoint(tx, '恢复前');
      for (final name in tables.reversed) {
        if (name == 'preference') {
          await tx.delete(
            name,
            where:
                "name IN ('theme','large','dark','exact','elderMember') OR name LIKE 'quiet:%'",
          );
        } else {
          await tx.delete(name);
        }
      }
      for (final name in tables) {
        final batch = tx.batch();
        for (final row in (data[name] as List).cast<Map<String, dynamic>>()) {
          batch.insert(name, row);
        }
        await batch.commit(noResult: true);
      }
      await validate(tx);
    });
  }

  Future<List<List<String>>> report(
    int member,
    int? medicine,
    DateTime start,
    DateTime end,
  ) async {
    final records = await store.db.rawQuery(
      """
    SELECT m.name AS drug,member.name AS person,m.unit,p.minute,p.dose,i.*
    FROM intake i JOIN plan p ON i.plan=p.id JOIN medicine m ON m.id=p.medicine JOIN member ON member.id=m.member
    WHERE m.member=? AND i.day BETWEEN ? AND ? AND i.revoked IS NULL ${medicine == null ? '' : 'AND m.id=?'} ORDER BY i.day,p.minute,i.id LIMIT 5001
    """,
      [member, dateKey(start), dateKey(end), ?medicine],
    );
    if (records.isEmpty) throw const FormatException('所选范围内没有有效记录');
    if (records.length > 5000) {
      throw const FormatException('一次最多 5000 条，请缩短日期范围');
    }
    String local(Object? value) =>
        DateTime.parse(value as String).toLocal().toString().substring(0, 16);
    return [
      ['计划日期时间', '成员', '药品', '计划量', '实际量', '服药时间', '状态', '记录时间', '备注'],
      for (final r in records)
        [
          "${r['day']} ${clockText(DateTime(2000, 1, 1, 0, r['minute'] as int))}",
          r['person'] as String,
          r['drug'] as String,
          "${display(r['dose'] as int)} ${r['unit']}",
          MedicineStore.taken(r)
              ? "${display((r['quantity'] ?? r['dose']) as int)} ${r['unit']}"
              : '—',
          MedicineStore.taken(r) ? local(r['actual']) : '—',
          MedicineStore.taken(r)
              ? "${r['quantity'] == null ? '已服用' : '部分服用'} · ${r['status']}"
              : r['status'] as String,
          local(r['created']),
          r['note'] as String? ?? '',
        ],
    ];
  }
}
