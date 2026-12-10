import '../utils/transaction_dates.dart';

import 'package:expense_manager/utils/balance_calculator.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

class TransactionService {
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;

  final FirebaseAuth _auth = FirebaseAuth.instance;

  Future<void> addTransaction({
    required String walletId,
    required String type,
    required int amount,
    required String category,
    required String note,
    DateTime? occurredAt,
    DateTime? receiptDate,
  }) async {
    // 1. Kiểm tra người dùng đăng nhập
    final user = _auth.currentUser;

    if (user == null) {
      throw StateError('Bạn chưa đăng nhập.');
    }

    // 2. Kiểm tra dữ liệu đầu vào
    if (walletId.trim().isEmpty) {
      throw ArgumentError('Vui lòng chọn ví.');
    }

    if (type != 'expense' && type != 'income') {
      throw ArgumentError('Loại giao dịch không hợp lệ.');
    }

    if (amount <= 0 || amount > 999999999999) {
      throw ArgumentError('Số tiền phải lớn hơn 0 và không vượt quá giới hạn.');
    }

    if (category.trim().isEmpty || category.trim().length > 40) {
      throw ArgumentError('Danh mục phải có từ 1 đến 40 ký tự.');
    }

    if (note.trim().length > 200) {
      throw ArgumentError('Ghi chú không được quá 200 ký tự.');
    }

    // 3. Tham chiếu đến ví
    final walletRef = _firestore
        .collection('users')
        .doc(user.uid)
        .collection('wallets')
        .doc(walletId);

    // 4. Chuẩn bị document giao dịch mới
    final transactionRef = _firestore
        .collection('users')
        .doc(user.uid)
        .collection('transactions')
        .doc();

    // 5. Lưu giao dịch và cập nhật ví cùng nhau
    await _firestore.runTransaction((transaction) async {
      final walletSnapshot = await transaction.get(walletRef);

      if (!walletSnapshot.exists) {
        throw StateError('Ví không tồn tại.');
      }

      final walletData = walletSnapshot.data()!;
      final currentBalance = walletData['balance'];

      if (currentBalance is! num) {
        throw StateError('Dữ liệu số dư ví không hợp lệ.');
      }

      // Khoản chi làm giảm tiền, khoản thu làm tăng tiền

      final newBalance = BalanceCalculator.afterAdd(
        currentBalance.toInt(),
        type,
        amount,
      );

      // Ghi giao dịch mới
      transaction.set(transactionRef, {
        'walletId': walletId,
        'type': type,
        'amount': amount,
        'category': category.trim(),
        'note': note.trim(),
        'createdAt': FieldValue.serverTimestamp(),
        if (occurredAt != null)
          'occurredAt': transactionDayTimestamp(occurredAt),
        if (receiptDate != null)
          'receiptDate': transactionDayTimestamp(receiptDate),
      });

      // Cập nhật số dư ví
      transaction.update(walletRef, {
        'balance': newBalance,
        'lastTransactionId': transactionRef.id,
        'updatedAt': FieldValue.serverTimestamp(),
      });
    });
  }
}
