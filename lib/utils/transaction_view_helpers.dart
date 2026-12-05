/// Pure calculations shared by the preview and its tests.
class TransactionImpact {
  const TransactionImpact({
    required this.balance,
    required this.amount,
    required this.isExpense,
    this.spent,
    this.limit,
  });
  final int balance;
  final int amount;
  final bool isExpense;
  final int? spent;
  final int? limit;
  int get nextBalance => balance + (isExpense ? -amount : amount);
  int? get nextSpending => isExpense && spent != null ? spent! + amount : null;
  int? get remaining =>
      limit == null || nextSpending == null ? null : limit! - nextSpending!;
}

class HistoryFilter {
  const HistoryFilter({
    this.walletId = '',
    this.category = '',
    this.month = '',
    this.day = '',
    this.type = 'all',
  });
  final String walletId;
  final String category;
  final String month;
  final String day;
  final String type;
  static String monthKey(DateTime date) =>
      '${date.year}-${date.month.toString().padLeft(2, '0')}';
  static String dayKey(DateTime date) =>
      '${monthKey(date)}-${date.day.toString().padLeft(2, '0')}';
  bool matches({
    required String wallet,
    required String categoryId,
    required String transactionType,
    required DateTime? date,
  }) =>
      (walletId.isEmpty || walletId == wallet) &&
      (category.isEmpty || category == categoryId) &&
      (month.isEmpty || (date != null && monthKey(date) == month)) &&
      (day.isEmpty || (date != null && dayKey(date) == day)) &&
      (type == 'all' || transactionType == type);
}

/// A new entry never copies a previous amount, note or receipt metadata.
class QuickEntry {
  static List<int> amounts(String type) => type == 'income'
      ? const [100000, 500000, 1000000]
      : const [20000, 50000, 100000];

  static String? walletSelection(String? requested, List<String> available) {
    if (requested != null) {
      return available.contains(requested) ? requested : null;
    }
    return available.length == 1 ? available.single : null;
  }

  static String iconKey(String category) => switch (category) {
    'Ăn uống' => 'food',
    'Học tập' => 'school',
    'Lương' => 'work',
    'Được tặng' || 'Thưởng' => 'gift',
    _ => 'other',
  };
}

/// Form validation uses the same upper limit as Firestore Security Rules.
class EntryInput {
  static const maxAmount = 999999999999;
  static bool validAmount(int? amount) =>
      amount != null && amount > 0 && amount <= maxAmount;
  static bool hasDraft({
    required String amount,
    required String note,
    required bool fromReceipt,
  }) => amount.trim().isNotEmpty || note.trim().isNotEmpty || fromReceipt;
  static String preferredType(
    String filter, {
    required bool incomeCategory,
    required bool expenseCategory,
  }) {
    if (filter == 'income' || filter == 'expense') {
      return filter;
    }
    return incomeCategory && !expenseCategory ? 'income' : 'expense';
  }
}
