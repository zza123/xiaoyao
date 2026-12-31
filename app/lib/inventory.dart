import 'package:material_ui/material_ui.dart';
import 'domain.dart' hide Row;
import 'store.dart';

class StockPage extends StatefulWidget {
  final MedicineStore store;
  final Map<String, Object?> medicine;
  const StockPage(this.store, this.medicine, {super.key});
  @override
  State<StockPage> createState() => _StockState();
}

class _StockState extends State<StockPage> {
  late int lead = widget.medicine['lead'] as int;
  int get id => widget.medicine['id'] as int;
  String get unit => widget.medicine['unit'] as String;
  List<Map<String, Object?>> batches = [], entries = [];
  @override
  void initState() {
    super.initState();
    reload();
  }

  Future<void> reload() async {
    final db = widget.store.db;
    final b = await db.query(
      'visible_batch',
      where: 'medicine=?',
      whereArgs: [id],
      orderBy: 'expiry IS NULL,expiry,id',
    );
    final e = await db.rawQuery(
      'SELECT l.*, b.location FROM ledger l JOIN visible_batch b ON l.batch=b.id WHERE b.medicine=? ORDER BY l.id DESC LIMIT 100',
      [id],
    );
    if (mounted) {
      setState(() {
        batches = b;
        entries = e;
      });
    }
  }

  Future<void> edit(Map<String, Object?> b, String action) async {
    final moving = action == '转移';
    String count = '', target = '';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('$action · ${b['location']}'),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text("当前 ${display(b['remaining'] as int)} $unit"),
            if (action == '清理')
              const Text('此批次将清零并保留流水。')
            else
              TextField(
                autofocus: true,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: moving ? '转移数量' : '实际剩余总数',
                ),
                onChanged: (x) => count = x,
              ),
            if (moving)
              TextField(
                maxLength: 30,
                decoration: const InputDecoration(labelText: '目标位置，如随身包'),
                onChanged: (x) => target = x,
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('确认$action'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await widget.store.adjust(
        b['id'] as int,
        action == '清理' ? 0 : units(count),
        destination: moving ? target : null,
        reason: action,
      );
      await reload();
    } on FormatException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final now = dateKey(DateTime.now());
    final total = batches
        .where(
          (b) =>
              b['expiry'] == null ||
              (b['expiry'] as String).compareTo(now) >= 0,
        )
        .fold<int>(0, (v, b) => v + (b['remaining'] as int));
    return Scaffold(
      appBar: AppBar(title: Text(widget.medicine['name'].toString())),
      body: ListView(
        padding: const EdgeInsets.all(18),
        children: [
          Text(
            '可用 ${display(total)} $unit',
            style: Theme.of(context).textTheme.headlineMedium,
          ),
          const Text('优先扣除最近到期的可用批次。转移保留有效期，不改变总库存。'),
          const SizedBox(height: 18),
          DropdownButtonFormField<int>(
            initialValue: lead,
            decoration: const InputDecoration(labelText: '补药提醒'),
            items: [
              for (final n in {0, 1, 3, 5, 7, 10, 14, 21, 30, 60, 90, lead})
                DropdownMenuItem(
                  value: n,
                  child: Text(n == 0 ? '预计不足当天' : '提前 $n 天'),
                ),
            ],
            onChanged: (v) async {
              if (v == null) return;
              await widget.store.db.update(
                'medicine',
                {'lead': v},
                where: 'id=?',
                whereArgs: [id],
              );
              if (mounted) setState(() => lead = v);
            },
          ),
          const SizedBox(height: 18),
          Text('位置与批次', style: Theme.of(context).textTheme.titleLarge),
          for (final b in batches)
            Card(
              child: ListTile(
                title: Text(
                  "${b['location']} · ${display(b['remaining'] as int)} $unit",
                ),
                subtitle: Text(
                  "批次 #${b['id']}\n${b['expiry'] == null ? '未填有效期' : '${b['expiry']} ${(b['expiry'] as String).compareTo(now) < 0 ? '已过期' : '到期'}'}",
                ),
                trailing: PopupMenuButton<String>(
                  onSelected: (x) => edit(b, x),
                  itemBuilder: (_) => [
                    for (final action in ['转移', '校准', '清理'])
                      PopupMenuItem(value: action, child: Text(action)),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 14),
          Text('最近 100 条流水', style: Theme.of(context).textTheme.titleLarge),
          for (final r in entries)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text("${r['reason']} · ${r['location']}"),
              subtitle: Text(
                "${DateTime.parse(r['created'] as String).toLocal().toString().substring(0, 16)} · #${r['batch']}",
              ),
              trailing: Text(
                "${(r['delta'] as int) > 0 ? '+' : ''}${display(r['delta'] as int)} $unit",
              ),
            ),
        ],
      ),
    );
  }
}

class SpendingPage extends StatelessWidget {
  final List<Map<String, Object?>> rows;
  const SpendingPage(this.rows, {super.key});
  String money(int cents) => '¥${(cents / 100).toStringAsFixed(2)}';
  @override
  Widget build(BuildContext context) {
    final today = dateKey(DateTime.now());
    String total(int length) {
      final items = rows.where(
        (r) =>
            r['price'] != null &&
            r['day'].toString().startsWith(today.substring(0, length)),
      );
      return items.isEmpty
          ? '暂无金额'
          : money(items.fold<int>(0, (v, r) => v + (r['price'] as int)));
    }

    return Scaffold(
      appBar: AppBar(title: const Text('购药记录')),
      body: ListView(
        padding: const EdgeInsets.all(18),
        children: [
          Text(
            '本月 ${total(7)}',
            style: Theme.of(context).textTheme.headlineMedium,
          ),
          Text('今年 ${total(4)} · 仅统计已填金额'),
          const Divider(height: 32),
          if (rows.isEmpty) const Text('补充库存时，可记录购买金额和渠道。'),
          for (final r in rows)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                "${r['name']} · ${display(r['delta'] as int)} ${r['unit']}",
              ),
              subtitle: Text("${r['day']}  ${r['shop']}"),
              trailing: Text(
                r['price'] == null ? '未填' : money(r['price'] as int),
              ),
            ),
        ],
      ),
    );
  }
}
