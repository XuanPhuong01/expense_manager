import 'package:flutter_test/flutter_test.dart';

import 'package:expense_manager/models/transaction_model.dart';
import 'package:expense_manager/screens/statistics_screen.dart';

MoneyTransaction entry(
  String id,
  DateTime? created, {
  DateTime? recorded,
  String wallet = 'cash',
  int amount = 100,
  String type = 'expense',
  DateTime? receipt,
}) => MoneyTransaction(
  id: id,
  walletId: wallet,
  type: type,
  amount: amount,
  category: 'Test',
  note: '',
  createdAt: created,
  occurredAt: recorded,
  receiptDate: receipt,
);

void main() {
  test('same period excludes today while full mode includes today', () {
    final now = DateTime(2026, 12, 10, 16);
    final same = MonthComparisonWindow.forMonth(now, now)!;
    final full = FullMonthComparisonWindow.forMonth(now, now)!;
    expect(same.days, 9);
    expect(same.currentEnd, DateTime(2026, 12, 10));
    expect(same.previousEnd, DateTime(2026, 11, 10));
    expect(full.currentEnd, DateTime(2026, 12, 11));
    expect(full.previousEnd, DateTime(2026, 12, 1));
    expect(full.previousStart, DateTime(2026, 11, 1));
    expect(full.isCurrentMonth, isTrue);
  });
  test('first day has full mode but no completed same-period day', () {
    final now = DateTime(2026, 12, 1);
    expect(MonthComparisonWindow.forMonth(now, now), isNull);
    expect(
      FullMonthComparisonWindow.forMonth(now, now)!.currentEnd,
      DateTime(2026, 12, 2),
    );
  });
  test('historical month includes all days and leap-year previous month', () {
    final full = FullMonthComparisonWindow.forMonth(
      DateTime(2024, 3),
      DateTime(2024, 4, 10),
    )!;
    expect(full.currentEnd, DateTime(2024, 4, 1));
    expect(full.previousStart, DateTime(2024, 2, 1));
    expect(full.previousEnd, DateTime(2024, 3, 1));
    expect(full.isCurrentMonth, isFalse);
    expect(
      MonthComparisonWindow.forMonth(
        DateTime(2024, 3),
        DateTime(2024, 4, 10),
      )!.days,
      29,
    );
  });
  test('non-leap February and January rollover', () {
    final feb = FullMonthComparisonWindow.forMonth(
      DateTime(2025, 2),
      DateTime(2025, 4),
    )!;
    expect(feb.currentEnd, DateTime(2025, 3, 1));
    final jan = FullMonthComparisonWindow.forMonth(
      DateTime(2026, 1),
      DateTime(2026, 1, 15),
    )!;
    expect(jan.previousStart, DateTime(2025, 12, 1));
    expect(jan.previousEnd, DateTime(2026, 1, 1));
  });
  test('future month is not comparable', () {
    expect(
      FullMonthComparisonWindow.forMonth(
        DateTime(2027, 1),
        DateTime(2026, 12, 10),
      ),
      isNull,
    );
  });
  test('recorded date wins over creation and receipt dates', () {
    final tx = entry(
      'backdated',
      DateTime(2026, 12, 10),
      recorded: DateTime(2026, 11, 30),
      receipt: DateTime(2014, 1, 19),
    );
    expect(
      comparisonTransactionsInPeriod(
        [tx],
        null,
        DateTime(2026, 11),
        DateTime(2026, 12),
      ),
      [tx],
    );
    expect(
      comparisonTransactionsInPeriod(
        [tx],
        null,
        DateTime(2026, 12),
        DateTime(2027, 1),
      ),
      isEmpty,
    );
  });
  test('legacy fallback and inclusive start / exclusive end', () {
    final a = entry('start', DateTime(2026, 12, 1));
    final b = entry('today', DateTime(2026, 12, 10, 20));
    final c = entry('end', DateTime(2026, 12, 11));
    final d = entry('no-date', null);
    expect(
      comparisonTransactionsInPeriod(
        [a, b, c, d],
        null,
        DateTime(2026, 12),
        DateTime(2026, 12, 11),
      ),
      [a, b],
    );
  });
  test('wallet scope and invalid transaction exclusion', () {
    final date = DateTime(2026, 12, 2);
    final a = entry('cash', date, amount: 500);
    final b = entry('bank', date, wallet: 'bank', amount: 250, type: 'income');
    final c = entry('bad', date, amount: 0);
    final d = entry('transfer', date, type: 'transfer');
    final items = [a, b, c, d];
    expect(
      comparisonTransactionsInPeriod(
        items,
        'cash',
        DateTime(2026, 12),
        DateTime(2027, 1),
      ),
      [a],
    );
    expect(
      comparisonTransactionsInPeriod(
        items,
        null,
        DateTime(2026, 12),
        DateTime(2027, 1),
      ),
      [a, b],
    );
  });
  test('percentage handles zero baseline, increases and decreases', () {
    expect(comparisonPercent(100, 0), isNull);
    expect(comparisonPercent(0, 0), isNull);
    expect(comparisonPercent(0, 100), -100);
    expect(comparisonPercent(150, 100), 50);
    expect(comparisonPercent(50, 100), -50);
  });
  test('switching period reproduces sample expense totals', () {
    final now = DateTime(2026, 12, 10, 16);
    final same = MonthComparisonWindow.forMonth(now, now)!;
    final full = FullMonthComparisonWindow.forMonth(now, now)!;
    final items = [
      entry('early', DateTime(2026, 12, 9), amount: 5668000),
      entry('today', now, amount: 3278347),
      entry('nov', DateTime(2026, 11, 18), amount: 701147),
      entry('backdated', now, recorded: DateTime(2026, 11, 30), amount: 100000),
    ];
    int total(DateTime a, DateTime b) => comparisonTransactionsInPeriod(
      items,
      null,
      a,
      b,
    ).fold(0, (sum, t) => sum + t.amount);
    expect(total(same.currentStart, same.currentEnd), 5668000);
    expect(total(same.previousStart, same.previousEnd), 0);
    expect(total(full.currentStart, full.currentEnd), 8946347);
    expect(total(full.previousStart, full.previousEnd), 801147);
  });
}
