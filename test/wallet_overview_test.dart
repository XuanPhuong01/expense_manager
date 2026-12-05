import 'package:flutter_test/flutter_test.dart';
import 'package:expense_manager/utils/wallet_overview.dart';

void main() {
  test(
    'Savings is included once in total and excluded from everyday wallets',
    () {
      final result = WalletOverview.totals([
        (type: 'bank', balance: 5000000),
        (type: 'savings', balance: 2000000),
        (type: 'ewallet', balance: 500000),
      ]);
      expect(result.total, 7500000);
      expect(result.savings, 2000000);
      expect(result.everyday, 5500000);
    },
  );
  test('Empty wallet list totals zero', () {
    expect(WalletOverview.totals([]), (total: 0, savings: 0, everyday: 0));
  });
  test('Negative balances remain signed', () {
    expect(
      WalletOverview.totals([
        (type: 'cash', balance: -500),
        (type: 'savings', balance: 1000),
      ]).everyday,
      -500,
    );
  });
  test('Changing type changes split but never total', () {
    expect(
      WalletOverview.totals([(type: 'bank', balance: 100)]).total,
      WalletOverview.totals([(type: 'savings', balance: 100)]).total,
    );
  });
  test('All supported types have readable labels', () {
    expect(WalletOverview.labels.keys.toSet(), {
      'cash',
      'bank',
      'savings',
      'ewallet',
    });
    expect(WalletOverview.label('unknown'), 'Loại ví khác');
  });
}
