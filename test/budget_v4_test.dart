import 'package:flutter_test/flutter_test.dart';
import 'package:expense_manager/utils/budget_insights.dart';

void main() {
  final month = DateTime(2026, 12);
  final today = DateTime(2026, 12, 10);
  bool risk(int? limit, int spent, DateTime date, {DateTime? period}) =>
      BudgetPlanning.projectedRisk(
        limit: limit,
        spent: spent,
        month: period ?? month,
        today: date,
      );

  test('Dự báo vượt khi chưa đến 80% vẫn cần chú ý', () {
    final projected = risk(1000000, 500000, today);
    expect(projected, isTrue);
    expect(BudgetPlanning.status(1000000, 500000), BudgetStatus.within);
    expect(
      BudgetPlanning.needsReview(BudgetStatus.within, projectedRisk: projected),
      isTrue,
    );
  });
  test('Không cảnh báo dự báo trong bốn ngày đầu', () {
    expect(risk(1000000, 500000, DateTime(2026, 12, 4)), isFalse);
  });
  test('Không dự báo cho tháng khác hoặc mục chưa đặt', () {
    expect(risk(1000000, 500000, today, period: DateTime(2026, 11)), isFalse);
    expect(risk(1000000, 500000, today, period: DateTime(2027, 1)), isFalse);
    expect(risk(null, 500000, today), isFalse);
  });
  test('Đã vượt thật không cần dự báo để lọc', () {
    expect(risk(1000000, 1100000, today), isFalse);
    expect(
      BudgetPlanning.needsReview(BudgetStatus.over, projectedRisk: false),
      isTrue,
    );
  });
  test('Sắp xếp dự báo vượt trước mục bình thường nhưng sau vượt thật', () {
    final projected = BudgetPlanning.reviewRank(
      BudgetStatus.within,
      projectedRisk: true,
    );
    expect(
      projected,
      greaterThan(
        BudgetPlanning.reviewRank(BudgetStatus.over, projectedRisk: false),
      ),
    );
    expect(
      projected,
      lessThan(
        BudgetPlanning.reviewRank(BudgetStatus.within, projectedRisk: false),
      ),
    );
  });
  test('Mục bình thường không bị đánh dấu cần chú ý', () {
    expect(risk(1000000, 100000, today), isFalse);
    expect(
      BudgetPlanning.needsReview(BudgetStatus.within, projectedRisk: false),
      isFalse,
    );
  });
}
