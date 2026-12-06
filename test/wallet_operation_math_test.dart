import 'package:flutter_test/flutter_test.dart';
import 'package:expense_manager/utils/wallet_operation_math.dart';

void main() {
  test('transfer preserves the total across both wallets', () {
    final r = WalletOperationMath.transfer(
      source: 5976000,
      destination: 0,
      amount: 1000000,
    );
    expect(r.source, 4976000);
    expect(r.destination, 1000000);
    expect(r.source + r.destination, 5976000);
  });
  test('transfer can use exactly the remaining source balance', () {
    final r = WalletOperationMath.transfer(
      source: 100,
      destination: 20,
      amount: 100,
    );
    expect(r.source, 0);
    expect(r.destination, 120);
  });
  test('transfer rejects insufficient funds', () {
    expect(
      () =>
          WalletOperationMath.transfer(source: 10, destination: 0, amount: 11),
      throwsStateError,
    );
  });
  test('transfer rejects zero and negative amounts', () {
    for (final n in [0, -1]) {
      expect(
        () =>
            WalletOperationMath.transfer(source: 10, destination: 0, amount: n),
        throwsArgumentError,
      );
    }
  });
  test('transfer rejects amounts exceeding limit', () {
    expect(
      () => WalletOperationMath.transfer(
        source: 1000000000000,
        destination: 0,
        amount: 1000000000000,
      ),
      throwsArgumentError,
    );
  });
  test('transfer rejects destination overflow', () {
    expect(
      () => WalletOperationMath.transfer(
        source: 10,
        destination: WalletOperationMath.maxAmount,
        amount: 1,
      ),
      throwsStateError,
    );
  });
  test('adjustment returns signed difference', () {
    expect(
      WalletOperationMath.adjustment(current: 10908853, actual: 11000000),
      91147,
    );
    expect(WalletOperationMath.adjustment(current: 100, actual: 0), -100);
  });
  test('adjustment rejects unchanged balance', () {
    expect(
      () => WalletOperationMath.adjustment(current: 10, actual: 10),
      throwsStateError,
    );
  });
  test('adjustment rejects invalid target balance', () {
    for (final n in [-1, 1000000000000]) {
      expect(
        () => WalletOperationMath.adjustment(current: 0, actual: n),
        throwsArgumentError,
      );
    }
  });
  test('archive only when balance is exactly zero', () {
    expect(WalletOperationMath.canArchive(0), isTrue);
    expect(WalletOperationMath.canArchive(1), isFalse);
    expect(WalletOperationMath.canArchive(-1), isFalse);
  });
}
