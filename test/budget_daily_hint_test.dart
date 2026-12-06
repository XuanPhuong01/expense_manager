import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:expense_manager/utils/budget_insights.dart';
import 'package:expense_manager/widgets/budget_daily_hint.dart';

void main() {
  final day = DateTime(2026, 12, 5);
  BudgetInsights calculate(
    int limit,
    int spent, {
    DateTime? today,
    DateTime? month,
  }) => BudgetInsights.calculate(
    limit: limit,
    spent: spent,
    month: month ?? day,
    today: today ?? day,
  );

  test('Muc chi ngay 05/12 dung voi du lieu kiem thu', () {
    expect(calculate(3000000, 540000).daysRemaining, 27);
    expect(calculate(3000000, 540000).dailyAllowance, 91111);
    expect(calculate(2000000, 334000).dailyAllowance, 61703);
    expect(calculate(500000, 150000).dailyAllowance, 12962);
    expect(calculate(500000, 100000).dailyAllowance, 14814);
  });
  test('Het va vuot han muc deu goi y 0, khong thay doi suggestedDaily cu', () {
    for (final spent in [500000, 600000]) {
      final result = calculate(500000, spent);
      expect(result.dailyAllowance, 0);
      expect(result.suggestedDaily, isNull);
    }
  });
  test('Khong goi y cho thang qua va thang tuong lai', () {
    for (final month in [DateTime(2026, 11), DateTime(2027, 1)]) {
      expect(calculate(500000, 100000, month: month).dailyAllowance, isNull);
    }
  });
  test('Ngay cuoi thang va thang 2 nhuan', () {
    expect(
      calculate(500000, 100000, today: DateTime(2026, 12, 31)).dailyAllowance,
      400000,
    );
    final feb = DateTime(2028, 2, 28);
    expect(calculate(1000, 999, today: feb, month: feb).daysRemaining, 2);
    expect(calculate(1000, 999, today: feb, month: feb).dailyAllowance, 0);
  });
  test('Sau khoan chi moi muc goi y giam dung, du bao khong an goi y', () {
    final before = calculate(3000000, 540000);
    final after = calculate(3000000, 640000);
    expect(before.projectedOverLimit, isTrue);
    expect(after.dailyAllowance, 87407);
    expect(after.dailyAllowance!, lessThan(before.dailyAllowance!));
  });

  Future<void> render(
    WidgetTester tester,
    BudgetInsights insights, {
    String label = 'Gợi ý chi thêm',
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BudgetDailyHint(insights: insights, label: label),
        ),
      ),
    );
  }

  testWidgets('Hien muc chi ngay ca khi du bao vuot', (tester) async {
    final insights = calculate(3000000, 540000);
    expect(insights.projectedOverLimit, isTrue);
    await render(tester, insights);
    expect(find.text('Gợi ý chi thêm: 91.111 đ/ngày'), findsOneWidget);
  });
  testWidgets('Hien goi y khi sap het han muc', (tester) async {
    await render(tester, calculate(1000000, 900000));
    expect(find.text('Gợi ý chi thêm: 3.703 đ/ngày'), findsOneWidget);
  });
  testWidgets('Hien 0 khi het han muc', (tester) async {
    await render(tester, calculate(3000000, 3000000));
    expect(find.text('Gợi ý chi thêm: 0 đ/ngày'), findsOneWidget);
  });
  testWidgets('Khong hien muc chi cua thang khac', (tester) async {
    await render(tester, calculate(500000, 100000, month: DateTime(2026, 11)));
    expect(find.textContaining('Gợi ý chi thêm'), findsNothing);
  });
  testWidgets('Xem truoc hien goi y sau khi luu', (tester) async {
    await render(
      tester,
      calculate(3000000, 640000),
      label: 'Sau khi lưu, gợi ý chi thêm',
    );
    expect(
      find.text('Sau khi lưu, gợi ý chi thêm: 87.407 đ/ngày'),
      findsOneWidget,
    );
  });
}
