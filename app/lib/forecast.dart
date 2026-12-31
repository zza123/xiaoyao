import 'domain.dart';
import 'store.dart';

class Supply {
  final DateTime? shortOn;
  final int missing, lead;
  final bool unresolved;
  final bool low;
  final String? expiry;
  const Supply(
    this.shortOn,
    this.missing,
    this.lead,
    this.unresolved,
    this.expiry, [
    this.low = false,
  ]);
  bool needsOrder(DateTime now) =>
      !unresolved && (low || shortOn != null && days(shortOn!, now) <= lead);
  DateTime? alert(DateTime now) {
    if (!unresolved && low) return dateOnly(now);
    if (unresolved || shortOn == null) return null;
    final d = nextDay(shortOn!, -lead);
    return days(d, now) < 0 ? dateOnly(now) : d;
  }
}

Supply forecast({
  required DateTime now,
  required int lead,
  required List<Batch> batches,
  required List<Plan> plans,
  required Set<String> recorded,
  required List<Row> pauses,
  bool unresolved = false,
  int? threshold,
}) {
  final sorted = batches.where((b) => b.remaining > 0).toList()
    ..sort(
      (a, b) => (a.expiry ?? '9999-12-31').compareTo(b.expiry ?? '9999-12-31'),
    );
  final expiry = sorted.where((b) => b.usable(now)).firstOrNull?.expiry;
  final low =
      threshold != null &&
      sorted
              .where((b) => b.usable(now))
              .fold<int>(0, (n, b) => n + b.remaining) <=
          threshold;
  if (unresolved || plans.isEmpty) {
    return Supply(null, 0, lead, unresolved, expiry, low);
  }
  final balance = [for (final b in sorted) b.remaining];
  for (int n = 0; n <= lead + 62; n++) {
    final d = nextDay(now, n);
    int demand = 0;
    for (final p in plans) {
      if (p.applies(d) &&
          !recorded.contains(p.key(d)) &&
          !onPause(pauses, p.id, d)) {
        demand += p.dose;
      }
    }
    for (int i = 0; i < sorted.length && demand > 0; i++) {
      if (!sorted[i].usable(d)) continue;
      final used = demand < balance[i] ? demand : balance[i];
      demand -= used;
      balance[i] -= used;
    }
    if (demand > 0) return Supply(d, demand, lead, false, expiry, low);
  }
  return Supply(null, 0, lead, false, expiry, low);
}

Future<Map<int, Supply>> supplies(MedicineStore store, DateTime now) async {
  final db = store.db;
  final meds = await db.rawQuery(
    'SELECT m.*,p.root,f.threshold,f.tracking FROM medicine m JOIN pool p ON p.medicine=m.id LEFT JOIN profile f ON f.medicine=m.id',
  );
  final roots = {for (final m in meds) m['id']: m['root']};
  final batches = await db.query('visible_batch', where: 'remaining>0');
  final plans = await db.rawQuery(
    'SELECT p.* FROM plan p LEFT JOIN stopped s ON p.id=s.plan WHERE s.plan IS NULL',
  );
  final records = await db.rawQuery(
    "SELECT p.medicine,i.plan,i.day,i.status FROM intake i JOIN plan p ON i.plan=p.id WHERE i.revoked IS NULL AND (i.day>=? OR i.status='待核对')",
    [dateKey(now)],
  );
  final pauses = await db.query(
    'pause',
    where: 'finish>=?',
    whereArgs: [dateKey(now)],
  );
  final keys = records.map((r) => "${r['plan']}/${r['day']}").toSet();
  return {
    for (final m in meds)
      if (m['tracking'] != 0)
        m['id'] as int: forecast(
          threshold: m['threshold'] as int?,
          now: now,
          lead: m['lead'] as int,
          batches: batches
              .where((b) => b['medicine'] == m['id'])
              .map(Batch.from)
              .toList(),
          plans: plans
              .where((p) => roots[p['medicine']] == m['root'])
              .map(Plan.from)
              .toList(),
          recorded: keys,
          pauses: pauses,
          unresolved: records.any(
            (r) => roots[r['medicine']] == m['root'] && r['status'] == '待核对',
          ),
        ),
  };
}
