import 'package:flutter_test/flutter_test.dart';
import 'package:expense_manager/utils/receipt_batch.dart';

BatchReceiptDraft row(
  String id,
  int amount, {
  String wallet = 'cash',
  String? merchant,
  DateTime? date,
  String category = 'Ăn uống',
}) => BatchReceiptDraft(
  id: id,
  walletId: wallet,
  amount: amount,
  category: category,
  merchant: merchant,
  date: date,
);

void main() {
  test('three receipts retain their own amounts and aggregate to 377000', () {
    final rows = [
      row('a', 180000),
      row('b', 117000),
      row('c', 80000, category: 'Di chuyển'),
    ];
    expect(batchTotalsByWallet(rows), {'cash': 377000});
    expect(rows[2].category, 'Di chuyển');
  });
  test('totals are grouped by wallet', () {
    expect(
      batchTotalsByWallet([
        row('a', 180000),
        row('b', 117000, wallet: 'bank'),
        row('c', 80000),
      ]),
      {'cash': 260000, 'bank': 117000},
    );
  });
  test('zero, negative and oversize amounts rejected', () {
    for (final amount in [0, -1, batchMaxMoney + 1]) {
      expect(
        () => batchTotalsByWallet([row('a', amount)]),
        throwsArgumentError,
      );
    }
  });
  test('empty wallet or category and duplicate ID rejected', () {
    expect(
      () => batchTotalsByWallet([row('a', 1, wallet: '')]),
      throwsArgumentError,
    );
    expect(
      () => batchTotalsByWallet([row('a', 1, category: '')]),
      throwsArgumentError,
    );
    expect(
      () => batchTotalsByWallet([row('a', 1), row('a', 2)]),
      throwsArgumentError,
    );
  });
  test('notes retain old duplicate-check convention', () {
    expect(
      row('a', 10, merchant: 'Co.opmart', date: DateTime(2022, 3, 26)).note,
      'Hóa đơn: Co.opmart | Ngày hóa đơn: 26/03/2022',
    );
    expect(row('a', 10).note, 'Hóa đơn');
  });
  test('long note respects rule limit and keeps date', () {
    final note = row(
      'a',
      10,
      merchant: List.filled(300, 'A').join(),
      date: DateTime(2024, 1, 9),
    ).note;
    expect(note.length, lessThanOrEqualTo(200));
    expect(note, endsWith(' | Ngày hóa đơn: 09/01/2024'));
  });
  test('same ID existing data must match all business fields', () {
    final r = row('a', 100);
    final data = {
      'walletId': 'cash',
      'type': 'expense',
      'amount': 100,
      'category': 'Ăn uống',
      'note': 'Hóa đơn',
    };
    expect(r.matches(data), isTrue);
    expect(r.matches({...data, 'amount': 101}), isFalse);
    expect(r.matches({...data, 'walletId': 'bank'}), isFalse);
    expect(r.matches({...data, 'type': 'income'}), isFalse);
  });
  test('similar amount and merchant warn but distinct dates do not', () {
    final a = row('a', 100, merchant: 'Quán Khói', date: DateTime(2026, 12, 1));
    expect(
      batchPossibleDuplicate(
        a,
        row('b', 100, merchant: 'QUÁN KHÓI', date: DateTime(2026, 12, 1)),
      ),
      isTrue,
    );
    expect(
      batchPossibleDuplicate(
        a,
        row('b', 100, merchant: 'Quán Khói', date: DateTime(2026, 12, 2)),
      ),
      isFalse,
    );
    expect(
      batchPossibleDuplicate(a, row('b', 100, merchant: 'Other')),
      isFalse,
    );
    expect(batchPossibleDuplicate(a, row('b', 101)), isFalse);
    expect(batchPossibleDuplicate(a, row('b', 100)), isTrue);
  });
}
