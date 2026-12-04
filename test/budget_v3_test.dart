import 'package:flutter_test/flutter_test.dart';
import 'package:expense_manager/utils/budget_insights.dart';

void main() {
  test('Phân biệt chưa đặt và có chi chưa đặt', () {
    expect(BudgetPlanning.status(null, 0), BudgetStatus.unset);
    expect(BudgetPlanning.status(null, 1000), BudgetStatus.unplanned);
  });
  test('Ngưỡng 80% chính xác', () {
    expect(BudgetPlanning.status(100000, 79999), BudgetStatus.within);
    expect(BudgetPlanning.status(100000, 80000), BudgetStatus.near);
  });
  test('Hết hạn mức và vượt hạn mức', () {
    expect(BudgetPlanning.status(100000, 100000), BudgetStatus.exhausted);
    expect(BudgetPlanning.status(100000, 100001), BudgetStatus.over);
  });
  test('Bộ lọc cần chú ý', () {
    expect(BudgetStatus.values.where(BudgetPlanning.needsAttention).toSet(), {
      BudgetStatus.over,
      BudgetStatus.exhausted,
      BudgetStatus.near,
      BudgetStatus.unplanned,
    });
  });
  test('Sao chép chỉ mục chưa đặt', () {
    expect(
      BudgetPlanning.missingLimits(
        {'food': 4000000, 'health': 500000},
        {'food'},
      ),
      {'health': 500000},
    );
  });
  test('Bỏ qua dữ liệu hạn mức không hợp lệ', () {
    expect(
      BudgetPlanning.missingLimits({
        'custom': 100000,
        'other': 999,
        'food': 1000000000000,
        'health': 1000,
      }, {}),
      {'health': 1000},
    );
  });
  test('Sao chép lần nữa không tạo mục mới', () {
    final previous = {'food': 2000000};
    final first = BudgetPlanning.missingLimits(previous, {});
    expect(BudgetPlanning.missingLimits(previous, first.keys.toSet()), isEmpty);
  });
  test('Tổng chi tháng gồm cả chi chưa có hạn mức', () {
    final result = BudgetOverview.calculate(
      {'food': 500000},
      {'food': 100000, 'unmapped:Phóng sinh': 50000},
    );
    expect(result.usedWithLimit + result.unbudgetedSpending, 150000);
    expect(result.netRemaining, 400000);
  });
}
