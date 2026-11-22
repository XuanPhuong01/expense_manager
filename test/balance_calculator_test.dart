import 'package:flutter_test/flutter_test.dart';
import 'package:expense_manager/utils/balance_calculator.dart';

void main() {
  group('Kiem thu tinh so du vi', () {
    test('TC01 - Them khoan thu', () {
      final result = BalanceCalculator.afterAdd(100000, 'income', 20000);

      expect(result, 120000);
    });

    test('TC02 - Them khoan chi', () {
      final result = BalanceCalculator.afterAdd(100000, 'expense', 10000);

      expect(result, 90000);
    });

    test('TC03 - Sua so tien khoan chi', () {
      final result = BalanceCalculator.afterEdit(
        balance: 90000,
        oldType: 'expense',
        oldAmount: 10000,
        newType: 'expense',
        newAmount: 15000,
      );

      expect(result, 85000);
    });

    test('TC04 - Doi khoan chi thanh khoan thu', () {
      final result = BalanceCalculator.afterEdit(
        balance: 90000,
        oldType: 'expense',
        oldAmount: 10000,
        newType: 'income',
        newAmount: 20000,
      );

      expect(result, 120000);
    });

    test('TC05 - Xoa khoan chi', () {
      final result = BalanceCalculator.afterDelete(90000, 'expense', 10000);

      expect(result, 100000);
    });

    test('TC06 - Xoa khoan thu', () {
      final result = BalanceCalculator.afterDelete(120000, 'income', 20000);

      expect(result, 100000);
    });

    test('TC07 - Tu choi loai giao dich sai', () {
      expect(
        () => BalanceCalculator.signedAmount('transfer', 10000),
        throwsArgumentError,
      );
    });

    test('TC08 - Tu choi so tien bang 0', () {
      expect(
        () => BalanceCalculator.signedAmount('expense', 0),
        throwsArgumentError,
      );
    });

    test('TC09 - Tu choi so tien vuot gioi han', () {
      expect(
        () => BalanceCalculator.signedAmount('income', 1000000000000),
        throwsArgumentError,
      );
    });
  });
}
