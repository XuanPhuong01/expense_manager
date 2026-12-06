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

  /// A stable id makes a repeated reversal of the same record impossible
  /// through the normal app flow. Reversal records are not reversible again.
  static String reversalId(String originalId) {
    if (originalId.isEmpty ||
        originalId.length > 123 ||
        originalId.contains('/') ||
        originalId.startsWith('undo_')) {
      throw ArgumentError('Không thể hoàn tác bản ghi này.');
    }
    return 'undo_$originalId';
  }

  static void requireLatest({
    required String originalId,
    required String? latestId,
    required int current,
    required int expected,
    required bool archived,
  }) {
    if (archived || latestId != originalId || current != expected) {
      throw StateError(
        'Ví đã thay đổi hoặc đã lưu trữ. Hãy đối chiếu và điều chỉnh thủ công.',
      );
    }
  }

  static bool canArchive(int balance) => balance == 0;
}
