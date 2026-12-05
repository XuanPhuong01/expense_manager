import 'package:flutter_test/flutter_test.dart';
import 'package:expense_manager/utils/transaction_view_helpers.dart';

void main() {
  test('Amount range matches Firestore rules', () {
    expect(EntryInput.validAmount(null), isFalse);
    expect(EntryInput.validAmount(0), isFalse);
    expect(EntryInput.validAmount(-1), isFalse);
    expect(EntryInput.validAmount(1), isTrue);
    expect(EntryInput.validAmount(999999999999), isTrue);
    expect(EntryInput.validAmount(1000000000000), isFalse);
  });
  test('An empty entry is not a draft', () {
    expect(
      EntryInput.hasDraft(amount: '', note: ' ', fromReceipt: false),
      isFalse,
    );
  });
  test('Amount, note or receipt metadata protects an unfinished entry', () {
    expect(
      EntryInput.hasDraft(amount: '50.000', note: '', fromReceipt: false),
      isTrue,
    );
    expect(
      EntryInput.hasDraft(amount: '', note: 'An sang', fromReceipt: false),
      isTrue,
    );
    expect(
      EntryInput.hasDraft(amount: '', note: '', fromReceipt: true),
      isTrue,
    );
  });
  test(
    'Selected income category sets type when no explicit type is filtered',
    () {
      expect(
        EntryInput.preferredType(
          'all',
          incomeCategory: true,
          expenseCategory: false,
        ),
        'income',
      );
      expect(
        EntryInput.preferredType(
          'all',
          incomeCategory: false,
          expenseCategory: true,
        ),
        'expense',
      );
    },
  );
  test('Explicit type wins when category conflicts or is unavailable', () {
    expect(
      EntryInput.preferredType(
        'expense',
        incomeCategory: true,
        expenseCategory: false,
      ),
      'expense',
    );
    expect(
      EntryInput.preferredType(
        'income',
        incomeCategory: false,
        expenseCategory: true,
      ),
      'income',
    );
    expect(
      EntryInput.preferredType(
        'all',
        incomeCategory: false,
        expenseCategory: false,
      ),
      'expense',
    );
  });
  test('Day filter keeps local calendar day and other filters', () {
    final filter = HistoryFilter(
      day: HistoryFilter.dayKey(DateTime(2026, 12, 4)),
      walletId: 'bank',
    );
    bool match(String wallet, DateTime? date) => filter.matches(
      wallet: wallet,
      categoryId: 'Ăn uống',
      transactionType: 'expense',
      date: date,
    );
    expect(match('bank', DateTime(2026, 12, 4, 23, 59)), isTrue);
    expect(match('bank', DateTime(2026, 12, 5)), isFalse);
    expect(match('cash', DateTime(2026, 12, 4)), isFalse);
    expect(match('bank', null), isFalse);
  });
}
