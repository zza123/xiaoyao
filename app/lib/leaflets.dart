import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:material_ui/material_ui.dart';
import 'store.dart';

const media = MethodChannel('xiaoyao/media');

Future<String?> reviewText(
  BuildContext context,
  String label,
  String initial, {
  int limit = 4000,
}) async {
  String text = initial;
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      scrollable: true,
      title: Text(label),
      content: TextFormField(
        initialValue: text,
        maxLength: limit,
        minLines: 1,
        maxLines: limit > 100 ? 10 : 2,
        onChanged: (v) => text = v,
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, text.trim()),
          child: const Text('确认'),
        ),
      ],
    ),
  );
}

Future<void> addFile(
  MedicineStore store,
  int root,
  String kind,
  String title,
  Uint8List bytes,
) async {
  if (bytes.isEmpty || bytes.length > 1400000 || title.trim().isEmpty) {
    throw const FormatException('请填写标题，单个附件最大 1.4 MB');
  }
  final body = base64Encode(bytes);
  await store.db.transaction((tx) async {
    final used =
        (await tx.rawQuery(
              'SELECT coalesce(sum(length(body)),0) n FROM attachment',
            )).single['n']
            as int;
    if (used + body.length > 12000000) {
      throw const FormatException('附件空间已满，请先备份并清理旧附件');
    }
    await tx.insert('attachment', {
      'medicine': root,
      'kind': kind,
      'title': title.trim(),
      'body': body,
      'star': 0,
      'notes': '',
    });
  });
}

class Leaflets extends StatefulWidget {
  final MedicineStore store;
  final int root;
  final String name;
  const Leaflets(this.store, this.root, this.name, {super.key});
  @override
  State<Leaflets> createState() => _LeafletsState();
}

class _LeafletsState extends State<Leaflets> {
  List<Map<String, Object?>> files = [];
  String query = '';
  bool busy = false, starred = false;
  @override
  void initState() {
    super.initState();
    reload();
  }

  Future<void> reload() async {
    final result = await widget.store.db.query(
      'attachment',
      columns: ['id', 'title', 'kind', 'notes', 'star'],
      where: 'medicine=?',
      whereArgs: [widget.root],
      orderBy: 'star DESC,id DESC',
    );
    if (mounted) setState(() => files = result);
  }

  Future<void> run(Future<void> Function() action) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await action();
      await reload();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              e is FormatException ? e.message : '无法处理文件，请检查格式、相机或文件大小。',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> pick(String method, String kind) async {
    final bytes = await media.invokeMethod<Uint8List>(method);
    if (bytes == null || !mounted) return;
    final title = await reviewText(
      context,
      '附件名称',
      kind == 'box' ? '药盒照片' : '说明书',
      limit: 60,
    );
    if (title != null) {
      await addFile(widget.store, widget.root, kind, title, bytes);
    }
  }

  Future<void> open(Map<String, Object?> file) async {
    final row = (await widget.store.db.query(
      'attachment',
      where: 'id=?',
      whereArgs: [file['id']],
    )).single;
    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => Reader(widget.store, row)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final visible = files.where(
      (f) =>
          (!starred || f['star'] == 1) &&
          "${f['title']} ${f['notes']}".toLowerCase().contains(query),
    );
    return Scaffold(
      appBar: AppBar(title: Text(widget.name)),
      body: ListView(
        padding: const EdgeInsets.all(18),
        children: [
          Text('药盒与说明书', style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 10),
          const Text('最新药盒照片用于长辈模式。附件归当前成员。图片会压缩，PDF 限 1.4 MB，所有附件合计约 9 MB。'),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            children: [
              FilledButton.icon(
                onPressed: busy ? null : () => run(() => pick('camera', 'box')),
                icon: const Icon(Icons.camera_alt_outlined),
                label: const Text('拍药盒'),
              ),
              OutlinedButton(
                onPressed: busy ? null : () => run(() => pick('image', 'box')),
                child: const Text('选药盒照片'),
              ),
              OutlinedButton(
                onPressed: busy
                    ? null
                    : () => run(() => pick('camera', 'photo')),
                child: const Text('拍说明书'),
              ),
              OutlinedButton(
                onPressed: busy
                    ? null
                    : () => run(() => pick('image', 'photo')),
                child: const Text('导入图片'),
              ),
              OutlinedButton(
                onPressed: busy ? null : () => run(() => pick('pdf', 'pdf')),
                child: const Text('导入 PDF'),
              ),
            ],
          ),
          if (busy) const LinearProgressIndicator(),
          TextField(
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: '搜索标题或已核对文字',
            ),
            onChanged: (v) => setState(() => query = v.trim().toLowerCase()),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: FilterChip(
              label: const Text('仅收藏'),
              selected: starred,
              onSelected: (v) => setState(() => starred = v),
            ),
          ),
          if (visible.isEmpty)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: Text('暂无匹配的资料')),
            ),
          for (final f in visible)
            Card(
              child: ListTile(
                leading: Icon(
                  f['kind'] == 'pdf'
                      ? Icons.picture_as_pdf_outlined
                      : Icons.image_outlined,
                ),
                title: Text(f['title'] as String),
                subtitle: Text(
                  f['kind'] == 'box'
                      ? '药盒照片'
                      : f['kind'] == 'pdf'
                      ? 'PDF 说明书'
                      : '说明书图片',
                ),
                onTap: busy ? null : () => run(() => open(f)),
                trailing: IconButton(
                  tooltip: '收藏',
                  icon: Icon(f['star'] == 1 ? Icons.star : Icons.star_outline),
                  onPressed: busy
                      ? null
                      : () => run(() async {
                          await widget.store.db.update(
                            'attachment',
                            {'star': 1 - (f['star'] as int)},
                            where: 'id=?',
                            whereArgs: [f['id']],
                          );
                        }),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class Reader extends StatefulWidget {
  final MedicineStore store;
  final Map<String, Object?> row;
  const Reader(this.store, this.row, {super.key});
  @override
  State<Reader> createState() => _ReaderState();
}

class _ReaderState extends State<Reader> {
  late final original = base64Decode(widget.row['body'] as String);
  late String notes = widget.row['notes'] as String;
  Uint8List? image;
  int index = 0, count = 1;
  bool busy = false;
  @override
  void initState() {
    super.initState();
    if (widget.row['kind'] == 'pdf') {
      page(0);
    } else {
      image = original;
    }
  }

  void error() {
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('操作失败，请检查文件或重试。')));
    }
  }

  Future<void> page(int n) async {
    setState(() => busy = true);
    try {
      final result = await media.invokeMapMethod<String, dynamic>('page', {
        'bytes': original,
        'index': n,
      });
      if (mounted) {
        setState(() {
          index = n;
          count = result!['count'] as int;
          image = result['bytes'] as Uint8List;
        });
      }
    } catch (_) {
      error();
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> edit(bool scan) async {
    setState(() => busy = true);
    try {
      final text = scan ? await media.invokeMethod<String>('ocr', image) : null;
      if (!mounted) return;
      final value = await reviewText(
        context,
        scan ? '核对识别文字后保存' : '可检索文字',
        scan ? [notes, text ?? ''].join('\n').trim().takeText(4000) : notes,
      );
      if (value == null) return;
      await widget.store.db.update(
        'attachment',
        {'notes': value},
        where: 'id=?',
        whereArgs: [widget.row['id']],
      );
      notes = value;
    } catch (_) {
      error();
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> remove() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除这份附件？'),
        content: const Text('已生成的备份仍可能保留副本。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('确认删除'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await widget.store.db.delete(
      'attachment',
      where: 'id=?',
      whereArgs: [widget.row['id']],
    );
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(widget.row['title'] as String),
      actions: [
        IconButton(
          tooltip: '删除附件',
          onPressed: busy ? null : remove,
          icon: const Icon(Icons.delete_outline),
        ),
      ],
    ),
    body: SafeArea(
      child: Column(
        children: [
          if (busy) const LinearProgressIndicator(),
          Expanded(
            child: image == null
                ? const Center(child: Text('正在读取或文件不可用'))
                : InteractiveViewer(
                    key: ValueKey(index),
                    maxScale: 8,
                    child: Center(
                      child: Image.memory(
                        image!,
                        fit: BoxFit.contain,
                        errorBuilder: (_, _, _) => const Text('图像不可用'),
                      ),
                    ),
                  ),
          ),
          if (count > 1)
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  onPressed: busy || index == 0 ? null : () => page(index - 1),
                  icon: const Icon(Icons.chevron_left),
                ),
                Text('${index + 1} / $count'),
                IconButton(
                  onPressed: busy || index + 1 == count
                      ? null
                      : () => page(index + 1),
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
          Wrap(
            spacing: 12,
            children: [
              OutlinedButton(
                onPressed: busy ? null : () => edit(false),
                child: const Text('查看或编辑文字'),
              ),
              FilledButton(
                onPressed: busy || image == null ? null : () => edit(true),
                child: const Text('识别当前页'),
              ),
            ],
          ),
          const Padding(
            padding: EdgeInsets.all(10),
            child: Text('识别可能有误，请逐字核对原图。'),
          ),
        ],
      ),
    ),
  );
}

extension on String {
  String takeText(int n) => length <= n ? this : substring(0, n);
}

class BoxPhoto extends StatefulWidget {
  final MedicineStore store;
  final int root;
  const BoxPhoto(this.store, this.root, {super.key});
  @override
  State<BoxPhoto> createState() => _PhotoState();
}

class _PhotoState extends State<BoxPhoto> {
  Future<Uint8List?> read() async {
    final rows = await widget.store.db.query(
      'attachment',
      columns: ['body'],
      where: "medicine=? AND kind='box'",
      whereArgs: [widget.root],
      orderBy: 'id DESC',
      limit: 1,
    );
    return rows.isEmpty ? null : base64Decode(rows.first['body'] as String);
  }

  late Future<Uint8List?> bytes = read();
  @override
  void didUpdateWidget(BoxPhoto old) {
    super.didUpdateWidget(old);
    if (old.root != widget.root) bytes = read();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List?>(
    future: bytes,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done ||
          snapshot.data == null) {
        return const SizedBox.shrink();
      }
      return ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: Image.memory(
          snapshot.data!,
          height: 150,
          fit: BoxFit.contain,
          cacheWidth: 580,
          semanticLabel: '药盒照片',
          errorBuilder: (_, _, _) => const Text('照片不可用'),
        ),
      );
    },
  );
}
