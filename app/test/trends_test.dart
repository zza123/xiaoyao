import 'package:flutter_test/flutter_test.dart';
import 'package:xiaoyao/domain.dart';
import 'package:xiaoyao/trends.dart';

void main() {
  test(
    'month, year and seven-day views distinguish missing from future and partial',
    () {
      final day = DateTime(2028, 3, 1);
      final plans = [
        Plan(1, 1, 100, 480, DateTime(2028, 2, 26), Cycle.daily),
        Plan(2, 2, 200, 960, day, Cycle.daily),
      ];
      final data = TrendData(
        plans,
        [
          {'plan': 1, 'start': '2028-02-26', 'finish': '2028-02-26'},
        ],
        [],
        {},
        [
          {'plan': 1, 'day': '2028-02-27', 'status': '已跳过'},
          {'plan': 1, 'day': '2028-02-28', 'status': '已扣减', 'revoked': '撤销'},
          {'plan': 1, 'day': '2028-02-29', 'status': '已扣减', 'quantity': 50},
          {'plan': 1, 'day': '2028-03-01', 'status': '待核对'},
        ],
        DateTime(2028, 3, 1, 12),
      );
      final (week, bins) = data.range(day, 0, 0);
      expect(bins.length, 7);
      expect(week.total, 5);
      expect(week.full, 1);
      expect(week.part, 1);
      expect(week.later, 1);
      expect(week.missing, 1);
      expect(week.pendingStock, 1);
      expect(week.use[1], 150);
      expect(week.marked['已跳过'], 1);
      expect(data.range(day, 1, 1).$1.total, 1);
      expect(data.range(day, 2, 1).$1.total, 4);
      expect(data.range(day, 2, 0).$2.length, 3);
    },
  );
}
