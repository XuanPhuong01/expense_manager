import 'package:expense_manager/models/transaction_model.dart';
import 'package:expense_manager/screens/statistics_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

MoneyTransaction item(DateTime? date, String type, int amount) =>
    MoneyTransaction(
      id: '${date}_${type}_$amount',
      walletId: 'test-wallet',
      type: type,
      amount: amount,
      category: 'Khác',
      note: '',
      createdAt: date,
    );

void main() {
  final month = DateTime(2026, 11);
  final data = [
    item(DateTime(2026, 11, 13), 'income', 200000),
    item(DateTime(2026, 11, 13), 'expense', 50000),
    item(DateTime(2026, 11, 18), 'expense', 225000),
    item(DateTime(2026, 11, 21), 'expense', 10000),
    item(DateTime(2026, 11, 29), 'expense', 416147),
    item(DateTime(2026, 11, 29), 'income', 5000000),
  ];

  test('November weekly totals and inclusive ranges', () {
    final buckets = buildCashFlowBuckets(data, month, CashFlowPeriod.week);
    expect(buckets.map((b) => b.income), [0, 200000, 0, 0, 5000000]);
    expect(buckets.map((b) => b.expense), [0, 50000, 235000, 0, 416147]);
    expect(buckets.last.start.day, 29);
    expect(buckets.last.end.day, 30);
  });

  test('Daily, weekly and monthly totals agree', () {
    for (final period in CashFlowPeriod.values) {
      final buckets = buildCashFlowBuckets(data, month, period);
      expect(buckets.fold<int>(0, (total, b) => total + b.income), 5200000);
      expect(buckets.fold<int>(0, (total, b) => total + b.expense), 701147);
      expect(buckets.fold<int>(0, (total, b) => total + b.difference), 4498853);
    }
  });

  test('Daily mode has each calendar day, including empty days', () {
    final buckets = buildCashFlowBuckets(data, month, CashFlowPeriod.day);
    expect(buckets.length, 30);
    expect(buckets.first.income, 0);
    expect(buckets.first.expense, 0);
    expect(buckets[28].income, 5000000);
    expect(buckets[28].expense, 416147);
  });

  test('February and leap year boundaries', () {
    expect(
      buildCashFlowBuckets([], DateTime(2026, 2), CashFlowPeriod.week).length,
      4,
    );
    final leap = buildCashFlowBuckets(
      [],
      DateTime(2024, 2),
      CashFlowPeriod.week,
    );
    expect(leap.length, 5);
    expect(leap.last.start.day, 29);
    expect(leap.last.end.day, 29);
    final december = buildCashFlowBuckets(
      [],
      DateTime(2026, 12),
      CashFlowPeriod.day,
    );
    expect(december.length, 31);
  });

  test('Ignore invalid amounts, types, dates and other months', () {
    final buckets = buildCashFlowBuckets(
      [
        ...data,
        item(null, 'income', 9000),
        item(DateTime(2026, 10, 31), 'expense', 999),
        item(DateTime(2026, 12, 1), 'income', 999),
        item(DateTime(2026, 11, 30), 'income', -50),
        item(DateTime(2026, 11, 30), 'unknown', 900),
      ],
      month,
      CashFlowPeriod.month,
    );
    expect(buckets.single.income, 5200000);
    expect(buckets.single.expense, 701147);
  });

  test('Axis has positive step, at most five intervals and covers peak', () {
    for (final peak in [0, 1, 9, 99, 416147, 5000000, 999999999999]) {
      final scale = CashFlowScale.forPeak(peak);
      expect(scale.step, greaterThan(0));
      expect(scale.intervals, inInclusiveRange(1, 5));
      expect(scale.top, greaterThanOrEqualTo(peak));
    }
    expect(CashFlowScale.forPeak(5000000).step, 1000000);
  });

  testWidgets('Weekly chart zero bars and tap to show exact totals', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: CashFlowCard(items: data, month: month),
          ),
        ),
      ),
    );
    expect(
      tester.getSize(find.byKey(const ValueKey('cash-flow-income-0'))).height,
      0,
    );
    expect(
      tester.getSize(find.byKey(const ValueKey('cash-flow-expense-0'))).height,
      0,
    );
    await tester.ensureVisible(find.text('T5\n29–30'));
    await tester.tap(find.text('T5\n29–30'));
    await tester.pumpAndSettle();
    expect(find.text('Chi tiết dòng tiền'), findsOneWidget);
    expect(find.text('5.000.000 ₫'), findsOneWidget);
    expect(find.text('416.147 ₫'), findsOneWidget);
    expect(find.text('4.583.853 ₫'), findsOneWidget);
  });

  testWidgets('Switch chart mode and show exact monthly totals', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: CashFlowCard(items: data, month: month),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Tháng'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('11/2026'));
    await tester.tap(find.text('11/2026'));
    await tester.pumpAndSettle();
    expect(find.text('5.200.000 ₫'), findsOneWidget);
    expect(find.text('701.147 ₫'), findsOneWidget);
    expect(find.text('4.498.853 ₫'), findsOneWidget);
  });
  test('Bucket details include last day and exclude next month', () {
    final last = buildCashFlowBuckets(data, month, CashFlowPeriod.week).last;
    final details = transactionsForBucket([
      ...data,
      item(DateTime(2026, 11, 30, 23, 59), 'expense', 123),
      item(DateTime(2026, 12, 1), 'income', 999),
      item(DateTime(2026, 11, 30), 'income', -1),
      item(null, 'income', 1),
    ], last);
    expect(details.length, 3);
    expect(details.first.amount, 123);
    expect(
      details
          .where((t) => t.isExpense)
          .fold<int>(0, (total, t) => total + t.amount),
      416270,
    );
  });

  testWidgets('Expense-only filter hides income and rescales columns', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: CashFlowCard(items: data, month: month),
          ),
        ),
      ),
    );
    final key = find.byKey(const ValueKey('cash-flow-expense-4'));
    final previousHeight = tester.getSize(key).height;
    await tester.tap(find.byKey(const ValueKey('cash-flow-toggle-income')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('cash-flow-income-4')), findsNothing);
    expect(tester.getSize(key).height, greaterThan(previousHeight));
    expect(
      tester.getSize(find.byKey(const ValueKey('cash-flow-expense-0'))).height,
      0,
    );
    await tester.tap(find.byKey(const ValueKey('cash-flow-toggle-income')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('cash-flow-income-4')), findsOneWidget);
    final expenseToggle = find.byKey(
      const ValueKey('cash-flow-toggle-expense'),
    );
    final incomeToggle = find.byKey(const ValueKey('cash-flow-toggle-income'));
    await tester.tap(expenseToggle);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('cash-flow-expense-4')), findsNothing);
    expect(tester.widget<FilterChip>(incomeToggle).onSelected, isNull);
    await tester.tap(expenseToggle);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('cash-flow-expense-4')), findsOneWidget);
  });

  testWidgets('Open exact transactions and display wallet name', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: CashFlowCard(
              items: data,
              month: month,
              walletNames: const {'test-wallet': 'Ví kiểm thử'},
            ),
          ),
        ),
      ),
    );
    await tester.ensureVisible(find.text('T5\n29–30'));
    await tester.tap(find.text('T5\n29–30'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Xem 2 giao dịch'));
    await tester.pumpAndSettle();
    expect(find.text('+5.000.000 ₫'), findsOneWidget);
    expect(find.text('−416.147 ₫'), findsOneWidget);
    expect(find.textContaining('Ví kiểm thử'), findsNWidgets(2));
  });

  test(
    'Spending review ranks expenses and calculates peak day and average',
    () {
      final review = SpendingReview.fromTransactions(data, month);
      expect(review.expenseCount, 4);
      expect(review.activeDays, 4);
      expect(review.peakDay, DateTime(2026, 11, 29));
      expect(review.peakAmount, 416147);
      expect(review.averageOnSpendingDays, 175287);
      expect(review.expenses.map((t) => t.amount), [
        416147,
        225000,
        50000,
        10000,
      ]);
    },
  );
  test('Spending review groups same day and breaks ties by earlier day', () {
    final review = SpendingReview.fromTransactions([
      item(DateTime(2026, 11, 2, 8), 'expense', 60),
      item(DateTime(2026, 11, 2, 9), 'expense', 40),
      item(DateTime(2026, 11, 3), 'expense', 100),
      item(DateTime(2026, 11, 3), 'income', 999),
      item(DateTime(2026, 12, 1), 'expense', 999),
      item(DateTime(2026, 11, 4), 'expense', -1),
      item(null, 'expense', 999),
    ], month);
    expect(review.expenseCount, 3);
    expect(review.activeDays, 2);
    expect(review.peakDay, DateTime(2026, 11, 2));
    expect(review.peakAmount, 100);
    expect(review.averageOnSpendingDays, 100);
  });
  test('Empty spending review has no peak and no division by zero', () {
    final review = SpendingReview.fromTransactions([], month);
    expect(review.peakDay, isNull);
    expect(review.peakAmount, 0);
    expect(review.activeDays, 0);
    expect(review.averageOnSpendingDays, 0);
  });
  test('Current month comparison excludes today and uses equal lengths', () {
    final range = MonthComparisonWindow.forMonth(
      month,
      DateTime(2026, 11, 29, 16),
    )!;
    expect(range.days, 28);
    expect(range.currentStart, DateTime(2026, 11, 1));
    expect(range.currentEnd, DateTime(2026, 11, 29));
    expect(range.previousStart, DateTime(2026, 10, 1));
    expect(range.previousEnd, DateTime(2026, 10, 29));
  });
  test(
    'Historical comparison caps length to shorter month including leap year',
    () {
      final range = MonthComparisonWindow.forMonth(
        DateTime(2024, 3),
        DateTime(2024, 4, 1),
      )!;
      expect(range.days, 29);
      expect(range.currentEnd, DateTime(2024, 3, 30));
      expect(range.previousEnd, DateTime(2024, 3, 1));
    },
  );
  test('Comparison handles January across year boundary', () {
    final range = MonthComparisonWindow.forMonth(
      DateTime(2027, 1),
      DateTime(2027, 2, 1),
    )!;
    expect(range.days, 31);
    expect(range.previousStart, DateTime(2026, 12, 1));
    expect(range.previousEnd, DateTime(2027, 1, 1));
  });
  test('No comparison on first day or future month', () {
    expect(
      MonthComparisonWindow.forMonth(month, DateTime(2026, 11, 1)),
      isNull,
    );
    expect(
      MonthComparisonWindow.forMonth(
        DateTime(2026, 12),
        DateTime(2026, 11, 29),
      ),
      isNull,
    );
  });
  test('Comparison percentage handles zero and signed differences', () {
    expect(comparisonPercent(100, 0), isNull);
    expect(comparisonPercent(0, 0), isNull);
    expect(comparisonPercent(150, 100), 50);
    expect(comparisonPercent(75, 100), -25);
    expect(comparisonPercent(0, 100), -100);
  });

  testWidgets('Daily view opens near latest recorded day', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: CashFlowCard(items: data, month: month),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Ngày'));
    await tester.pumpAndSettle();
    expect(find.text('29').hitTestable(), findsOneWidget);
    await tester.tap(find.text('29'));
    await tester.pumpAndSettle();
    expect(find.text('Chi tiết dòng tiền'), findsOneWidget);
    expect(find.text('5.000.000 ₫'), findsOneWidget);
  });

  testWidgets('Empty month keeps controls and shows empty state', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: CashFlowCard(items: const [], month: month),
          ),
        ),
      ),
    );
    expect(
      find.text('Chưa có dữ liệu cho loại dòng tiền đang chọn.'),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('cash-flow-income-0')), findsNothing);
    await tester.tap(find.text('Ngày'));
    await tester.pumpAndSettle();
    expect(
      find.text('Chưa có dữ liệu cho loại dòng tiền đang chọn.'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
}
