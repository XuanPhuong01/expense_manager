import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:expense_manager/models/transaction_model.dart';
import 'package:expense_manager/utils/transaction_dates.dart';
import 'package:expense_manager/utils/receipt_batch.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final created = Timestamp.fromDate(DateTime(2026, 12, 9, 15));
  final occurred = Timestamp.fromDate(DateTime(2026, 11, 30));
  final receipt = Timestamp.fromDate(DateTime(2025, 1, 1));
  test('legacy uses created time', () {
    expect(
      transactionEffectiveDate({'createdAt': created}),
      DateTime(2026, 12, 9, 15),
    );
  });
  test('receipt date does not replace accounting date', () {
    expect(
      transactionEffectiveDate({
        'createdAt': created,
        'occurredAt': occurred,
        'receiptDate': receipt,
      }),
      DateTime(2026, 11, 30),
    );
  });
  test('backdated transaction belongs only to its accounting month', () {
    final data = {'createdAt': created, 'occurredAt': occurred};
    expect(
      transactionInPeriod(data, DateTime(2026, 11), DateTime(2026, 12)),
      isTrue,
    );
    expect(
      transactionInPeriod(data, DateTime(2026, 12), DateTime(2027, 1)),
      isFalse,
    );
  });
  test('year boundary is exclusive at end', () {
    final data = {
      'createdAt': created,
      'occurredAt': Timestamp.fromDate(DateTime(2025, 12, 31)),
    };
    expect(transactionInPeriod(data, DateTime(2025), DateTime(2026)), isTrue);
    expect(transactionInPeriod(data, DateTime(2026), DateTime(2027)), isFalse);
  });
  test('future date rejected and same day normalized', () {
    expect(
      () => transactionDayTimestamp(
        DateTime(2026, 12, 10),
        now: DateTime(2026, 12, 9),
      ),
      throwsArgumentError,
    );
    expect(
      transactionDayTimestamp(
        DateTime(2026, 12, 9, 23),
        now: DateTime(2026, 12, 9, 1),
      ).toDate(),
      DateTime(2026, 12, 9),
    );
  });
  test('model constructors preserve existing stats tests', () {
    final item = MoneyTransaction(
      id: 'x',
      walletId: 'w',
      type: 'expense',
      amount: 10,
      category: 'Khác',
      note: '',
      createdAt: DateTime(2026, 12, 9),
    );
    expect(item.effectiveDate, item.createdAt);
  });
  test('batch retry must match both structured dates', () {
    final row = BatchReceiptDraft(
      id: 'x',
      walletId: 'w',
      amount: 10,
      category: 'Khác',
      date: DateTime(2025, 1, 1),
      occurredAt: DateTime(2026, 11, 30),
    );
    final data = {
      'walletId': 'w',
      'type': 'expense',
      'amount': 10,
      'category': 'Khác',
      'note': row.note,
      'receiptDate': receipt,
      'occurredAt': occurred,
    };
    expect(row.matches(data), isTrue);
    expect(row.matches({...data, 'occurredAt': created}), isFalse);
    expect(row.matches({...data, 'receiptDate': created}), isFalse);
  });
}
