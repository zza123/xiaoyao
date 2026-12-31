import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xiaoyao/privacy.dart';

void main() {
  testWidgets(
    'lock guards cold start, routes, background and setting changes',
    (tester) async {
      final mock = tester.binding.defaultBinaryMessenger;
      const prefs = MethodChannel('xiaoyao/settings');
      const auth = MethodChannel('xiaoyao/documents');
      bool enabled = true, allow = false;
      mock.setMockMethodCallHandler(prefs, (call) async {
        if (call.method == 'locked') return enabled;
        enabled = call.arguments as bool;
        return true;
      });
      mock.setMockMethodCallHandler(auth, (call) async => allow ? true : null);
      addTearDown(() {
        mock.setMockMethodCallHandler(prefs, null);
        mock.setMockMethodCallHandler(auth, null);
      });
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => PrivacyGate(child: child!),
          home: Scaffold(
            body: Column(
              children: [
                const LockSetting(),
                Builder(
                  builder: (ctx) => TextButton(
                    onPressed: () => Navigator.push(
                      ctx,
                      MaterialPageRoute(
                        builder: (_) => const Scaffold(body: Text('private')),
                      ),
                    ),
                    child: const Text('detail'),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> tap(String name) async {
        await tester.tap(find.text(name));
        await tester.pumpAndSettle();
      }

      await tap('解锁');
      expect(find.text('detail'), findsNothing);
      allow = true;
      await tap('解锁');
      await tap('detail');
      expect(find.text('private'), findsOneWidget);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text('private'), findsNothing);
      await tap('解锁');
      expect(find.text('private'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      allow = false;
      await tap('应用锁');
      expect(enabled, isTrue);
      allow = true;
      await tap('应用锁');
      expect(enabled, isFalse);
      await tap('应用锁');
      expect(enabled, isTrue);
    },
  );
}
