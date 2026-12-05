import 'package:flutter_test/flutter_test.dart';
import 'package:expense_manager/utils/transaction_view_helpers.dart';

void main() {
  test('Expense preview subtracts amount and adds to existing spending', () {
    const p = TransactionImpact(
      balance: 7000000,
      amount: 150000,
      isExpense: true,
      spent: 100000,
      limit: 500000,
    );
    expect(p.nextBalance, 6850000);
    expect(p.nextSpending, 250000);
    expect(p.remaining, 250000);
  });
  test('Income preview does not change expense budget', () {
    const p = TransactionImpact(
      balance: 1000,
      amount: 500,
      isExpense: false,
      spent: 200,
      limit: 500,
    );
    expect(p.nextBalance, 1500);
    expect(p.remaining, isNull);
  });
  test('Overspending is shown without changing amount', () {
    const p = TransactionImpact(
      balance: 100,
      amount: 200,
      isExpense: true,
      spent: 50,
      limit: 100,
    );
    expect(p.nextBalance, -100);
    expect(p.remaining, -150);
  });
  test('Missing budget data does not imply a zero balance or limit', () {
    const p = TransactionImpact(
      balance: 1000,
      amount: 50,
      isExpense: true,
      limit: 500,
    );
    expect(p.remaining, isNull);
    expect(p.nextBalance, 950);
  });
  test(
    'History filters combine wallet, stable category ID, type and month',
    () {
      const f = HistoryFilter(
        walletId: 'vcb',
        category: 'cat_123',
        month: '2026-12',
        type: 'expense',
      );
      bool match(String wallet, String category, String type, DateTime? date) =>
          f.matches(
            wallet: wallet,
            categoryId: category,
            transactionType: type,
            date: date,
          );
      expect(match('vcb', 'cat_123', 'expense', DateTime(2026, 12, 4)), isTrue);
      expect(
        match('cash', 'cat_123', 'expense', DateTime(2026, 12, 4)),
        isFalse,
      );
      expect(
        match('vcb', 'cat_456', 'expense', DateTime(2026, 12, 4)),
        isFalse,
      );
      expect(match('vcb', 'cat_123', 'income', DateTime(2026, 12, 4)), isFalse);
      expect(match('vcb', 'cat_123', 'expense', DateTime(2027, 1, 1)), isFalse);
      expect(match('vcb', 'cat_123', 'expense', null), isFalse);
    },
  );
  test('Empty history filter preserves all transactions', () {
    const f = HistoryFilter();
    expect(
      f.matches(
        wallet: 'cash',
        categoryId: 'Lương',
        transactionType: 'income',
        date: DateTime(2026, 12, 4),
      ),
      isTrue,
    );
  });
}
