import 'package:flutter_test/flutter_test.dart';

import 'package:expense_manager/utils/budget_insights.dart';

void main() {
  test('Chỉ cảnh báo hạn mức khi đã chi từ 80 phần trăm', () {
    expect(
      BudgetPlanning.needsLimitAttention(BudgetPlanning.status(1000, 799)),
      isFalse,
    );
    expect(
      BudgetPlanning.needsLimitAttention(BudgetPlanning.status(1000, 800)),
      isTrue,
    );
    expect(
      BudgetPlanning.needsLimitAttention(BudgetPlanning.status(1000, 999)),
      isTrue,
    );
  });
  test('Hết và vượt hạn mức đều cần chú ý', () {
    expect(
      BudgetPlanning.needsLimitAttention(BudgetPlanning.status(1000, 1000)),
      isTrue,
    );
    expect(
      BudgetPlanning.needsLimitAttention(BudgetPlanning.status(1000, 1001)),
      isTrue,
    );
  });
  test('Chi chưa đặt hạn mức được nhắc riêng', () {
    expect(
      BudgetPlanning.needsLimitAttention(BudgetPlanning.status(null, 100)),
      isFalse,
    );
    expect(
      BudgetPlanning.needsLimitAttention(BudgetPlanning.status(null, 0)),
      isFalse,
    );
    expect(BudgetPlanning.status(null, 100), BudgetStatus.unplanned);
  });
  test('Dự báo đầu tháng không làm tăng số cảnh báo chính', () {
    final limits = {
      'education': 3000000,
      'food': 3000000,
      'shopping': 2000000,
      'health': 500000,
      'charity': 500000,
    };
    final spending = {
      'education': 3000000,
      'food': 540000,
      'shopping': 334000,
      'health': 100000,
      'charity': 150000,
    };
    expect(
      BudgetPlanning.projectedRisk(
        limit: 3000000,
        spent: 540000,
        month: DateTime(2026, 12),
        today: DateTime(2026, 12, 5),
      ),
      isTrue,
    );
    expect(BudgetPlanning.limitAttentionCount(limits, spending), 1);
  });
  test('Đếm cùng một quy tắc khi có mục sắp hết, hết và vượt', () {
    expect(
      BudgetPlanning.limitAttentionCount(
        {'a': 1000, 'b': 1000, 'c': 1000, 'd': 1000, 'e': 0},
        {'a': 800, 'b': 1000, 'c': 1001, 'd': 799, 'e': 100, 'f': 100},
      ),
      3,
    );
  });
}
