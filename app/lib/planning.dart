import 'dart:convert';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_sqlcipher/sqflite.dart' show ConflictAlgorithm;
import 'domain.dart' hide Row;
import 'store.dart';

/// A fixed-hour pattern is split into daily clock slots over its shortest
/// repeating calendar period. The first slot of each series has its own date.
List<Plan> hourSeries(
  int id,
  int dose,
  DateTime start,
  int minute,
  int hours,
  String finish,
) {
  if (hours < 1 || hours > 168) throw const FormatException('间隔应为 1 至 168 小时');
  final step = hours * 60;
  final period = step ~/ step.gcd(1440);
  return [
    for (int t = minute; t < minute + period * 1440; t += step)
      if (finish.isEmpty ||
          dateKey(nextDay(start, t ~/ 1440)).compareTo(finish) <= 0)
        Plan(
          0,
          id,
          dose,
          t % 1440,
          nextDay(start, t ~/ 1440),
          Cycle.custom,
          rule: ScheduleRule('每隔天数', every: period, finish: finish),
        ),
  ];
}

Future<void> insertSeries(
  MedicineStore store,
  List<Plan> slots,
) => store.db.transaction((tx) async {
  for (final p in slots) {
    final existing = await tx.rawQuery(
      "SELECT p.* FROM plan p LEFT JOIN stopped s ON s.plan=p.id WHERE s.plan IS NULL AND p.medicine=? AND p.minute=? AND p.cycle!='prn'",
      [p.medicine, p.minute],
    );
    for (final other in existing.map(Plan.from)) {
      final from = other.start.isAfter(p.start) ? other.start : p.start;
      for (var i = 0; i < 3660; i++) {
        final d = nextDay(from, i);
        if (p.applies(d) && other.applies(d)) {
          throw FormatException(
            '${dateKey(d)} ${clockText(p.on(d))} 已有计划，请先核对',
          );
        }
      }
    }
    await tx.insert('plan', {
      'medicine': p.medicine,
      'dose': p.dose,
      'minute': p.minute,
      'start': dateKey(p.start),
      'cycle': p.rule?.encode() ?? p.cycle.name,
    });
  }
});

Future<void> triggerEvent(
  MedicineStore store,
  Map<String, Object?> routine,
  DateTime at,
) => store.db.transaction((tx) async {
  final day = dateKey(at);
  final id = routine['id'];
  if ((await tx.query(
    'anchor',
    where: 'routine=? AND day=?',
    whereArgs: [id, day],
  )).isNotEmpty) {
    throw const FormatException('这一天已设置该事件');
  }
  final scheduled = at.add(Duration(minutes: routine['shift'] as int));
  final minute = scheduled.hour * 60 + scheduled.minute;
  final plans = await tx.rawQuery(
    'SELECT p.* FROM plan p LEFT JOIN stopped s ON p.id=s.plan WHERE s.plan IS NULL AND p.medicine=? AND p.minute=?',
    [routine['medicine'], minute],
  );
  if (plans.map(Plan.from).any((p) => p.applies(scheduled))) {
    throw const FormatException('该时刻已有同药计划，未重复生成');
  }
  final plan = await tx.insert('plan', {
    'medicine': routine['medicine'],
    'minute': minute,
    'dose': routine['dose'],
    'start': dateKey(scheduled),
    'cycle': 'once',
  });
  await tx.insert('anchor', {
    'routine': id,
    'day': day,
    'minute': at.hour * 60 + at.minute,
    'plan': plan,
  });
});

class Planner extends StatefulWidget {
  final MedicineStore store;
  final Map<String, Object?> m;
  const Planner(this.store, this.m, {super.key});
  @override
  State<Planner> createState() => _PlannerState();
}

class _PlannerState extends State<Planner> {
  String mode = '每隔天数',
      dose = '',
      every = '1',
      rest = '1',
      label = '早餐',
      offset = '0',
      error = '';
  final picks = <int>{};
  DateTime start = dateOnly(DateTime.now());
  DateTime? end;
  TimeOfDay clock = TimeOfDay.now();
  bool busy = false;
  int get id => widget.m['id'] as int;
  String get unit => widget.m['unit'] as String;
  Future<DateTime?> choose(DateTime first, DateTime initial) => showDatePicker(
    context: context,
    firstDate: first,
    initialDate: initial,
    lastDate: nextDay(DateTime.now(), 3650),
  );
  Future<void> save() async {
    if (busy) return;
    setState(() {
      busy = true;
      error = '';
    });
    try {
      final amount = units(dose);
      if (amount <= 0) throw const FormatException('请填写每次用量');
      final finish = end == null ? '' : dateKey(end!);
      final n = int.tryParse(every) ?? 0;
      final minute = clock.hour * 60 + clock.minute;
      final slots = <Plan>[];
      final lines = <String>[];
      final shift = int.tryParse(offset);
      if (mode == '跟随生活事件') {
        if (shift == null || shift.abs() > 720) {
          throw const FormatException('偏移量须在前后 720 分钟内');
        }
        lines.add(
          '$label ${shift < 0 ? "前" : "后"} ${shift.abs()} 分钟 · ${display(amount)} $unit\n每天在今日页输入事件时间后才生成任务。未输入时不安排提醒。',
        );
      } else {
        if (mode == '固定小时间隔') {
          slots.addAll(hourSeries(id, amount, start, minute, n, finish));
        } else {
          final rule = ScheduleRule(
            mode,
            every: ['每隔天数', '循环服停'].contains(mode) ? n : 1,
            finish: finish,
            picks: mode == '循环服停' ? [int.tryParse(rest) ?? 0] : picks.toList(),
          );
          slots.add(
            Plan(0, id, amount, minute, start, Cycle.custom, rule: rule),
          );
        }
        for (var i = 0; i <= 3650 && lines.length < 10; i++) {
          final day = nextDay(start, i);
          if (end != null && day.isAfter(end!)) break;
          final due = slots.where((p) => p.applies(day)).toList()
            ..sort((a, b) => a.minute.compareTo(b.minute));
          for (final p in due) {
            if (lines.length == 10) break;
            lines.add(
              '${dateKey(day)}  ${clockText(p.on(day))}  ·  ${display(amount)} $unit',
            );
          }
        }
        if (lines.isEmpty) throw const FormatException('范围内没有匹配日期，请调整');
      }
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          scrollable: true,
          title: Text("${widget.m['name']} · 预览"),
          content: Text('${lines.join("\n")}\n\n最多列出前 10 项。已有计划保持不变。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('返回修改'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('确认添加'),
            ),
          ],
        ),
      );
      if (ok != true) return;
      if (mode == '跟随生活事件') {
        await widget.store.db.insert('routine', {
          'medicine': id,
          'label': label,
          'shift': shift,
          'dose': amount,
          'active': 1,
        });
      } else {
        await insertSeries(widget.store, slots);
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() => error = e is FormatException ? e.message : '保存失败，请检查计划');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget field(String label, String initial, ValueChanged<String> change) =>
      Padding(
        padding: const EdgeInsets.only(top: 14),
        child: TextFormField(
          key: ValueKey(label),
          initialValue: initial,
          onChanged: change,
          keyboardType: const TextInputType.numberWithOptions(
            decimal: true,
            signed: true,
          ),
          decoration: InputDecoration(
            labelText: label,
            border: const OutlineInputBorder(),
          ),
        ),
      );
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text("${widget.m['name']} · 添加计划")),
    body: ListView(
      padding: const EdgeInsets.all(18),
      children: [
        DropdownButtonFormField<String>(
          initialValue: mode,
          decoration: const InputDecoration(labelText: '计划类型'),
          items: [
            for (final v in [...ScheduleRule.types, '固定小时间隔', '跟随生活事件'])
              DropdownMenuItem(value: v, child: Text(v)),
          ],
          onChanged: (v) => setState(() {
            mode = v!;
            picks.clear();
            error = '';
          }),
        ),
        field('每次用量（$unit）', dose, (v) => dose = v),
        if (mode == '跟随生活事件') ...[
          DropdownButtonFormField<String>(
            initialValue: label,
            items: [
              for (final v in ['起床', '早餐', '午餐', '晚餐', '睡前'])
                DropdownMenuItem(value: v, child: Text(v)),
            ],
            onChanged: (v) => label = v!,
          ),
          field('偏移分钟，提前用负数', offset, (v) => offset = v),
          const Text('在今日页输入当天事件时间，可提前输入预计时间。未填写时不会猜测。'),
        ] else ...[
          ListTile(
            title: const Text('开始日期'),
            trailing: Text(dateKey(start)),
            onTap: () async {
              final d = await choose(dateOnly(DateTime.now()), start);
              if (d != null) {
                setState(() {
                  start = d;
                  if (end?.isBefore(d) == true) end = null;
                  picks.clear();
                });
              }
            },
          ),
          ListTile(
            title: const Text('结束日期'),
            subtitle: Text(end == null ? '不设期限' : dateKey(end!)),
            trailing: end == null
                ? null
                : IconButton(
                    onPressed: () => setState(() => end = null),
                    icon: const Icon(Icons.clear),
                  ),
            onTap: () async {
              final d = await choose(start, end ?? start);
              if (d != null) setState(() => end = d);
            },
          ),
          ListTile(
            title: const Text('首次提醒时间'),
            trailing: Text(clock.format(context)),
            onTap: () async {
              final t = await showTimePicker(
                context: context,
                initialTime: clock,
              );
              if (t != null) setState(() => clock = t);
            },
          ),
          if (mode == '每隔天数' || mode == '循环服停' || mode == '固定小时间隔')
            field(
              mode == '循环服停'
                  ? '连续服用天数'
                  : mode == '每隔天数'
                  ? '每几天一次，1 表示每天'
                  : '每几小时一次',
              every,
              (v) => every = v,
            ),
          if (mode == '循环服停') field('停用天数', rest, (v) => rest = v),
          if (mode == '指定星期' || mode == '每月指定日')
            Wrap(
              spacing: 6,
              children: [
                for (int i = 1; i <= (mode == '指定星期' ? 7 : 31); i++)
                  FilterChip(
                    label: Text(mode == '指定星期' ? '周${"一二三四五六日"[i - 1]}' : '$i'),
                    selected: picks.contains(i),
                    onSelected: (yes) => setState(() {
                      if (yes) {
                        picks.add(i);
                      } else {
                        picks.remove(i);
                      }
                    }),
                  ),
              ],
            ),
          if (mode == '每月指定日') const Text('当月没有选中的日期时跳过。'),
          if (mode == '自选日期') ...[
            OutlinedButton(
              onPressed: () async {
                final d = await choose(start, start);
                if (d != null) {
                  setState(
                    () => picks.add(d.year * 10000 + d.month * 100 + d.day),
                  );
                }
              },
              child: const Text('选择日期'),
            ),
            Wrap(
              children: [
                for (final i in picks)
                  InputChip(
                    label: Text('$i'),
                    onDeleted: () => setState(() => picks.remove(i)),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 16),
          const Text('可用不重叠的起止日期分别添加不同剂量的阶段。间隔以当地计划时刻为准。'),
        ],
        if (error.isNotEmpty)
          Text(
            error,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        const SizedBox(height: 18),
        FilledButton(onPressed: busy ? null : save, child: const Text('预览计划')),
      ],
    ),
  );
}

class DrugProfile extends StatefulWidget {
  final MedicineStore store;
  final Map<String, Object?> m;
  const DrugProfile(this.store, this.m, {super.key});
  @override
  State<DrugProfile> createState() => _DrugProfileState();
}

class _DrugProfileState extends State<DrugProfile> {
  late final Map<String, dynamic> details = jsonDecode(
    widget.m['details'] as String? ?? '{}',
  );
  late bool tracking = widget.m['tracking'] != 0,
      verify = widget.m['verify'] == 1;
  late String threshold = widget.m['threshold'] == null
      ? ''
      : display(widget.m['threshold'] as int);
  String error = '';
  Future<void> save() async {
    try {
      final limit = threshold.trim().isEmpty ? null : units(threshold);
      await widget.store.db.insert('profile', {
        'medicine': widget.m['id'],
        'details': jsonEncode(details),
        'tracking': tracking ? 1 : 0,
        'verify': verify ? 1 : 0,
        'threshold': limit,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      if (mounted) Navigator.pop(context);
    } on FormatException catch (e) {
      setState(() => error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text("${widget.m['name']} · 资料")),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        SwitchListTile(
          title: const Text('每次登记前再次确认'),
          value: verify,
          onChanged: (v) => setState(() => verify = v),
        ),
        SwitchListTile(
          title: const Text('库存管理'),
          subtitle: Text(
            widget.m['owners'] == 1 ? '关闭后保留库存，新记录不自动扣减。' : '共享期间保持开启。',
          ),
          value: tracking,
          onChanged: widget.m['owners'] == 1
              ? (v) => setState(() => tracking = v)
              : null,
        ),
        if (tracking)
          TextFormField(
            initialValue: threshold,
            decoration: InputDecoration(
              labelText: "补药数量阈值（${widget.m['unit']}）",
              helperText: '余量小于或等于此值时提醒，留空只按天数',
            ),
            onChanged: (v) => threshold = v,
          ),
        for (final label in ['别名', '规格', '剂型', '外观', '厂家', '用途', '备注'])
          TextFormField(
            key: ValueKey(label),
            initialValue: details[label]?.toString(),
            maxLength: 200,
            decoration: InputDecoration(labelText: label, counterText: ''),
            onChanged: (v) => details[label] = v,
          ),
        if (error.isNotEmpty) Text(error),
        const SizedBox(height: 20),
        FilledButton(onPressed: save, child: const Text('保存资料')),
      ],
    ),
  );
}
