import 'package:flutter_test/flutter_test.dart';
import 'package:expense_manager/utils/wallet_operation_math.dart';

void main() {
  test('reversal id is stable and unique for each original', () {
    expect(WalletOperationMath.reversalId('transfer1'), 'undo_transfer1');
    expect(
      WalletOperationMath.reversalId('transfer2'),
      isNot('undo_transfer1'),
    );
  });
  test('reversal of a reversal and invalid ids are rejected', () {
    for (final id in [
      '',
      'undo_transfer1',
      'a/b',
      List.filled(124, 'x').join(),
    ]) {
      expect(() => WalletOperationMath.reversalId(id), throwsArgumentError);
    }
  });
  test('latest matching active wallet is eligible', () {
    expect(
      () => WalletOperationMath.requireLatest(
        originalId: 'op',
        latestId: 'op',
        current: 300,
        expected: 300,
        archived: false,
      ),
      returnsNormally,
    );
  });
  test('changed operation id or balance prevents reversal', () {
    expect(
      () => WalletOperationMath.requireLatest(
        originalId: 'op',
        latestId: 'other',
        current: 300,
        expected: 300,
        archived: false,
      ),
      throwsStateError,
    );
    expect(
      () => WalletOperationMath.requireLatest(
        originalId: 'op',
        latestId: 'op',
        current: 250,
        expected: 300,
        archived: false,
      ),
      throwsStateError,
    );
  });
  test('archived wallet prevents reversal', () {
    expect(
      () => WalletOperationMath.requireLatest(
        originalId: 'op',
        latestId: 'op',
        current: 0,
        expected: 0,
        archived: true,
      ),
      throwsStateError,
    );
  });
  test('opposite transfer restores both wallets and total', () {
    final first = WalletOperationMath.transfer(
      source: 9800000,
      destination: 1000000,
      amount: 100000,
    );
    final reverse = WalletOperationMath.transfer(
      source: first.destination,
      destination: first.source,
      amount: 100000,
    );
    expect(reverse.source, 1000000);
    expect(reverse.destination, 9800000);
  });
  test('opposite adjustment restores prior balance', () {
    expect(
      WalletOperationMath.adjustment(current: 1200000, actual: 1000000),
      -200000,
    );
    expect(
      WalletOperationMath.adjustment(current: 1000000, actual: 1200000),
      200000,
    );
  });
}
