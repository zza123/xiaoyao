import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/services.dart' show MethodChannel, PlatformException;
import 'package:material_ui/material_ui.dart';
import 'records.dart';
import 'domain.dart' hide Row;

class DataPage extends StatefulWidget {
  final Records records;
  final int member;
  final String name;
  final List<Map<String, Object?>> medicines;
  const DataPage(
    this.records,
    this.member,
    this.name,
    this.medicines, {
    super.key,
  });
  @override
  State<DataPage> createState() => _DataPageState();
}

class _DataPageState extends State<DataPage> {
  static const files = MethodChannel('xiaoyao/documents');
  Records get records => widget.records;
  bool busy = false;
  DateTimeRange range = DateTimeRange(
    start: nextDay(DateTime.now(), -29),
    end: dateOnly(DateTime.now()),
  );
  int? mid;
  String tip = '';
  void result(String s) {
    if (mounted) setState(() => tip = s);
  }

  Future<void> run(Future<void> Function() action) async {
    if (busy) return;
    setState(() {
      busy = true;
      tip = '';
    });
    try {
      await action();
    } on PlatformException catch (e) {
      result(switch (e.code) {
        'no_lock' => '请先设置手机锁屏密码，再验证身份。',
        'requires_26' => '加密文件需要 Android 8.0 或更高版本。',
        _ => '操作失败。请检查备份密码、文件完整性及存储空间。',
      });
    } on FormatException catch (e) {
      result(e.message);
    } catch (_) {
      result('操作未完成。请核对文件格式及本机空间。');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<bool> auth() async =>
      (await files.invokeMethod<bool>('authenticate')) == true;
  Future<String?> password(bool confirm) async {
    if (!mounted) return null;
    String first = '', second = '', error = '';
    return showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          title: Text(confirm ? '设置备份密码' : '输入备份密码'),
          scrollable: true,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('至少 8 个字符。密码只用于此文件，忘记后无法找回。'),
              TextField(
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                decoration: const InputDecoration(labelText: '独立密码'),
                onChanged: (v) => first = v,
              ),
              if (confirm)
                TextField(
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: const InputDecoration(labelText: '再次输入'),
                  onChanged: (v) => second = v,
                ),
              if (error.isNotEmpty)
                Text(
                  error,
                  style: TextStyle(color: Theme.of(ctx).colorScheme.error),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () {
                if (first.trim().runes.length < 8 ||
                    confirm && first != second) {
                  update(() => error = '长度不足或两次输入不一致');
                  return;
                }
                Navigator.pop(ctx, first);
              },
              child: const Text('继续'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> save(String ext, String mime, Uint8List bytes) async {
    final ok = await files.invokeMethod<bool>('save', {
      'bytes': bytes,
      'name': '小药助手-${dateKey(DateTime.now())}.$ext',
      'mime': mime,
    });
    result(ok == true ? '文件已保存至所选位置' : '已取消保存');
  }

  Future<void> backup() async {
    if (!await auth()) return;
    final pass = await password(true);
    if (pass == null) return;
    await records.check();
    final bytes = utf8.encode(await records.export());
    if (bytes.length > Records.maxBytes) {
      throw const FormatException('备份超过 16 MB');
    }
    final data = await files.invokeMethod<Uint8List>('protect', {
      'bytes': bytes,
      'password': pass,
    });
    await save('xyao', 'application/octet-stream', data!);
  }

  Future<void> restore([String? snapshot]) async {
    if (!await auth()) return;
    if (snapshot == null) {
      final bytes = await files.invokeMethod<Uint8List>('open');
      if (bytes == null) return;
      final pass = await password(false);
      if (pass == null) return;
      final decrypted = await files.invokeMethod<Uint8List>('unprotect', {
        'bytes': bytes,
        'password': pass,
      });
      snapshot = utf8.decode(decrypted!);
    }
    final data = Records.parse(snapshot);
    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('确认恢复全部成员？'),
        content: Text(
          "建立时间  ${DateTime.parse(data['created']).toLocal().toString().substring(0, 16)}\n${data['member'].length} 位成员 · ${data['medicine'].length} 种药品\n${data['plan'].length} 个计划 · ${data['intake'].length} 条记录（含撤销）\n${data['attachment'].length} 份附件 · ${data['sharing'].length} 条共享关联\n\n将替换全部成员的本机数据并重新安排提醒。恢复前会保存本机快照。",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('替换并恢复'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await records.restore(snapshot);
    if (mounted) Navigator.pop(context, true);
  }

  Future<void> local() async {
    final db = records.store.db;
    final rows = await db.query(
      'recovery',
      columns: ['id', 'reason', 'created'],
      orderBy: 'id DESC',
    );
    if (rows.isEmpty) {
      result('尚无快照。添加药品后下次启动会自动保存。');
      return;
    }
    if (!mounted) return;
    final id = await showDialog<int>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('选择本机快照'),
        children: [
          for (final r in rows)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, r['id']),
              child: Text(
                "${DateTime.parse(r['created'] as String).toLocal().toString().substring(0, 16)}  ${r['reason']}",
              ),
            ),
        ],
      ),
    );
    if (id == null) return;
    await restore(await records.localSnapshot(id));
  }

  Future<void> report(String ext) async {
    if (!await auth()) return;
    final rows = await records.report(
      widget.member,
      mid,
      range.start,
      range.end,
    );
    final bytes = await files.invokeMethod<Uint8List>(ext, {'rows': rows});
    await save(
      ext,
      ext == 'pdf'
          ? 'application/pdf'
          : 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      bytes!,
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: Scaffold(
      appBar: AppBar(title: const Text('备份与报告')),
      body: Column(
        children: [
          if (busy) const LinearProgressIndicator(),
          if (tip.isNotEmpty)
            Padding(padding: const EdgeInsets.all(14), child: Text(tip)),
          Expanded(
            child: AbsorbPointer(
              absorbing: busy,
              child: ListView(
                padding: const EdgeInsets.all(18),
                children: [
                  Text(
                    '全部成员 · 数据保护',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 8),
                  const Text('本机最多保留 7 份快照。卸载或丢失手机后只能用外部加密文件恢复，请把备份另存至安全位置。'),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: () => run(backup),
                    icon: const Icon(Icons.lock_outline),
                    label: const Text('导出加密备份'),
                  ),
                  OutlinedButton(
                    onPressed: () => run(() => restore()),
                    child: const Text('从 .xyao 文件恢复'),
                  ),
                  ListTile(
                    leading: const Icon(Icons.history),
                    title: const Text('恢复本机快照'),
                    onTap: () => run(local),
                  ),
                  ListTile(
                    leading: const Icon(Icons.fact_check_outlined),
                    title: const Text('检查数据完整性'),
                    onTap: () => run(() async {
                      result(await records.diagnostics());
                    }),
                  ),
                  const Divider(height: 32),
                  Text(
                    '${widget.name} · 用药报告',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const Text('按计划日期导出已保存的记录，不含撤销。文件未加密，包含用药与备注信息，请妥善保管。'),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      '${dateKey(range.start)} 至 ${dateKey(range.end)}',
                    ),
                    trailing: const Icon(Icons.calendar_month),
                    onTap: () async {
                      final r = await showDateRangePicker(
                        context: context,
                        firstDate: DateTime(2000),
                        lastDate: DateTime.now(),
                        initialDateRange: range,
                      );
                      if (r != null && mounted) setState(() => range = r);
                    },
                  ),
                  DropdownButtonFormField<int>(
                    initialValue: 0,
                    isExpanded: true,
                    items: [
                      const DropdownMenuItem(value: 0, child: Text('全部药品')),
                      for (final m in widget.medicines)
                        DropdownMenuItem(
                          value: m['id'] as int,
                          child: Text(
                            m['name'] as String,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (v) => setState(() => mid = v == 0 ? null : v),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 12,
                    children: [
                      for (final ext in ['xlsx', 'pdf'])
                        FilledButton.tonal(
                          onPressed: () => run(() => report(ext)),
                          child: Text(ext == 'xlsx' ? '导出 Excel' : '导出 PDF'),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
