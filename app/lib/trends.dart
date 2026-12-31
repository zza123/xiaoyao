import 'package:material_ui/material_ui.dart';
import 'domain.dart' as d;
import 'store.dart';

class Tally {
  int total = 0, full = 0, part = 0, missing = 0, later = 0, pendingStock = 0;
  final Map<String, int> marked = {};
  final Map<int, int> use = {};
  void add(d.Plan p, d.Row? row, bool future) {
    total++;
    if (row == null) {
      if (future) {
        later++;
      } else {
        missing++;
      }
    } else if (MedicineStore.taken(row)) {
      final qty = row['quantity'] as int?;
      if (qty == null) {
        full++;
      } else {
        part++;
      }
      if (row['status'] == '待核对') pendingStock++;
      use[p.medicine] = (use[p.medicine] ?? 0) + (qty ?? p.dose);
    } else {
      final label = row['status'] as String;
      marked[label] = (marked[label] ?? 0) + 1;
    }
  }
}

class TrendData {
  final List<d.Plan> plans;
  final List<d.Row> pauses, meds;
  final Map<int, String> stopped;
  final Map<String, d.Row> byKey;
  final DateTime now;
  TrendData(
    this.plans,
    this.pauses,
    this.meds,
    this.stopped,
    List<d.Row> events,
    this.now,
  ) : byKey = {
        for (final r in events)
          if (r['revoked'] == null) "${r['plan']}/${r['day']}": r,
      };

  (Tally, Map<String, Tally>) range(DateTime end, int period, int medicine) {
    final start = switch (period) {
      0 => d.nextDay(end, -6),
      1 => DateTime(end.year, end.month),
      _ => DateTime(end.year),
    };
    final sum = Tally();
    final bars = <String, Tally>{};
    final group = plans
        .where((p) => medicine == 0 || p.medicine == medicine)
        .toList();
    for (var day = start; !day.isAfter(end); day = d.nextDay(day, 1)) {
      final label = switch (period) {
        0 => '${day.month}/${day.day}',
        1 => '第${(day.day - 1) ~/ 7 + 1}周',
        _ => '${day.month}月',
      };
      final bin = bars.putIfAbsent(label, Tally.new);
      for (final p in group) {
        if (p.cycle == d.Cycle.prn) {
          final entry = byKey[p.key(day)];
          if (entry != null && MedicineStore.taken(entry)) {
            sum.use[p.medicine] = (sum.use[p.medicine] ?? 0) + p.dose;
          }
          continue;
        }
        if (!p.applies(day)) continue;
        final row = byKey[p.key(day)];
        final stop = stopped[p.id];
        if (row == null &&
            (d.onPause(pauses, p.id, day) ||
                (stop != null && stop.compareTo(d.dateKey(day)) <= 0))) {
          continue;
        }
        final future = p.on(day).isAfter(now);
        sum.add(p, row, future);
        bin.add(p, row, future);
      }
    }
    return (sum, bars);
  }
}

class TrendPage extends StatefulWidget {
  final String name;
  final DateTime end;
  final TrendData data;
  const TrendPage(this.name, this.end, this.data, {super.key});
  @override
  State<TrendPage> createState() => _TrendState();
}

class _TrendState extends State<TrendPage> {
  int period = 0, medicine = 0;
  @override
  Widget build(BuildContext context) {
    final (sum, bars) = widget.data.range(widget.end, period, medicine);
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: Text('${widget.name} · 用药统计')),
      body: ListView(
        padding: const EdgeInsets.all(18),
        children: [
          Text('截至 ${d.dateKey(widget.end)} · 按计划日期统计'),
          const SizedBox(height: 12),
          SegmentedButton<int>(
            segments: const [
              ButtonSegment(value: 0, label: Text('近七天')),
              ButtonSegment(value: 1, label: Text('当月')),
              ButtonSegment(value: 2, label: Text('当年')),
            ],
            selected: {period},
            showSelectedIcon: false,
            onSelectionChanged: (v) => setState(() => period = v.single),
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<int>(
            initialValue: 0,
            isExpanded: true,
            decoration: const InputDecoration(labelText: '筛选药品'),
            items: [
              const DropdownMenuItem(value: 0, child: Text('全部药品')),
              for (final m in widget.data.meds)
                DropdownMenuItem(
                  value: m['id'] as int,
                  child: Text(
                    "${m['name']} · #${m['id']}",
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: (v) => setState(() => medicine = v ?? 0),
          ),
          const SizedBox(height: 20),
          Card(
            color: colors.primaryContainer,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '完整服用 ${sum.full} / ${sum.total} 项',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '部分服用 ${sum.part} · 到时未记录 ${sum.missing} · 未到时间 ${sum.later}',
                  ),
                  Text(
                    [
                      for (final mark in MedicineStore.marks)
                        '$mark ${sum.marked[mark] ?? 0}',
                    ].join(' · '),
                  ),
                  Text('已记录服用中，库存待核对 ${sum.pendingStock} 项'),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text('完整服用 / 计划项数', style: Theme.of(context).textTheme.titleMedium),
          for (final entry in bars.entries)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 7),
              child: Column(
                children: [
                  Row(
                    children: [
                      Expanded(child: Text(entry.key)),
                      Text('${entry.value.full} / ${entry.value.total}'),
                    ],
                  ),
                  const SizedBox(height: 4),
                  LinearProgressIndicator(
                    minHeight: 9,
                    borderRadius: BorderRadius.circular(6),
                    value: entry.value.total == 0
                        ? 0
                        : entry.value.full / entry.value.total,
                  ),
                ],
              ),
            ),
          const Divider(height: 32),
          Text('记录的服用量', style: Theme.of(context).textTheme.titleMedium),
          if (sum.use.isEmpty) const Text('没有服用记录'),
          for (final m in widget.data.meds)
            if (sum.use.containsKey(m['id']))
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(m['name'] as String),
                subtitle: Text("${d.display(sum.use[m['id']]!)} ${m['unit']}"),
              ),
          const Text('用量包含部分服用和库存待核对的记录。已撤销的记录不计入。到时未记录不代表确认漏服。'),
        ],
      ),
    );
  }
}
