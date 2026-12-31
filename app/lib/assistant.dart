import 'dart:async';
import 'dart:io';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'domain.dart' hide Row;
import 'store.dart';
import 'reminders.dart';
import 'records.dart';
import 'data_page.dart';
import 'inventory.dart';
import 'forecast.dart';
import 'privacy.dart';
import 'planning.dart';
import 'leaflets.dart';
import 'trends.dart';

final storeProvider = FutureProvider((ref) => MedicineStore.open());
void startApp() => runApp(const ProviderScope(child: MedicineApp()));

class MedicineApp extends ConsumerWidget {
  const MedicineApp({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final store = ref.watch(storeProvider);
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      builder: (context, child) =>
          Platform.isAndroid ? PrivacyGate(child: child!) : child!,
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: store.when(
        loading: () =>
            const Scaffold(body: Center(child: CircularProgressIndicator())),
        error: (_, _) => Scaffold(
          body: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('无法安全打开本地数据，请保留应用并重试。'),
                FilledButton(
                  onPressed: () => ref.invalidate(storeProvider),
                  child: const Text('重试'),
                ),
              ],
            ),
          ),
        ),
        data: (s) => Assistant(store: s),
      ),
    );
  }
}

class Assistant extends StatefulWidget {
  final MedicineStore store;
  final ReminderService? reminders;
  const Assistant({super.key, required this.store, this.reminders});
  @override
  State<Assistant> createState() => _AssistantState();
}

class _AssistantState extends State<Assistant> with WidgetsBindingObserver {
  MedicineStore get s => widget.store;
  late final reminders = widget.reminders ?? ReminderService();
  int tab = 0, member = 1, theme = 0;
  bool dark = false, large = false;
  bool simple = false;
  bool speakNames = false;
  String testResult = '未进行锁屏测试';
  int historyMedicine = 0;
  String status = '正在核对提醒…';
  DateTime selected = DateTime.now(), loaded = DateTime.now();
  Timer? rollover;
  List<Map<String, Object?>> people = [], meds = [], events = [];
  List<Plan> plans = [];
  List<Map<String, Object?>> routines = [];
  Map<int, String> stopped = {};
  Map<int, Supply> summaries = {};
  List<Map<String, Object?>> pauses = [];
  Future<void> queue = Future.value();
  static const labels = ['今日', '药箱', '记录', '我的'];
  static const styles = ['薄荷晨光', '纯净白', '森屿'];
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    rollover = Timer.periodic(const Duration(minutes: 1), (_) {
      if (days(DateTime.now(), loaded) != 0) {
        selected = DateTime.now();
        refresh();
      } else if (mounted) {
        setState(() {});
      }
    });
    boot();
  }

  @override
  void dispose() {
    rollover?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) refresh();
  }

  Future<void> boot() async {
    theme = int.tryParse(await s.get('theme') ?? '0') ?? 0;
    if (theme < 0 || theme >= 3) theme = 0;
    dark = await s.get('dark') == 'true';
    large = await s.get('large') == 'true';
    speakNames = await s.get('speakNames') == 'true';
    testResult = await s.get('lockTest') ?? testResult;
    final elder = int.tryParse(await s.get('elderMember') ?? '');
    if (elder != null &&
        (await s.db.query(
          'member',
          where: 'id=?',
          whereArgs: [elder],
        )).isNotEmpty) {
      member = elder;
      simple = true;
    }
    await refresh();
    try {
      await Records(s).daily();
    } catch (_) {
      message('本机快照未保存，请检查存储空间');
    }
    if (await s.get('guide') == null && mounted) await guide();
  }

  void message(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> refresh() async {
    loaded = DateTime.now();
    final who = member;
    final args = [who];
    final group = await s.db.query('member');
    final items = await s.db.rawQuery(
      'SELECT m.*,p.root,f.threshold,f.verify,f.details,f.tracking,(SELECT count(*) FROM pool q WHERE q.root=p.root) owners,coalesce(sum(CASE WHEN b.expiry IS NULL OR b.expiry>=? THEN b.remaining ELSE 0 END),0) stock FROM medicine m JOIN pool p ON p.medicine=m.id LEFT JOIN profile f ON f.medicine=m.id LEFT JOIN visible_batch b ON m.id=b.medicine WHERE m.member=? GROUP BY m.id',
      [dateKey(loaded), who],
    );
    final pp = await s.db.rawQuery(
      'SELECT p.* FROM plan p JOIN medicine m ON m.id=p.medicine WHERE m.member=? ORDER BY p.minute',
      args,
    );
    final ev = await s.db.rawQuery(
      'SELECT i.* FROM intake i JOIN plan p ON p.id=i.plan JOIN medicine m ON m.id=p.medicine WHERE m.member=? AND revoked IS NULL ORDER BY actual DESC',
      args,
    );
    final ended = await s.db.query('stopped');
    final holds = await s.db.query('pause');
    final live = await s.db.rawQuery(
      "SELECT r.*,a.minute FROM routine r JOIN medicine m ON m.id=r.medicine LEFT JOIN anchor a ON r.id=a.routine AND a.day=? WHERE m.member=? AND r.active=1",
      [dateKey(loaded), who],
    );
    final stock = await supplies(s, loaded);
    if (Platform.isAndroid) {
      try {
        final active = await s.db.rawQuery(
          'SELECT p.* FROM plan p LEFT JOIN stopped x ON x.plan=p.id WHERE x.plan IS NULL',
        );
        final taken = await s.db.query(
          'intake',
          columns: ['plan'],
          where: 'day=? AND revoked IS NULL',
          whereArgs: [dateKey(loaded)],
        );
        final recorded = taken.map((r) => r['plan']).toSet();
        final count = active
            .map(Plan.from)
            .where(
              (p) =>
                  p.applies(loaded) &&
                  !onPause(holds, p.id, loaded) &&
                  !recorded.contains(p.id),
            )
            .length;
        await settings.invokeMethod('widget', {
          'day': dateKey(loaded),
          'summary': '全家待确认 $count 项 · ${clockText(loaded)} 更新',
        });
      } catch (_) {
        // Widget refresh must not block reminder scheduling.
      }
    }
    if (!mounted || who != member) return;
    setState(() {
      stopped = {for (final r in ended) r['plan'] as int: r['day'] as String};
      pauses = holds;
      summaries = stock;
      people = group;
      meds = items;
      routines = live;
      if (!items.any((m) => m['id'] == historyMedicine)) historyMedicine = 0;
      plans = pp.map(Plan.from).toList();
      events = ev;
    });
    queue = queue.then((_) async {
      try {
        status = await reminders.schedule(s);
      } catch (_) {
        status = '提醒未能完成排程，请检查权限后重试';
      }
      if (mounted) setState(() {});
    });
  }

  Future<String?> ask(String title, String text, List<String> actions) =>
      showDialog<String>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(title),
          content: Text(text),
          actions: [
            for (final a in actions)
              TextButton(onPressed: () => Navigator.pop(c, a), child: Text(a)),
          ],
        ),
      );
  Future<void> guide() async {
    final action = await ask(
      '让提醒准时到达',
      '1. 允许通知、声音和精确闹钟。\n\n2. 小米手机请检查自启动、锁屏通知和省电限制。不同系统版本入口会有差异。\n\n3. 完成后返回“我的”发送测试通知。应用无法保证强制停止后仍能提醒。',
      ['稍后设置', '配置权限'],
    );
    await s.set('guide', '1');
    if (action == '配置权限') {
      try {
        await reminders.request();
      } catch (_) {
        message('请在系统设置中检查通知权限');
      }
      await refresh();
    }
  }

  static const settings = MethodChannel('xiaoyao/settings');
  Future<void> testLockScreen() async {
    final action = await ask(
      '锁屏提醒测试',
      '$testResult\n\n开始后请锁屏等待约一分钟。返回此处手动记录结果，系统限制可能使提醒延迟。',
      [
        '开始测试',
        if (testResult.contains('待核实')) ...['已收到', '未收到'],
        '关闭',
      ],
    );
    if (!mounted) return;
    try {
      if (action == '开始测试') {
        final time = await reminders.lockTest();
        testResult = '${dateKey(time)} ${clockText(time)} · 待核实';
      } else if (action == '已收到' || action == '未收到') {
        testResult = testResult.replaceFirst('待核实', '手动反馈 $action');
      } else {
        return;
      }
      await s.set('lockTest', testResult);
      if (mounted) {
        setState(() {});
        message(action == '开始测试' ? '已安排测试，请现在锁屏，约一分钟后检查通知。' : testResult);
      }
    } catch (_) {
      if (mounted) message('测试未安排，请先检查通知和精确闹钟权限。');
    }
  }

  Future<void> inspectPermissions() async {
    String explain(bool? value) => value == null
        ? '需手动核对'
        : value
        ? '已开启'
        : '未开启';
    try {
      final notify = await reminders.android?.areNotificationsEnabled();
      final exact = await reminders.android?.canScheduleExactNotifications();
      final battery = await settings.invokeMethod<bool>('battery');
      if (!mounted) return;
      final choice = await ask(
        '提醒自检',
        '通知权限　${explain(notify)}\n精确闹钟　${explain(exact)}\n电池优化豁免　${explain(battery)}\n\n小米自启动、后台省电和锁屏显示需手动核对。开启权限后请返回并测试。',
        ['关闭', '通知设置', '应用详情', '申请权限'],
      );
      if (choice == '申请权限') {
        await guide();
        return;
      }
      if (choice == '通知设置' || choice == '应用详情') {
        final opened = await settings.invokeMethod<bool>(
          choice == '通知设置' ? 'notifications' : 'details',
        );
        if (opened != true) message('请在设置中搜索小药助手');
      }
    } catch (_) {
      message('无法读取设置，请手动核对');
    }
  }

  Future<String?> input(String title) => showDialog<String>(
    context: context,
    builder: (c) {
      String v = '';
      return AlertDialog(
        title: Text(title),
        content: TextField(autofocus: true, onChanged: (x) => v = x.trim()),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, v),
            child: const Text('保存'),
          ),
        ],
      );
    },
  );
  Future<bool> topUp(int id) async {
    String? expiry;
    String location = '', price = '', shop = '';
    DateTime bought = DateTime.now();
    String count = '';
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          title: const Text('新批次入库'),
          scrollable: true,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                decoration: const InputDecoration(labelText: '补充数量'),
                onChanged: (value) => count = value,
              ),
              TextField(
                decoration: const InputDecoration(labelText: '存放位置，默认家里'),
                maxLength: 30,
                onChanged: (v) => location = v,
              ),
              TextField(
                decoration: const InputDecoration(labelText: '实付总额（元，选填）'),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                onChanged: (v) => price = v.trim(),
              ),
              TextField(
                decoration: const InputDecoration(labelText: '购买渠道（选填）'),
                onChanged: (v) => shop = v,
              ),
              TextButton(
                onPressed: () async {
                  final d = await showDatePicker(
                    context: ctx,
                    firstDate: DateTime(2000),
                    lastDate: DateTime.now(),
                    initialDate: bought,
                  );
                  if (d != null && ctx.mounted) {
                    update(() => bought = d);
                  }
                },
                child: Text('购买日期 ${dateKey(bought)}'),
              ),
              TextButton(
                onPressed: () async {
                  final d = await showDatePicker(
                    context: ctx,
                    firstDate: DateTime.now(),
                    lastDate: DateTime(2100),
                  );
                  if (d != null && ctx.mounted) {
                    update(() => expiry = dateKey(d));
                  }
                },
                child: Text(expiry ?? '设置有效期（选填）'),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, count),
              child: const Text('确认入库'),
            ),
          ],
        ),
      ),
    );
    if (v == null) return false;
    try {
      await s.refill(
        id,
        units(v),
        expiry,
        location: location,
        shop: shop,
        day: dateKey(bought),
        price: price.isEmpty ? null : units(price),
      );
      await refresh();
      return true;
    } on FormatException {
      message('请核对数量和实付金额，最多两位小数');
      return false;
    }
  }

  Future<void> reminderRules(int id) async {
    final m = med(id);
    final rule = QuietHours.parse(await s.get('quiet:$id'));
    if (!mounted) return;
    bool muted = rule != null;
    int start = rule?.start ?? 1320, end = rule?.end ?? 420;
    TimeOfDay time(int value) =>
        TimeOfDay(hour: value ~/ 60, minute: value % 60);
    var repeats = m['repeats'] as int, interval = m['interval'] as int;
    final save = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          title: Text("${m['name']} · 重复提醒"),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(repeats == 0 ? '仅到点提醒一次' : '首次提醒后再提醒 $repeats 次'),
                Slider(
                  min: 0,
                  max: 10,
                  divisions: 10,
                  value: repeats.toDouble(),
                  onChanged: (v) => update(() => repeats = v.round()),
                ),
                if (repeats > 0)
                  DropdownButtonFormField<int>(
                    initialValue: interval,
                    decoration: const InputDecoration(labelText: '间隔'),
                    items: [
                      for (final n in [5, 10, 15, 20, 30, 45, 60, 90, 120, 180])
                        DropdownMenuItem(value: n, child: Text('$n 分钟')),
                    ],
                    onChanged: (v) => update(() => interval = v!),
                  ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('安静时段'),
                  value: muted,
                  onChanged: (v) => update(() => muted = v),
                ),
                if (muted) ...[
                  for (final first in [true, false])
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(first ? '开始静音' : '恢复声音'),
                      trailing: Text(time(first ? start : end).format(ctx)),
                      onTap: () async {
                        final t = await showTimePicker(
                          context: ctx,
                          initialTime: time(first ? start : end),
                        );
                        if (t != null && ctx.mounted) {
                          update(() {
                            if (first) {
                              start = t.hour * 60 + t.minute;
                            } else {
                              end = t.hour * 60 + t.minute;
                            }
                          });
                        }
                      },
                    ),
                  Text(
                    start == end
                        ? '开始和结束不可相同'
                        : '安静时段仍发送静音通知。同一分钟有其他非静音计划时，合并提醒仍有声音。',
                  ),
                ],
                const Text('同一时间合并提示，跨午夜不再重提醒。实际时间受节电设置影响。'),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: muted && start == end
                  ? null
                  : () => Navigator.pop(ctx, true),
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
    if (save == true) {
      await s.set('quiet:$id', muted ? '$start-$end' : '');
      await s.db.update(
        'medicine',
        {'repeats': repeats, 'interval': interval},
        where: 'id=?',
        whereArgs: [id],
      );
      await refresh();
    }
  }

  Future<void> quick() async {
    final items = ['添加药品', '增加用药时间', '补充库存', '补录记录', '出行备药'];
    final choice = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            for (var i = 0; i < items.length; i++)
              ListTile(
                leading: Icon(
                  [
                    Icons.medication_outlined,
                    Icons.more_time,
                    Icons.inventory_2_outlined,
                    Icons.edit_calendar,
                    Icons.luggage_outlined,
                  ][i],
                ),
                title: Text(items[i]),
                onTap: () => Navigator.pop(ctx, i),
              ),
          ],
        ),
      ),
    );
    if (choice == null || !mounted) return;
    if (choice == 0) {
      await add();
      return;
    }
    if (choice == 3) {
      setState(() {
        tab = 2;
        selected = DateTime.now();
      });
      return;
    }
    if (choice == 4) {
      await trip();
      return;
    }
    if (meds.isEmpty) {
      message('请先添加药品');
      return;
    }
    final id = await showDialog<int>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('选择药品'),
        children: [
          for (final m in meds)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, m['id']),
              child: Text("${m['name']} · ${m['unit']}"),
            ),
        ],
      ),
    );
    if (id == null || !mounted) return;
    if (choice == 1) {
      await addTime(id);
    } else {
      await topUp(id);
    }
  }

  bool planned(Plan p, DateTime day) =>
      p.applies(day) &&
      (!onPause(pauses, p.id, day) || event(p, day) != null) &&
      (!stopped.containsKey(p.id) ||
          stopped[p.id]!.compareTo(dateKey(day)) > 0 ||
          event(p, day) != null);

  Widget weekly(DateTime day) {
    final totals = <int>[], confirmed = <int>[];
    for (var n = -6; n <= 0; n++) {
      final d = nextDay(day, n);
      final due = plans.where(
        (p) =>
            (historyMedicine == 0 || historyMedicine == p.medicine) &&
            planned(p, d),
      );
      totals.add(due.length);
      confirmed.add(due.where((p) => complete(p, d)).length);
    }
    final count = totals.fold(0, (a, b) => a + b),
        done = confirmed.fold(0, (a, b) => a + b);
    return card(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('截至当日近七天 · 已确认 $done / $count 项'),
          const SizedBox(height: 16),
          Row(
            children: [
              for (var i = 0; i < 7; i++)
                Expanded(
                  child: Column(
                    children: [
                      Semantics(
                        label: '已确认 ${confirmed[i]} 项，共 ${totals[i]} 项',
                        child: RotatedBox(
                          quarterTurns: 3,
                          child: SizedBox(
                            width: 58,
                            child: LinearProgressIndicator(
                              minHeight: 10,
                              borderRadius: BorderRadius.circular(9),
                              value: totals[i] == 0
                                  ? 0
                                  : confirmed[i] / totals[i],
                            ),
                          ),
                        ),
                      ),
                      Text('${nextDay(day, i - 6).day}'),
                    ],
                  ),
                ),
            ],
          ),
          const Text('含当天尚未到点的计划。未确认不代表实际漏服。', style: TextStyle(fontSize: 12)),
        ],
      ),
    );
  }

  String? stockWarning(Map<String, Object?> m) {
    final info = summaries[m['id']];
    if (info == null) return null;
    if (info.unresolved) {
      return "${m['name']} · 有未核对的扣减，请先查看记录";
    }
    if (info.low) {
      return "${m['name']} · 余 ${display(m['stock'] as int)} ${m['unit']}，已达到补药阈值";
    }
    if (info.needsOrder(loaded)) {
      return "${m['name']} · ${dateKey(info.shortOn!)} 预计缺 ${display(info.missing)} ${m['unit']}";
    }
    if (info.expiry != null &&
        days(DateTime.parse(info.expiry!), loaded) <= 30) {
      return "${m['name']} · 有批次${info.expiry!.compareTo(dateKey(loaded)) < 0 ? '已过期' : '将于 ${info.expiry} 到期'}";
    }
    return null;
  }

  Future<void> shareStock(Map<String, Object?> item) async {
    final others = people.where((p) => p['id'] != member);
    if (others.isEmpty) {
      message('请先在右上角添加其他成员');
      return;
    }
    final target = await showDialog<Map<String, Object?>>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('共享给哪位成员？'),
        children: [
          for (final person in others)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, person),
              child: Text(person['name'].toString()),
            ),
        ],
      ),
    );
    if (target == null || !mounted) return;
    if (await ask(
          '确认共享库存',
          "${item['name']} · ${item['unit']}\n${target['name']} 将共用库存，资料和附件保持独立。请核对药品和规格。不会复制剂量，也不会合并已有药品。退出共享时按各自入库批次拆分。",
          ['取消', '确认共享'],
        ) !=
        '确认共享') {
      return;
    }
    try {
      await s.share(item['id'] as int, target['id'] as int);
      await refresh();
      if (mounted) message('已共享。请切换到该成员，在药箱单独添加用药时间。');
    } on FormatException catch (e) {
      if (mounted) message(e.message);
    }
  }

  Future<void> readToday(List<Plan> waiting, DateTime day) async {
    final text = waiting.isEmpty
        ? '今天没有待确认的计划。'
        : '今天有 ${waiting.length} 项待确认。${waiting.map((p) {
            final t = p.on(day);
            final drug = med(p.medicine);
            return "${t.hour}点${t.minute}分，${speakNames ? "${drug['name']}，计划用量 ${display(p.dose)} ${drug['unit']}。" : "请核对记录。"}";
          }).join()}';
    try {
      if (await settings.invokeMethod<bool>('speak', text) != true && mounted) {
        message('请检查系统是否已安装离线中文语音包');
      }
    } catch (_) {
      if (mounted) message('本机语音暂不可用');
    }
  }

  Future<void> drugAction(String action, Map<String, Object?> m) async {
    final id = m['id'] as int;
    if (action == 'separate') {
      if (await ask(
            '退出共享',
            "${m['name']} 将按各自入库批次拆分。历史不变，撤销旧记录仍退回原批次。退出后请核对实物。",
            ['取消', '确认退出'],
          ) !=
          '确认退出') {
        return;
      }
      await s.separate(id);
    } else if (action == 'prn') {
      final text = await input("已服用的实际数量（${m['unit']}）");
      if (text == null || !mounted) return;
      try {
        final n = units(text);
        if (n <= 0) throw const FormatException('请输入正数');
        final now = DateTime.now();
        final who = people.firstWhere((p) => p['id'] == member)['name'];
        if (await ask(
              '登记按需服用',
              "$who · ${m['name']} · ${display(n)} ${m['unit']}\n${clockText(now)} 已实际服用，不生成后续计划。",
              ['取消', '确认登记'],
            ) !=
            '确认登记') {
          return;
        }
        try {
          await s.asNeeded(id, n, now);
        } on InventoryShortage {
          if (await ask('库存不足', '是否先记录服用，稍后核对库存？', ['取消', '稍后处理']) == '稍后处理') {
            await s.asNeeded(id, n, now, defer: true);
          }
        }
      } on FormatException catch (e) {
        message(e.message);
      }
    } else {
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) =>
              action == 'profile' ? DrugProfile(s, m) : Planner(s, m),
        ),
      );
    }
    await refresh();
  }

  Widget routineTile(Map<String, Object?> r, DateTime day) {
    final shift = r['shift'] as int;
    return ListTile(
      title: Text(
        "${med(r['medicine'] as int)['name']} · ${r['label']}${shift < 0 ? '前' : '后'} ${shift.abs()} 分钟",
      ),
      subtitle: Text(r['minute'] == null ? '待填写当天事件时间，尚未安排提醒' : '今日已生成计划'),
      trailing: PopupMenuButton<String>(
        onSelected: (v) async {
          if (v == 'end' &&
              await ask('结束事件计划', '不再要求填写事件。已生成的任务保留。', ['取消', '结束']) == '结束') {
            await s.db.update(
              'routine',
              {'active': 0},
              where: 'id=?',
              whereArgs: [r['id']],
            );
            await refresh();
          }
        },
        itemBuilder: (_) => const [
          PopupMenuItem(value: 'end', child: Text('结束事件计划')),
        ],
      ),
      onTap: r['minute'] != null
          ? null
          : () async {
              final t = await showTimePicker(
                context: context,
                initialTime: TimeOfDay.now(),
                helpText: "填写今日${r['label']}时间",
              );
              if (t == null || !mounted) return;
              final at = DateTime(
                day.year,
                day.month,
                day.day,
                t.hour,
                t.minute,
              );
              final due = at.add(Duration(minutes: shift));
              if (await ask(
                    '核对任务',
                    '${dateKey(due)} ${clockText(due)}\n${due.isBefore(DateTime.now()) ? "该时间已过，请核对实际记录。" : "不改变其他固定计划。"}',
                    ['取消', '生成计划'],
                  ) !=
                  '生成计划') {
                return;
              }
              try {
                await triggerEvent(s, r, at);
                await refresh();
              } on FormatException catch (e) {
                message(e.message);
              }
            },
    );
  }

  Future<void> inventory(Map<String, Object?> m) async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => StockPage(s, m)),
    );
    await refresh();
  }

  Future<void> spending() async {
    final rows = await s.db.rawQuery(
      "SELECT p.*,m.name,m.unit,l.delta FROM purchase p JOIN batch b ON p.batch=b.id JOIN medicine m ON m.id=b.medicine JOIN ledger l ON l.batch=b.id AND l.reason='补充' WHERE m.member=? ORDER BY p.day DESC,p.id DESC",
      [member],
    );
    if (mounted) {
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => SpendingPage(rows)),
      );
    }
  }

  Future<void> addTime(int id) async {
    final chosen = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.now(),
    );
    if (chosen == null || !mounted) return;
    final quantity = await input('该时间点的每次用量');
    if (quantity == null || !mounted) return;
    final cycle = await showDialog<Cycle>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('重复周期'),
        children: [
          for (final c in Cycle.values.where(
            (v) => v != Cycle.prn && v != Cycle.custom,
          ))
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, c),
              child: Text(c.label),
            ),
        ],
      ),
    );
    if (cycle == null) return;
    try {
      final ok = await s.addSlot(
        id,
        units(quantity),
        chosen.hour * 60 + chosen.minute,
        cycle,
      );
      if (!ok) {
        message('该时间点已有计划');
        return;
      }
      await refresh();
      message('已新增用药时间');
    } on FormatException catch (e) {
      message(e.message);
    }
  }

  Future<void> trip() async {
    final dates = await showDateRangePicker(
      context: context,
      firstDate: DateTime.now(),
      lastDate: nextDay(DateTime.now(), 365),
    );
    if (dates == null || !mounted) return;
    final lines = <String>[];
    for (final m in meds) {
      final group = plans.where(
        (p) => p.medicine == m['id'] && !stopped.containsKey(p.id),
      );
      var total = 0;
      for (var n = 0; n <= days(dates.end, dates.start); n++) {
        final d = nextDay(dates.start, n);
        for (final p in group) {
          if (planned(p, d) && event(p, d) == null) total += p.dose;
        }
      }
      if (total == 0) continue;
      final stock = await s.db.query(
        'visible_batch',
        where: 'medicine=?',
        whereArgs: [m['id']],
      );
      final usable = stock
          .map(Batch.from)
          .where((b) => b.usable(dates.end))
          .fold<int>(0, (v, b) => v + b.remaining);
      lines.add(
        "${m['name']}　${display(total)} ${m['unit']}　${total > usable ? '缺 ${display(total - usable)}' : '充足'}",
      );
    }
    if (!mounted) return;
    await ask(
      '出行备药清单',
      "${lines.isEmpty ? '没有用药计划' : lines.join('\n')}\n\n仅计算当前成员未记录且未暂停的计划。共享库存未预留其他成员用量，请另行核对。只统计返程日仍有效的当前库存，不扣减库存。",
      ['关闭'],
    );
  }

  Map<String, Object?> med(int id) => meds.firstWhere((m) => m['id'] == id);
  Map<String, Object?>? event(Plan p, DateTime d) => events
      .where((e) => e['plan'] == p.id && e['day'] == dateKey(d))
      .firstOrNull;
  bool complete(Plan p, DateTime day) {
    final e = event(p, day);
    return MedicineStore.taken(e) && e?['quantity'] == null;
  }

  Future<void> dataPage() async {
    await queue;
    if (!mounted) return;
    final restored = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => DataPage(
          Records(s),
          member,
          people.firstWhere((p) => p['id'] == member)['name'].toString(),
          meds,
        ),
      ),
    );
    if (restored == true && mounted) {
      member = 1;
      tab = 0;
      selected = DateTime.now();
      await boot();
      await queue;
      message('已恢复数据。请检查首页提醒状态。');
    }
  }

  Future<void> pause(Plan p) async {
    final now = DateTime.now();
    final end = await showDatePicker(
      context: context,
      helpText: '从今天暂停至所选日（含当天）',
      initialDate: now,
      firstDate: now,
      lastDate: nextDay(now, 3650),
    );
    if (end == null) return;
    await s.db.insert('pause', {
      'plan': p.id,
      'start': dateKey(now),
      'finish': dateKey(end),
    });
    await refresh();
  }

  Future<void> resumePlan(Plan p) async {
    final now = DateTime.now();
    await s.db.transaction((tx) async {
      await tx.delete(
        'pause',
        where: 'plan=? AND start>=?',
        whereArgs: [p.id, dateKey(now)],
      );
      await tx.update(
        'pause',
        {'finish': dateKey(nextDay(now, -1))},
        where: 'plan=? AND finish>=?',
        whereArgs: [p.id, dateKey(now)],
      );
    });
    await refresh();
  }

  Future<void> checkGroup(List<Plan> group, DateTime day) async {
    final chosen = <Plan>{};
    final owner = people.firstWhere((p) => p['id'] == member)['name'];
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          scrollable: true,
          title: Text('$owner · ${clockText(group.first.on(day))}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('只勾选已按计划足量服用的项目。部分服用请单独记录。'),
              for (final p in group)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: chosen.contains(p),
                  title: Text(med(p.medicine)['name'] as String),
                  subtitle: Text(
                    "${display(p.dose)} ${med(p.medicine)['unit']}",
                  ),
                  onChanged: (v) => update(() {
                    if (v == true) {
                      chosen.add(p);
                    } else {
                      chosen.remove(p);
                    }
                  }),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: chosen.isEmpty ? null : () => Navigator.pop(ctx, true),
              child: Text('确认已服 ${chosen.length} 项'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    if (chosen.any((p) => med(p.medicine)['verify'] == 1) &&
        await ask(
              '再次核对',
              chosen
                  .map(
                    (p) =>
                        "${med(p.medicine)['name']} · ${display(p.dose)} ${med(p.medicine)['unit']}",
                  )
                  .join('\n'),
              ['取消', '确认登记'],
            ) !=
            '确认登记') {
      return;
    }
    try {
      await s.confirmGroup(member, day, chosen.toList());
    } on InventoryShortage {
      message('有药品库存不足，本批均未保存。请单独记录或补充库存。');
    } on FormatException catch (e) {
      message(e.message);
    }
    await refresh();
  }

  Future<void> take(Plan p, DateTime d, {int? quantity}) async {
    final m = med(p.medicine);
    DateTime at = DateTime.now();
    bool calibrated = false;
    if (days(d, at) < 0) {
      final actualDay = await showDatePicker(
        context: context,
        initialDate: d,
        firstDate: DateTime(2000),
        lastDate: dateOnly(at),
        helpText: '实际服用日期，计划归属日保持不变',
      );
      if (actualDay == null || !mounted) return;
      final time = await showTimePicker(
        context: context,
        initialTime: TimeOfDay.fromDateTime(p.on(d)),
      );
      if (time == null) return;
      at = DateTime(
        actualDay.year,
        actualDay.month,
        actualDay.day,
        time.hour,
        time.minute,
      );
      if (at.isAfter(DateTime.now())) {
        message('实际时间不能晚于现在');
        return;
      }
      if (!mounted) return;
      final choice = await ask(
        '核对补录',
        "${m['name']} · ${display(quantity ?? p.dose)} ${m['unit']}\n实际时间 ${dateKey(at)} ${clockText(at)}",
        ['取消', '已校准，不扣减', '确认补录'],
      );
      if (choice == null || choice == '取消') return;
      calibrated = choice == '已校准，不扣减';
    } else if (simple || m['verify'] == 1 || p.on(d).isAfter(at)) {
      final early = p.on(d).isAfter(at);
      final owner = people.firstWhere((v) => v['id'] == member)['name'];
      if (await ask(
            early ? '核对提前记录' : '核对服用记录',
            "$owner · ${m['name']} · ${display(p.dose)} ${m['unit']}\n计划时间 ${clockText(p.on(d))}，仅在确实已经服用时记录。",
            ['取消', '确认已服用'],
          ) !=
          '确认已服用') {
        return;
      }
    }
    try {
      await s.confirm(p, d, at, quantity: quantity, calibrated: calibrated);
    } on InventoryShortage {
      final a = await ask(
        '库存不足',
        "${m['name']} · ${m['owners'] == 1 ? '个人库存' : '共享库存'}余 ${display(m['stock'] as int)} ${m['unit']}，本次需记 ${display(quantity ?? p.dose)} ${m['unit']}。稍后处理会保留本次记录，暂不扣减库存。",
        ['稍后处理', '立即补充'],
      );
      if (a == null) return;
      if (a == '立即补充' && !await topUp(p.medicine)) return;
      try {
        await s.confirm(p, d, at, defer: a == '稍后处理', quantity: quantity);
      } on InventoryShortage {
        message('仍有缺口，尚未保存服药记录');
      }
    }
    await refresh();
  }

  Future<void> add() async {
    final created = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => AddMedicine(s, member)),
    );
    if (created == true && mounted) {
      tab = 0;
      await refresh();
    }
  }

  Widget card(Widget content) => Card(
    margin: const EdgeInsets.symmetric(vertical: 6),
    elevation: 0,
    child: Padding(padding: const EdgeInsets.all(14), child: content),
  );
  Future<void> later(Plan p, {DateTime? target}) async {
    try {
      await s.postpone(p, DateTime.now(), target: target);
      await refresh();
      await queue;
      message(status);
    } on FormatException catch (error) {
      message(error.message);
    }
  }

  Future<void> changeMode(bool enabled) async {
    if (people.isEmpty) return;
    final name = people.firstWhere((p) => p['id'] == member)['name'];
    final action = enabled ? '进入长辈模式' : '退出长辈模式';
    if (await ask(
          action,
          enabled ? '只显示 $name 的今日计划。其他成员仍会收到提醒。' : '返回标准页面后可以切换成员、管理药箱或更正记录。',
          ['取消', '确认'],
        ) !=
        '确认') {
      return;
    }
    await s.set('elderMember', enabled ? '$member' : '');
    if (mounted) {
      setState(() {
        simple = enabled;
        tab = 0;
      });
    }
  }

  Widget elderHome(List<Plan> list, DateTime today, ColorScheme colors) {
    if (people.isEmpty) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final owner = people.firstWhere((p) => p['id'] == member)['name'];
    final waiting = list.where((p) => event(p, today) == null).toList()
      ..sort((a, b) => a.on(today).compareTo(b.on(today)));
    final logged = list.where((p) => event(p, today) != null);
    final low = meds.map(stockWarning).whereType<String>();
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              '$owner · 今日用药',
              style: const TextStyle(fontSize: 21, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Text(
              '${today.month} 月 ${today.day} 日 · ${waiting.length} 项待确认',
              style: TextStyle(
                color: colors.primary,
                fontSize: 17,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 12),
            if (list.isEmpty) const Text('今天没有用药计划'),
            if (Platform.isAndroid)
              OutlinedButton.icon(
                onPressed: () => readToday(waiting, today),
                icon: const Icon(Icons.volume_up_outlined),
                label: const Text('朗读待确认计划'),
              ),
            if (waiting.isEmpty && list.isNotEmpty) const Text('今天的计划都已记录'),
            for (final p in waiting)
              card(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (Platform.isAndroid)
                      BoxPhoto(s, med(p.medicine)['id'] as int),
                    Text(
                      clockText(p.on(today)),
                      style: TextStyle(
                        color: colors.primary,
                        fontSize: 26,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      med(p.medicine)['name'].toString(),
                      style: const TextStyle(
                        fontSize: 21,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Text(
                      "计划用量 ${display(p.dose)} ${med(p.medicine)['unit']}",
                      style: const TextStyle(fontSize: 17),
                    ),
                    const SizedBox(height: 16),
                    FilledButton(
                      onPressed: () => take(p, today),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 60),
                      ),
                      child: const Text('我已服用', style: TextStyle(fontSize: 18)),
                    ),
                    if (!p.on(today).isAfter(DateTime.now())) ...[
                      const SizedBox(height: 8),
                      OutlinedButton(
                        onPressed: () => later(p),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 56),
                        ),
                        child: const Text('稍后 10 分钟'),
                      ),
                    ],
                  ],
                ),
              ),
            if (logged.isNotEmpty)
              const Padding(
                padding: EdgeInsets.only(top: 12),
                child: Text('今日记录'),
              ),
            for (final p in logged)
              card(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      "${clockText(p.on(today))} · ${med(p.medicine)['name']}",
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    Text(
                      "${MedicineStore.taken(event(p, today)) ? '已服用 · ' : ''}${event(p, today)!['status']} · ${clockText(DateTime.parse(event(p, today)!['actual'] as String).toLocal())}",
                    ),
                    if (event(p, today)!['quantity'] != null)
                      Text(
                        "部分服用 ${display(event(p, today)!['quantity'] as int)} ${med(p.medicine)['unit']}",
                      ),
                  ],
                ),
              ),
            for (final warning in low) card(Text(warning)),
            const SizedBox(height: 12),
            Text(status),
            const SizedBox(height: 20),
            OutlinedButton(
              onPressed: () => changeMode(false),
              child: const Text('退出长辈模式'),
            ),
          ],
        ),
      ),
    );
  }

  Widget task(Plan p, DateTime d) {
    final m = med(p.medicine), e = event(p, d);
    final last = events
        .where(
          (r) =>
              r['plan'] != null &&
              r['id'] != e?['id'] &&
              MedicineStore.taken(r) &&
              plans.any((v) => v.id == r['plan'] && v.medicine == p.medicine),
        )
        .firstOrNull;
    final when = clockText(p.on(d));
    return card(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            "$when   ${m['name']}",
            style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w600),
          ),
          Text("${display(p.dose)} ${m['unit']}  ·  ${p.label}"),
          if (last != null && e == null && days(d, loaded) == 0)
            Text(
              "上次记录服用 · ${DateTime.parse(last['actual'] as String).toLocal().toString().substring(0, 16)}",
            ),
          if (e == null && days(d, loaded) < 0) const Text('自动漏服 · 未核实'),
          if (e != null && !MedicineStore.taken(e))
            Text("${e['status']} · 未扣库存"),
          if (e != null && MedicineStore.taken(e))
            Text(
              "${e['quantity'] == null ? '已服用' : '部分服用 ${display(e['quantity'] as int)} ${m['unit']}'}  ${clockText(DateTime.parse(e['actual'] as String).toLocal())}  ·  ${e['status']}",
            ),
          if (e?['note'] != null) Text(e!['note'].toString()),
          Wrap(
            spacing: 6,
            children: [
              if (e == null)
                FilledButton(
                  onPressed: () => take(p, d),
                  child: Text(days(d, loaded) < 0 ? '补录' : '确认已服用'),
                ),
              if (e == null)
                PopupMenuButton<String>(
                  tooltip: '更多记录方式',
                  itemBuilder: (_) => [
                    const PopupMenuItem(value: 'partial', child: Text('部分服用')),
                    if (days(d, loaded) == 0 &&
                        !p.on(d).isAfter(DateTime.now()))
                      const PopupMenuItem(
                        value: 'delay',
                        child: Text('延后到指定时间'),
                      ),
                    if (days(d, loaded) == 0)
                      const PopupMenuItem(
                        value: 'pause',
                        child: Text('临时暂停计划'),
                      ),
                    for (final mark in MedicineStore.marks)
                      PopupMenuItem(value: mark, child: Text(mark)),
                  ],
                  onSelected: (mark) async {
                    if (mark == 'delay') {
                      final t = await showTimePicker(
                        context: context,
                        initialTime: TimeOfDay.now(),
                      );
                      if (t != null && mounted) {
                        await later(
                          p,
                          target: DateTime(
                            d.year,
                            d.month,
                            d.day,
                            t.hour,
                            t.minute,
                          ),
                        );
                      }
                      return;
                    }
                    if (mark == 'pause') {
                      await pause(p);
                      return;
                    }
                    if (mark == 'partial') {
                      final text = await input("实际服用量（${m['unit']}）");
                      if (text == null || !mounted) return;
                      try {
                        final n = units(text);
                        if (n <= 0 || n >= p.dose) {
                          message('请填写小于计划量的正数');
                          return;
                        }
                        await take(p, d, quantity: n);
                      } on FormatException catch (error) {
                        message(error.message);
                      }
                      return;
                    }
                    if (await ask(mark, '本次不扣库存，停止这一项后续提醒。若之后核实为已服用，可撤销后补录。', [
                          '取消',
                          '保存',
                        ]) !=
                        '保存') {
                      return;
                    }
                    await s.confirm(p, d, DateTime.now(), mark: mark);
                    await refresh();
                  },
                ),
              if (e == null &&
                  days(d, loaded) == 0 &&
                  !p.on(d).isAfter(DateTime.now()))
                TextButton(
                  onPressed: () => later(p),
                  child: const Text('稍后 10 分钟'),
                ),
              if (p.cycle != Cycle.prn &&
                  days(d, loaded) == 0 &&
                  !stopped.containsKey(p.id))
                TextButton(
                  onPressed: () async {
                    if (await ask('结束这项计划', '保留既往记录，从现在起停止这一时间点的提醒。', [
                          '取消',
                          '结束计划',
                        ]) ==
                        '结束计划') {
                      await s.stop(p);
                      await refresh();
                    }
                  },
                  child: const Text('结束计划'),
                ),
              if (e != null)
                TextButton(
                  onPressed: () async {
                    final text = await input('用药感受或备注（留空清除）');
                    if (text == null) return;
                    await s.db.update(
                      'intake',
                      {'note': text.isEmpty ? null : text},
                      where: 'id=?',
                      whereArgs: [e['id']],
                    );
                    await refresh();
                  },
                  child: const Text('备注'),
                ),
              if (e != null)
                TextButton(
                  onPressed: () async {
                    if (await ask('撤销记录', '只恢复本次实际扣减的库存。', ['取消', '确认撤销']) ==
                        '确认撤销') {
                      await s.undo(e['id'] as int);
                      await refresh();
                    }
                  },
                  child: const Text('撤销'),
                ),
              if (e?['status'] == '待核对')
                TextButton(
                  onPressed: () async {
                    if (await ask('已校准库存？', '确认实物已盘点且包含本次扣减，本次将不再扣减。', [
                          '取消',
                          '确认已校准',
                        ]) ==
                        '确认已校准') {
                      await s.db.update(
                        'intake',
                        {'status': '已校准'},
                        where: "id=? AND status='待核对' AND revoked IS NULL",
                        whereArgs: [e!['id']],
                      );
                      await refresh();
                    }
                  },
                  child: const Text('库存已校准'),
                ),
              if (e?['status'] == '待核对')
                OutlinedButton(
                  onPressed: () async {
                    try {
                      await s.reconcile(e!['id'] as int);
                      await refresh();
                    } on InventoryShortage {
                      message('请先到药箱补充库存');
                    }
                  },
                  child: const Text('核对并扣减'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final primary = [
      const Color(0xff08796b),
      const Color(0xff20303c),
      const Color(0xff124c39),
    ][theme];
    final colors = ColorScheme.fromSeed(
      seedColor: primary,
      brightness: dark ? Brightness.dark : Brightness.light,
    );
    final today = dateOnly(loaded);
    final day = tab == 2 ? selected : today;
    final list = plans
        .where(
          (p) =>
              planned(p, day) &&
              (tab != 2 ||
                  historyMedicine == 0 ||
                  historyMedicine == p.medicine),
        )
        .toList();
    final done = list.where((p) => complete(p, day)).length;
    final upcoming = list.where((p) => event(p, day) == null).firstOrNull;
    final groups = <int, List<Plan>>{};
    if (tab == 0 && !simple) {
      for (final p in list) {
        if (event(p, day) == null && !p.on(day).isAfter(DateTime.now())) {
          groups.putIfAbsent(p.minute, () => []).add(p);
        }
      }
    }
    return Theme(
      data: ThemeData(colorScheme: colors, useMaterial3: true),
      child: MediaQuery.withClampedTextScaling(
        minScaleFactor: simple
            ? 1.35
            : large
            ? 1.3
            : 1,
        child: simple
            ? elderHome(list, today, colors)
            : Scaffold(
                appBar: AppBar(
                  title: Text(
                    labels[tab],
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  actions: [
                    if (people.isNotEmpty)
                      PopupMenuButton<int>(
                        onSelected: (id) async {
                          if (id < 0) {
                            final name = await input('成员昵称');
                            if (name == null || name.isEmpty) return;
                            if (people.any((p) => p['name'] == name)) {
                              message('昵称已存在');
                              return;
                            }
                            id = await s.db.insert('member', {'name': name});
                          }
                          member = id;
                          await refresh();
                        },
                        itemBuilder: (c) => [
                          for (final p in people)
                            PopupMenuItem(
                              value: p['id'] as int,
                              child: Text(p['name'].toString()),
                            ),
                          const PopupMenuItem(value: -1, child: Text('添加成员')),
                        ],
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Text(
                            "${people.firstWhere((p) => p['id'] == member)['name']} ▾",
                          ),
                        ),
                      ),
                  ],
                ),
                body: ListView(
                  key: ValueKey((tab, member)),
                  padding: const EdgeInsets.fromLTRB(18, 8, 18, 90),
                  children: [
                    if (tab == 0) ...[
                      Container(
                        padding: const EdgeInsets.all(21),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(28),
                          gradient: LinearGradient(
                            colors: theme == 2
                                ? [
                                    const Color(0xff144332),
                                    const Color(0xff39735c),
                                  ]
                                : [
                                    colors.primaryContainer,
                                    colors.surfaceContainerLow,
                                  ],
                          ),
                        ),
                        child: DefaultTextStyle(
                          style: TextStyle(
                            color: theme == 2 ? Colors.white : colors.onSurface,
                            fontSize: 15,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${dateKey(day)}    已确认 $done / ${list.length}',
                              ),
                              const SizedBox(height: 10),
                              Text(
                                upcoming == null
                                    ? (list.isEmpty
                                          ? '添加第一项计划'
                                          : done == list.length
                                          ? '今日已完成'
                                          : '暂无待确认项')
                                    : clockText(upcoming.on(day)),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 32,
                                ),
                              ),
                              if (upcoming != null)
                                Text("待确认 · ${med(upcoming.medicine)['name']}"),
                              const SizedBox(height: 16),
                              LinearProgressIndicator(
                                value: list.isEmpty ? 0 : done / list.length,
                                borderRadius: BorderRadius.circular(8),
                                minHeight: 7,
                              ),
                            ],
                          ),
                        ),
                      ),
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.notifications_outlined),
                        title: Text(
                          status,
                          style: const TextStyle(fontSize: 13),
                        ),
                        onTap: guide,
                      ),
                      for (final m in meds)
                        if (stockWarning(m) case final String warning)
                          ListTile(
                            leading: const Icon(Icons.inventory_2_outlined),
                            title: Text(warning),
                            onTap: () {
                              if (summaries[m['id']]?.unresolved == true) {
                                final ids = plans
                                    .where((p) => p.medicine == m['id'])
                                    .map((p) => p.id)
                                    .toSet();
                                final row = events
                                    .where(
                                      (e) =>
                                          ids.contains(e['plan']) &&
                                          e['status'] == '待核对',
                                    )
                                    .firstOrNull;
                                if (row == null) {
                                  message('共享成员有待核对的记录，请切换成员查看');
                                  return;
                                }
                                historyMedicine = 0;
                                setState(() {
                                  selected = DateTime.parse(
                                    row['day'] as String,
                                  );
                                  tab = 2;
                                });
                              } else {
                                inventory(m);
                              }
                            },
                          ),
                    ],
                    if (tab == 2)
                      ListTile(
                        leading: const Icon(Icons.calendar_month),
                        title: Text(dateKey(day)),
                        trailing: const Text('选择日期'),
                        onTap: () async {
                          final d = await showDatePicker(
                            context: context,
                            initialDate: day,
                            firstDate: DateTime(2000),
                            lastDate: DateTime.now(),
                          );
                          if (d != null) setState(() => selected = d);
                        },
                      ),
                    if (tab == 2 && people.isNotEmpty) ...[
                      Wrap(
                        spacing: 12,
                        children: [
                          OutlinedButton.icon(
                            icon: const Icon(Icons.insights),
                            label: const Text('用药统计'),
                            onPressed: () {
                              final name =
                                  people.firstWhere(
                                        (p) => p['id'] == member,
                                      )['name']
                                      as String;
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => TrendPage(
                                    name,
                                    dateOnly(day),
                                    TrendData(
                                      plans,
                                      pauses,
                                      meds,
                                      stopped,
                                      events,
                                      DateTime.now(),
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                          PopupMenuButton<int>(
                            onSelected: (v) =>
                                setState(() => historyMedicine = v),
                            itemBuilder: (_) => [
                              const PopupMenuItem(
                                value: 0,
                                child: Text('全部药品'),
                              ),
                              for (final m in meds)
                                PopupMenuItem(
                                  value: m['id'] as int,
                                  child: Text("${m['name']} · #${m['id']}"),
                                ),
                            ],
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 14),
                              child: Text(
                                historyMedicine == 0
                                    ? '全部药品 ▾'
                                    : "${med(historyMedicine)['name']} ▾",
                              ),
                            ),
                          ),
                        ],
                      ),
                      weekly(day),
                    ],
                    if (tab == 0)
                      for (final r in routines) routineTile(r, today),
                    if (tab == 2)
                      for (final p in plans.where(
                        (p) =>
                            p.cycle == Cycle.prn &&
                            event(p, day) != null &&
                            (historyMedicine == 0 ||
                                p.medicine == historyMedicine),
                      ))
                        task(p, day),
                    if (tab == 0 || tab == 2) ...[
                      for (final group in groups.values.where(
                        (g) => g.length > 1,
                      ))
                        OutlinedButton.icon(
                          onPressed: () => checkGroup(group, day),
                          icon: const Icon(Icons.checklist),
                          label: Text(
                            '${clockText(group.first.on(day))} · 勾选已服项目（${group.length} 项）',
                          ),
                        ),
                      if (list.isEmpty) const Center(child: Text('该日暂无计划')),
                      for (final p in list) task(p, day),
                    ],
                    if (tab == 1) ...[
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.receipt_long_outlined),
                        title: const Text('购药记录与支出'),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: spending,
                      ),
                      if (meds.any(
                        (m) => summaries[m['id']]?.needsOrder(loaded) == true,
                      ))
                        Card(
                          child: ExpansionTile(
                            initiallyExpanded: true,
                            title: const Text('待补药清单'),
                            children: [
                              for (final m in meds.where(
                                (m) =>
                                    summaries[m['id']]?.needsOrder(loaded) ==
                                    true,
                              ))
                                ListTile(
                                  title: Text(stockWarning(m)!),
                                  trailing: TextButton(
                                    onPressed: () => topUp(m['id'] as int),
                                    child: const Text('补充'),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      for (final p in plans.where(
                        (p) =>
                            onPause(pauses, p.id, today) &&
                            !stopped.containsKey(p.id),
                      ))
                        ListTile(
                          title: Text(
                            "${med(p.medicine)['name']} · ${clockText(p.on(today))} 已暂停",
                          ),
                          trailing: TextButton(
                            onPressed: () => resumePlan(p),
                            child: const Text('提前恢复'),
                          ),
                        ),
                      OutlinedButton.icon(
                        onPressed: trip,
                        icon: const Icon(Icons.luggage_outlined),
                        label: const Text('出行备药清单'),
                      ),
                      if (meds.isEmpty) const Text('点击下方 ＋ 添加药品'),
                      for (final m in meds)
                        card(
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: const Icon(Icons.medication_outlined),
                            onTap: () => inventory(m),
                            title: Text(
                              "${m['name']}${(m['owners'] as int) > 1 ? ' · 共享' : ''}",
                            ),
                            subtitle: Text(
                              m['tracking'] == 0
                                  ? '未管理库存'
                                  : "余 ${display(m['stock'] as int)} ${m['unit']}",
                            ),
                            trailing: PopupMenuButton<String>(
                              onSelected: (action) {
                                final id = m['id'] as int;
                                if ([
                                  'profile',
                                  'schedule',
                                  'prn',
                                  'separate',
                                ].contains(action)) {
                                  drugAction(action, m);
                                } else if (action == 'files') {
                                  Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) => Leaflets(
                                        s,
                                        m['id'] as int,
                                        m['name'] as String,
                                      ),
                                    ),
                                  );
                                } else if (action == 'share') {
                                  shareStock(m);
                                } else if (action == 'refill') {
                                  topUp(id);
                                } else if (action == 'rules') {
                                  reminderRules(id);
                                } else {
                                  addTime(id);
                                }
                              },
                              itemBuilder: (_) => [
                                const PopupMenuItem(
                                  value: 'profile',
                                  child: Text('资料与库存设置'),
                                ),
                                const PopupMenuItem(
                                  value: 'schedule',
                                  child: Text('高级计划'),
                                ),
                                const PopupMenuItem(
                                  value: 'prn',
                                  child: Text('登记按需服用'),
                                ),
                                if (m['id'] != m['root'])
                                  const PopupMenuItem(
                                    value: 'separate',
                                    child: Text('退出共享'),
                                  ),
                                if (Platform.isAndroid)
                                  const PopupMenuItem(
                                    value: 'files',
                                    child: Text('药盒与说明书'),
                                  ),
                                const PopupMenuItem(
                                  value: 'share',
                                  child: Text('共享库存'),
                                ),
                                const PopupMenuItem(
                                  value: 'refill',
                                  child: Text('补充库存'),
                                ),
                                const PopupMenuItem(
                                  value: 'time',
                                  child: Text('增加用药时间'),
                                ),
                                const PopupMenuItem(
                                  value: 'rules',
                                  child: Text('重复提醒'),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                    if (tab == 3) ...[
                      if (Platform.isAndroid && people.isNotEmpty)
                        ListTile(
                          leading: const Icon(Icons.folder_copy_outlined),
                          title: const Text('备份与报告'),
                          subtitle: const Text('加密备份、恢复、Excel 和 PDF'),
                          onTap: dataPage,
                        ),
                      if (Platform.isAndroid)
                        ListTile(
                          leading: const Icon(Icons.tune),
                          title: const Text('检查系统权限'),
                          subtitle: const Text('通知、精确闹钟、电池优化'),
                          onTap: inspectPermissions,
                        ),
                      ListTile(
                        title: const Text('提醒保障中心'),
                        subtitle: Text(status),
                        onTap: guide,
                      ),
                      OutlinedButton(
                        onPressed: () async {
                          try {
                            await reminders.test();
                          } catch (_) {
                            message('无法发送，请检查通知设置');
                          }
                        },
                        child: const Text('发送测试通知'),
                      ),
                      ListTile(
                        leading: const Icon(Icons.lock_clock_outlined),
                        title: const Text('锁屏提醒测试'),
                        subtitle: Text(testResult),
                        onTap: testLockScreen,
                      ),
                      const SizedBox(height: 22),
                      const LockSetting(),
                      if (Platform.isAndroid)
                        SwitchListTile(
                          title: const Text('朗读药名与计划用量'),
                          subtitle: const Text('仅在长辈模式点按朗读时使用，默认只读时间。'),
                          value: speakNames,
                          onChanged: (v) {
                            setState(() => speakNames = v);
                            s.set('speakNames', '$v');
                          },
                        ),
                      ListTile(
                        leading: const Icon(Icons.accessibility_new_rounded),
                        title: const Text('长辈模式'),
                        subtitle: const Text('只看当前成员的今日用药，大字大按钮'),
                        onTap: () => changeMode(true),
                      ),
                      const Text('外观主题'),
                      for (var i = 0; i < styles.length; i++)
                        ListTile(
                          title: Text(styles[i]),
                          trailing: theme == i ? const Icon(Icons.check) : null,
                          onTap: () {
                            setState(() => theme = i);
                            s.set('theme', '$i');
                          },
                        ),
                      SwitchListTile(
                        title: const Text('深色模式'),
                        value: dark,
                        onChanged: (v) {
                          setState(() => dark = v);
                          s.set('dark', '$v');
                        },
                      ),
                      SwitchListTile(
                        title: const Text('大字模式'),
                        value: large,
                        onChanged: (v) {
                          setState(() => large = v);
                          s.set('large', '$v');
                        },
                      ),
                      const Text(
                        '本机测试版 · 数据仅保存在当前设备。卸载会丢失记录。提醒仍需在本机核验，请保留原有提醒方式。',
                      ),
                    ],
                  ],
                ),
                bottomNavigationBar: NavigationBar(
                  indicatorColor: dark
                      ? colors.primaryContainer
                      : Color.alphaBlend(
                          primary.withValues(alpha: .14),
                          Colors.white,
                        ),
                  indicatorShape: const StadiumBorder(),
                  labelTextStyle: WidgetStateProperty.resolveWith((states) {
                    final active = states.contains(WidgetState.selected);
                    return TextStyle(
                      fontSize: large ? 15 : 13,
                      fontWeight: active ? FontWeight.w800 : FontWeight.w500,
                      color: active
                          ? (dark ? colors.primary : primary)
                          : colors.onSurfaceVariant,
                    );
                  }),
                  selectedIndex: tab < 2 ? tab : tab + 1,
                  onDestinationSelected: (v) {
                    if (v == 2) {
                      quick();
                      return;
                    }
                    if ((v < 2 ? v : v - 1) == tab) return;
                    setState(() {
                      tab = v < 2 ? v : v - 1;
                      selected = DateTime.now();
                    });
                  },
                  destinations: [
                    for (var i = 0; i < 4; i++) ...[
                      if (i == 2)
                        NavigationDestination(
                          icon: CircleAvatar(
                            backgroundColor: colors.primary,
                            foregroundColor: colors.onPrimary,
                            child: const Icon(Icons.add),
                          ),
                          label: '添加',
                        ),
                      NavigationDestination(
                        selectedIcon: Icon(
                          [
                            Icons.home_rounded,
                            Icons.medical_services_rounded,
                            Icons.event_note_rounded,
                            Icons.person_rounded,
                          ][i],
                          color: dark ? colors.onPrimaryContainer : primary,
                          size: 28,
                        ),
                        icon: Icon(
                          [
                            Icons.home_outlined,
                            Icons.medical_services_outlined,
                            Icons.event_note_outlined,
                            Icons.person_outline,
                          ][i],
                        ),
                        label: labels[i],
                      ),
                    ],
                  ],
                ),
              ),
      ),
    );
  }
}

class AddMedicine extends StatefulWidget {
  final MedicineStore store;
  final int member;
  const AddMedicine(this.store, this.member, {super.key});
  @override
  State<AddMedicine> createState() => _AddMedicineState();
}

class _AddMedicineState extends State<AddMedicine> {
  final nameField = TextEditingController();
  bool scanning = false;
  @override
  void dispose() {
    nameField.dispose();
    super.dispose();
  }

  Future<void> scan(String method) async {
    setState(() {
      scanning = true;
      error = '';
    });
    try {
      final bytes = await media.invokeMethod<Object>(method);
      if (bytes == null || !mounted) return;
      final text = await media.invokeMethod<String>('ocr', bytes);
      if (!mounted) return;
      if (text == null || text.trim().isEmpty) {
        setState(() => error = '未识别到文字，请重新拍摄或手动输入');
        return;
      }
      final selected = await showDialog<String>(
        context: context,
        builder: (ctx) => SimpleDialog(
          title: const Text('核对药盒，选择药名'),
          children: [
            for (final line
                in text
                    .split('\n')
                    .map((v) => v.trim())
                    .where((v) => v.isNotEmpty && v.length <= 32)
                    .toSet())
              SimpleDialogOption(
                onPressed: () => Navigator.pop(ctx, line),
                child: Text(line),
              ),
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('放弃识别，手动填写'),
            ),
          ],
        ),
      );
      if (selected != null && mounted) {
        nameField.text = selected;
        name = selected;
      }
    } catch (_) {
      if (mounted) setState(() => error = '识别失败，请核对图片或手动输入');
    } finally {
      if (mounted) setState(() => scanning = false);
    }
  }

  String name = '', unit = '片', amount = '0', dose = '1', error = '';
  bool saving = false;
  Cycle cycle = Cycle.daily;
  TimeOfDay time = TimeOfDay.now();
  Widget field(String label, String value, ValueChanged<String> onChange) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: TextFormField(
          initialValue: value,
          onChanged: onChange,
          maxLength: 32,
          decoration: InputDecoration(
            labelText: label,
            counterText: '',
            border: const OutlineInputBorder(),
          ),
        ),
      );
  Future<void> save() async {
    if (saving) return;
    setState(() => saving = true);
    try {
      await widget.store.addMedicine(
        widget.member,
        name,
        unit,
        units(amount),
        cycle == Cycle.prn ? 1 : units(dose),
        time.hour * 60 + time.minute,
        DateTime.now(),
        cycle,
      );
      if (mounted) Navigator.pop(context, true);
    } on FormatException catch (e) {
      setState(() {
        error = e.message;
        saving = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          error = '保存失败，请检查本机存储';
          saving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('快速添加')),
    body: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        if (Platform.isAndroid) ...[
          Wrap(
            spacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: scanning || saving ? null : () => scan('camera'),
                icon: const Icon(Icons.camera_alt_outlined),
                label: const Text('拍照识别'),
              ),
              OutlinedButton(
                onPressed: scanning || saving ? null : () => scan('image'),
                child: const Text('从图片识别'),
              ),
            ],
          ),
          if (scanning) const LinearProgressIndicator(),
          const Text('只填入选中的药名。请核对原包装并手动填写其他信息。'),
          const SizedBox(height: 16),
        ],
        TextFormField(
          controller: nameField,
          maxLength: 32,
          decoration: const InputDecoration(
            labelText: '药品名称',
            border: OutlineInputBorder(),
          ),
          onChanged: (x) => name = x,
        ),
        field('计量单位', unit, (x) => unit = x),
        field('当前总库存', amount, (x) => amount = x),
        if (cycle != Cycle.prn) field('每次用量', dose, (x) => dose = x),
        if (cycle != Cycle.prn)
          ListTile(
            title: const Text('提醒时间'),
            trailing: Text(time.format(context)),
            onTap: () async {
              final t = await showTimePicker(
                context: context,
                initialTime: time,
              );
              if (t != null) setState(() => time = t);
            },
          ),
        DropdownButtonFormField<Cycle>(
          initialValue: cycle,
          items: [
            for (final v in Cycle.values.where((c) => c != Cycle.custom))
              DropdownMenuItem(
                value: v,
                child: Text(v == Cycle.prn ? '按需或常备' : v.label),
              ),
          ],
          onChanged: (v) => setState(() => cycle = v!),
        ),
        Text(
          error,
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
        FilledButton(
          onPressed: saving || scanning ? null : save,
          child: Text(cycle == Cycle.prn ? '保存到药箱' : '保存计划'),
        ),
      ],
    ),
  );
}
