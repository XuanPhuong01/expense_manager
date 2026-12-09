import 'package:flutter_test/flutter_test.dart';
import 'package:expense_manager/utils/receipt_batch.dart';

void main() {
  test('combined amount produces exact MoMo shortage', () {
    final rows = [
      const BatchReceiptDraft(
        id: 'a',
        walletId: 'momo',
        amount: 450000,
        category: 'Mua sắm',
      ),
      const BatchReceiptDraft(
        id: 'b',
        walletId: 'momo',
        amount: 225000,
        category: 'Ăn uống',
      ),
      const BatchReceiptDraft(
        id: 'c',
        walletId: 'momo',
        amount: 72000,
        category: 'Sức khỏe',
      ),
    ];
    final result = batchWalletShortages(batchTotalsByWallet(rows), {
      'momo': 156000,
    });
    expect(result.single.requiredAmount, 747000);
    expect(result.single.missing, 591000);
    expect(result.single.describe('MoMo'), contains('591.000'));
  });
  test('other wallet balance cannot cover selected wallet automatically', () {
    final result = batchWalletShortages(
      {'momo': 297000, 'cash': 100000},
      {'momo': 156000, 'cash': 9800000},
    );
    expect(result.single.walletId, 'momo');
    expect(result.single.missing, 141000);
  });
  test('individually affordable receipts may exceed balance together', () {
    expect(
      batchWalletShortages({'momo': 297000}, {'momo': 200000}).single.missing,
      97000,
    );
  });
  test('exact balance is sufficient', () {
    expect(batchWalletShortages({'momo': 156000}, {'momo': 156000}), isEmpty);
  });
  test('zero balance shows full shortage', () {
    expect(
      batchWalletShortages({'momo': 117000}, {'momo': 0}).single.missing,
      117000,
    );
  });
  test('multiple deficient wallets are reported separately', () {
    final result = batchWalletShortages(
      {'a': 100, 'b': 200, 'c': 300},
      {'a': 90, 'b': 10, 'c': 500},
    );
    expect(result.map((x) => x.missing), [10, 190]);
  });
  test('missing balance is left for server validation', () {
    expect(batchWalletShortages({'momo': 100}, {}), isEmpty);
  });
  test('reassigning receipt to another wallet clears shortage', () {
    expect(
      batchWalletShortages(
        {'momo': 117000, 'cash': 180000},
        {'momo': 156000, 'cash': 9800000},
      ),
      isEmpty,
    );
  });
}
