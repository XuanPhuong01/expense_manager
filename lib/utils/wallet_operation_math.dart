/// Calculations for internal wallet operations, independent of Firebase.
class WalletOperationMath {
  static const maxAmount = 999999999999;

  static ({int source, int destination}) transfer({
    required int source,
    required int destination,
    required int amount,
  }) {
    if (amount <= 0 || amount > maxAmount) {
      throw ArgumentError('Số tiền chuyển không hợp lệ.');
    }
    if (source < amount) throw StateError('Ví nguồn không đủ số dư.');
    if (destination + amount > maxAmount) {
      throw StateError('Số dư ví nhận vượt giới hạn.');
    }
    return (source: source - amount, destination: destination + amount);
  }

  static int adjustment({required int current, required int actual}) {
    if (actual < 0 || actual > maxAmount) {
      throw ArgumentError('Số dư thực tế không hợp lệ.');
    }
    if (current == actual) throw StateError('Số dư không thay đổi.');
    return actual - current;
  }

  static bool canArchive(int balance) => balance == 0;
}
