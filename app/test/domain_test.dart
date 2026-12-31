import 'package:flutter_test/flutter_test.dart';
import 'package:xiaoyao/domain.dart';

void main() {
  final d = DateTime(2026, 12, 31);
  test('fixed precision', () {
    expect(units('0.25'), 25);
    expect(display(1000), '10');
    expect(display(1050), '10.5');
    expect(display(0), '0');
    expect(() => units('1.001'), throwsFormatException);
  });
  test('courses and year boundary', () {
    expect(Cycle.alternate.matches(d, DateTime(2027, 1, 2)), isTrue);
    expect(Cycle.monthly.matches(d, DateTime(2027, 2, 28)), isFalse);
    expect(Cycle.course.matches(d, nextDay(d, 7)), isFalse);
    expect(Cycle.rotating.matches(d, nextDay(d, 14)), isTrue);
    expect(Cycle.daily.matches(d, nextDay(d, -1)), isFalse);
    expect(requiredFor([Plan(1, 1, 50, 480, d, Cycle.alternate)], d, 5), 150);
  });
  test('exclude expired and consume earliest expiry atomically', () {
    const stock = [
      Batch(1, 200),
      Batch(2, 100, '2026-12-30'),
      Batch(3, 50, '2026-12-31'),
    ];
    expect(allocate(stock, 100, d), {3: 50, 1: 50});
    expect(allocate(stock, 251, d), isEmpty);
  });
}
