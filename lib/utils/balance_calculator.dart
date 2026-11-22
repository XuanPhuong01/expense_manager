class BalanceCalculator {
  const BalanceCalculator._();

  static int signedAmount(String type, int amount) {
    if (type != 'income' && type != 'expense') {
      throw ArgumentError('Loại giao dịch không hợp lệ.');
    }

    if (amount <= 0 || amount > 999999999999) {
      throw ArgumentError('Số tiền không hợp lệ.');
    }

    return type == 'income' ? amount : -amount;
  }

  static int afterAdd(int balance, String type, int amount) {
    return balance + signedAmount(type, amount);
  }

  static int afterEdit({
    required int balance,
    required String oldType,
    required int oldAmount,
    required String newType,
    required int newAmount,
  }) {
    return balance -
        signedAmount(oldType, oldAmount) +
        signedAmount(newType, newAmount);
  }

  static int afterDelete(int balance, String type, int amount) {
    return balance - signedAmount(type, amount);
  }
}
