import 'package:flutter_test/flutter_test.dart';
import 'package:xiaoyao/assistant.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

void main() {
  testWidgets('Local storage failure shows a recovery screen', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          storeProvider.overrideWith((ref) => throw StateError('unavailable')),
        ],
        child: const MedicineApp(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('重试'), findsOneWidget);
  });
}
