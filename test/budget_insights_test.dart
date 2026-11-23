import 'package:flutter_test/flutter_test.dart';
import 'package:expense_manager/utils/budget_insights.dart';

void main() {
  group('BudgetInsights', () {
    final month = DateTime(2026, 11);

    test('Tinh so ngay con lai, tinh ca ngay hien tai', () {
      final result = BudgetInsights.calculate(
        limit: 2000000,
        spent: 1500000,
        month: month,
        today: DateTime(2026, 11, 23),
      );
      expect(result.remaining, 500000);
      expect(result.daysRemaining, 8);
      expect(result.suggestedDaily, 62500);
      expect(result.projectedOverLimit, false);
    });

    test('Canh bao khi toc do chi tieu co nguy co vuot han muc', () {
      final result = BudgetInsights.calculate(
        limit: 2000000,
        spent: 1800000,
        month: month,
        today: DateTime(2026, 11, 23),
      );
      expect(result.projectedOverLimit, true);
      expect(result.projectedSpending, greaterThan(2000000));
    });

    test('Khong dua goi y ngay cho thang da qua', () {
      final result = BudgetInsights.calculate(
        limit: 1000000,
        spent: 400000,
        month: DateTime(2026, 10),
        today: DateTime(2026, 11, 23),
      );
      expect(result.suggestedDaily, isNull);
      expect(result.daysRemaining, 0);
    });

    test('Khong dua goi y ngay cho thang tuong lai', () {
      final result = BudgetInsights.calculate(
        limit: 1000000,
        spent: 0,
        month: DateTime(2026, 12),
        today: DateTime(2026, 11, 23),
      );
      expect(result.suggestedDaily, isNull);
      expect(result.projectedSpending, isNull);
    });

    test('Da vuot han muc thi khong goi y so tien duoc chi them', () {
      final result = BudgetInsights.calculate(
        limit: 100000,
        spent: 120000,
        month: month,
        today: DateTime(2026, 11, 23),
      );
      expect(result.remaining, -20000);
      expect(result.suggestedDaily, isNull);
    });

    test('Chua du 5 ngay thi khong du bao vuot han muc', () {
      final result = BudgetInsights.calculate(
        limit: 100000,
        spent: 80000,
        month: month,
        today: DateTime(2026, 11, 2),
      );
      expect(result.projectedSpending, isNull);
      expect(result.projectedOverLimit, false);
    });

    test('Ngay cuoi thang co dung mot ngay con lai', () {
      final result = BudgetInsights.calculate(
        limit: 100000,
        spent: 75000,
        month: month,
        today: DateTime(2026, 11, 30),
      );
      expect(result.daysRemaining, 1);
      expect(result.suggestedDaily, 25000);
    });

    test('Tu choi han muc hoac so da chi khong hop le', () {
      expect(
        () => BudgetInsights.calculate(
          limit: 0,
          spent: 0,
          month: month,
          today: DateTime(2026, 11, 23),
        ),
        throwsArgumentError,
      );
      expect(
        () => BudgetInsights.calculate(
          limit: 1000,
          spent: -1,
          month: month,
          today: DateTime(2026, 11, 23),
        ),
        throwsArgumentError,
      );
    });
  });
}
