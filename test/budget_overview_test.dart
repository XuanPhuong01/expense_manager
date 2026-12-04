import 'package:flutter_test/flutter_test.dart';
import 'package:expense_manager/utils/budget_insights.dart';

void main() {
  test('Tổng còn dương không che mất danh mục vượt mức', () {
    final result = BudgetOverview.calculate(
      {
        'food': 4000000,
        'transport': 1000000,
        'shopping': 2000000,
        'education': 100000,
        'health': 500000,
      },
      {'education': 3000000},
    );
    expect(result.totalLimit, 7600000);
    expect(result.usedWithLimit, 3000000);
    expect(result.netRemaining, 4600000);
    expect(result.remainingInCategories, 7500000);
    expect(result.overage, 2900000);
    expect(result.overCount, 1);
  });
  test('Bỏ hạn mức không làm biến mất khoản chi', () {
    final result = BudgetOverview.calculate(
      {'food': 4000000},
      {'education': 3000000},
    );
    expect(result.usedWithLimit, 0);
    expect(result.unbudgetedSpending, 3000000);
    expect(result.netRemaining, 4000000);
  });
  test('Chưa đặt ngân sách vẫn ghi nhận khoản chi', () {
    final result = BudgetOverview.calculate({}, {'other': 25000});
    expect(result.totalLimit, 0);
    expect(result.unbudgetedSpending, 25000);
    expect(result.overCount, 0);
  });
  test('Hết hạn mức khác vượt hạn mức', () {
    final result = BudgetOverview.calculate({'food': 100000}, {'food': 100000});
    expect(result.atLimitCount, 1);
    expect(result.overCount, 0);
    expect(result.netRemaining, 0);
  });
  test('Tỷ lệ lớn và sát ngưỡng hiển thị rõ', () {
    expect(BudgetOverview.usageLabel(3000000, 100000), 'Gấp 30 lần');
    expect(BudgetOverview.usageLabel(99999, 100000), '99,9%');
    expect(BudgetOverview.usageLabel(100000, 100000), '100%');
    expect(BudgetOverview.usageLabel(225000, 100000), 'Gấp 2,3 lần');
  });
}
