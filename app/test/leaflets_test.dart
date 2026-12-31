import 'dart:convert';
import 'dart:ffi' show DynamicLibrary;
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sqlite3/open.dart';
import 'package:xiaoyao/leaflets.dart';
import 'package:xiaoyao/records.dart';
import 'package:xiaoyao/store.dart';
import 'package:xiaoyao/domain.dart' show Cycle;

void main() {
  if (Platform.isWindows) {
    open.overrideFor(
      OperatingSystem.windows,
      () => DynamicLibrary.open('winsqlite3.dll'),
    );
  }
  testWidgets(
    'leaflet review, favorites, storage diagnostics and independent preferences',
    (tester) async {
      tester.view.physicalSize = const Size(360, 820);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final db = await databaseFactoryFfiNoIsolate.openDatabase(
        inMemoryDatabasePath,
        options: OpenDatabaseOptions(
          version: 5,
          onCreate: MedicineStore.create,
        ),
      );
      final s = MedicineStore(db);
      final records = Records(s);
      final id = await s.addMedicine(
        1,
        '样品',
        '片',
        500,
        100,
        480,
        DateTime.now(),
        Cycle.daily,
      );
      const pixel =
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';
      final mock = tester.binding.defaultBinaryMessenger;
      mock.setMockMethodCallHandler(
        media,
        (call) async => switch (call.method) {
          'image' => base64Decode(pixel),
          'ocr' => '测试结果',
          _ => null,
        },
      );
      addTearDown(() => mock.setMockMethodCallHandler(media, null));
      await tester.pumpWidget(MaterialApp(home: Leaflets(s, id, '样品')));
      await tester.pumpAndSettle();
      Future<void> tap(String label) async {
        final f = find.text(label).last;
        await tester.ensureVisible(f);
        await tester.tap(f);
        // The progress bar behind an open review dialog keeps animating.
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump(const Duration(milliseconds: 500));
      }

      await tap('导入图片');
      await tap('确认');
      await tester.tap(find.byTooltip('收藏'));
      await tester.pumpAndSettle();
      await tap('仅收藏');
      await tap('说明书');
      await tap('识别当前页');
      expect(find.text('测试结果'), findsOneWidget);
      await tap('取消');
      expect((await db.query('attachment')).single['notes'], '');
      await tap('识别当前页');
      await tester.enterText(find.byType(TextFormField), '人工校对');
      await tap('确认');
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '人工校对');
      await tester.pumpAndSettle();
      expect(find.text('说明书'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '不存在');
      await tester.pumpAndSettle();
      expect(find.text('说明书'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await s.set('quiet:$id', '1320-420');
      await s.set('lockTest', 'private');
      final saved = await records.export();
      expect(saved.contains('private'), isFalse);
      await s.set('quiet:$id', '');
      await records.restore(saved);
      expect(await s.get('quiet:$id'), '1320-420');
      expect((await db.query('attachment')).single['star'], 1);
      expect(await records.diagnostics(), contains('附件空间'));
      await db.close();
    },
  );
}
