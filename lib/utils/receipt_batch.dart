import 'transaction_dates.dart';
import 'receipt_details.dart';

const batchReceiptLimit = 10;
const batchMaxMoney = 999999999999;

/// Each receipt retains its own category, wallet and stable document ID.
class BatchReceiptDraft {
  const BatchReceiptDraft({
    required this.id,
    required this.walletId,
    required this.amount,
    required this.category,
    this.merchant,
    this.date,
    this.occurredAt,
  });
  final String id, walletId, category;
  final int amount;
  final String? merchant;
  final DateTime? date;
  final DateTime? occurredAt;

  String get note {
    final suffix = date == null
        ? ''
        : ' | Ngày hóa đơn: ${formatReceiptDate(date!)}';
    final name = (merchant ?? '').trim();
    final prefix = name.isEmpty ? 'Hóa đơn' : 'Hóa đơn: $name';
    final max = 200 - suffix.length;
    // Count UTF-16 code units conservatively; avoid cutting a surrogate pair.
    var safe = prefix.length > max ? prefix.substring(0, max) : prefix;
    if (safe.isNotEmpty &&
        safe.codeUnitAt(safe.length - 1) >= 0xD800 &&
        safe.codeUnitAt(safe.length - 1) <= 0xDBFF) {
      safe = safe.substring(0, safe.length - 1);
    }
    return '$safe$suffix';
  }

  bool get valid =>
      id.isNotEmpty &&
      walletId.isNotEmpty &&
      amount > 0 &&
      amount <= batchMaxMoney &&
      category.trim().isNotEmpty &&
      category.length <= 40;

  bool matches(Map<String, dynamic> data) =>
      data['walletId'] == walletId &&
      data['type'] == 'expense' &&
      data['amount'] == amount &&
      data['category'] == category &&
      data['note'] == note &&
      transactionDateMatches(data['occurredAt'], occurredAt) &&
      transactionDateMatches(data['receiptDate'], date);
}

Map<String, int> batchTotalsByWallet(Iterable<BatchReceiptDraft> rows) {
  final totals = <String, int>{};
  final ids = <String>{};
  for (final row in rows) {
    if (!row.valid || !ids.add(row.id)) {
      throw ArgumentError('Dữ liệu hóa đơn không hợp lệ hoặc trùng mã.');
    }
    totals.update(
      row.walletId,
      (value) => value + row.amount,
      ifAbsent: () => row.amount,
    );
  }
  return totals;
}

bool batchPossibleDuplicate(BatchReceiptDraft a, BatchReceiptDraft b) {
  if (a.amount != b.amount) {
    return false;
  }
  final am = ReceiptDetailsParser.normalize(a.merchant ?? '');
  final bm = ReceiptDetailsParser.normalize(b.merchant ?? '');
  if (am.isNotEmpty && bm.isNotEmpty && am != bm) {
    return false;
  }
  if (a.date != null &&
      b.date != null &&
      formatReceiptDate(a.date!) != formatReceiptDate(b.date!)) {
    return false;
  }
  return true;
}

/// A shortage is evaluated per wallet, never against the combined balance.
class BatchWalletShortage {
  const BatchWalletShortage(this.walletId, this.balance, this.requiredAmount);
  final String walletId;
  final int balance, requiredAmount;
  int get missing => requiredAmount - balance;

  String describe(String name) =>
      '$name: cần ${formatReceiptMoney(requiredAmount)} đ, '
      'hiện có ${formatReceiptMoney(balance)} đ, thiếu ${formatReceiptMoney(missing)} đ.';
}

/// Unknown balances are not treated as zero; server preflight handles them.
List<BatchWalletShortage> batchWalletShortages(
  Map<String, int> totals,
  Map<String, int> balances,
) {
  final result = <BatchWalletShortage>[];
  for (final entry in totals.entries) {
    final balance = balances[entry.key];
    if (balance != null && entry.value > 0 && balance < entry.value) {
      result.add(BatchWalletShortage(entry.key, balance, entry.value));
    }
  }
  return result;
}
