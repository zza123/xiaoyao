import 'dart:ffi' show DynamicLibrary;
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sqlite3/open.dart';
import 'package:xiaoyao/assistant.dart';
import 'package:xiaoyao/reminders.dart';
import 'package:xiaoyao/store.dart';

class DemoReminders extends ReminderService {
  @override
  Future<String> schedule(MedicineStore store) async => '测试排程';
}

void main() {
  if (Platform.isWindows) {
    open.overrideFor(
      OperatingSystem.windows,
      () => DynamicLibrary.open('winsqlite3.dll'),
    );
  }
  testWidgets('add medicine, confirm, review balance, undo at narrow width', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 820);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final db = await databaseFactoryFfiNoIsolate.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(version: 5, onCreate: MedicineStore.create),
    );
    final store = MedicineStore(db);
    await store.set('guide', '1');
    await tester.pumpWidget(
      MaterialApp(
        home: Assistant(store: store, reminders: DemoReminders()),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> tap(String text) async {
      final target = find.text(text).last;
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    void active(int index) {
      expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        index,
      );
    }

    active(0);
    await tap('我的');
    active(4);
    await tap('添加');
    active(4);
    await tap('添加药品');
    await tester.enterText(find.byType(TextFormField).first, '测试药');
    await tester.enterText(find.byType(TextFormField).at(2), '15');
    await tap('保存计划');
    active(0);
    await tap('确认已服用');
    await tap('药箱');
    active(1);
    expect(find.text('余 14 片'), findsOneWidget);
    await tap('记录');
    active(3);
    await tap('用药统计');
    await tap('当月');
    expect(find.text('完整服用 1 / 1 项'), findsOneWidget);
    await tap('当年');
    expect(find.text('完整服用 1 / 1 项'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tap('撤销');
    await tap('确认撤销');
    await tap('药箱');
    expect(find.text('余 15 片'), findsOneWidget);
    await tap('余 15 片');
    expect(find.text('家里 · 15 片'), findsOneWidget);
    await tester.tap(find.byType(PopupMenuButton<String>).first);
    await tester.pumpAndSettle();
    await tap('转移');
    final fields = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(fields.first, '3');
    await tester.enterText(fields.last, '办公室');
    await tap('确认转移');
    expect(find.text('家里 · 12 片'), findsOneWidget);
    expect(find.text('办公室 · 3 片'), findsOneWidget);
    expect(find.text('可用 15 片'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    active(1);
    await tap('购药记录与支出');
    expect(find.text('购药记录'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tap('我的');
    await tap('长辈模式');
    await tap('确认');
    expect(find.byType(NavigationBar), findsNothing);
    await tap('我已服用');
    await tap('取消');
    expect(find.text('我已服用'), findsOneWidget);
    await tap('我已服用');
    await tap('确认已服用');
    expect(find.text('我已服用'), findsNothing);
    expect(find.text('今天的计划都已记录'), findsOneWidget);
    await tap('退出长辈模式');
    await tap('确认');
    await tap('药箱');
    expect(find.text('余 14 片'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await db.close();
  });
}
