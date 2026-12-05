import 'package:flutter_test/flutter_test.dart';
import 'package:expense_manager/utils/transaction_view_helpers.dart';

void main() {
  test('Single wallet can be preselected', () {
    expect(QuickEntry.walletSelection(null, ['cash']), 'cash');
  });
  test('Multiple wallets require a choice', () {
    expect(QuickEntry.walletSelection(null, ['cash', 'bank']), isNull);
  });
  test('Requested wallet is preserved when available', () {
    expect(QuickEntry.walletSelection('bank', ['cash', 'bank']), 'bank');
  });
  test('Missing requested wallet never silently switches to another', () {
    expect(QuickEntry.walletSelection('bank', ['cash']), isNull);
    expect(QuickEntry.walletSelection(null, []), isNull);
  });
  test('Quick amounts distinguish income and expense', () {
    expect(QuickEntry.amounts('expense'), [20000, 50000, 100000]);
    expect(QuickEntry.amounts('income'), [100000, 500000, 1000000]);
  });
}
