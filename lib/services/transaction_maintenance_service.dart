import '../utils/transaction_dates.dart';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:expense_manager/utils/balance_calculator.dart';
import 'package:firebase_auth/firebase_auth.dart';

/// Quản lý sửa và xóa giao dịch.
///
/// Đảm bảo giao dịch và số dư ví được cập nhật
/// đồng thời bằng Firestore Transaction.
///
/// Phiên bản hiện tại không cho phép đổi ví
/// hoặc thay đổi ngày tạo khi sửa giao dịch.
class TransactionMaintenanceService {
  final FirebaseFirestore _db = FirebaseFirestore.instance;
  final FirebaseAuth _auth = FirebaseAuth.instance;

  // ==================================================
  // 1. THAM CHIẾU FIRESTORE
  // ==================================================

  CollectionReference<Map<String, dynamic>> _transactions(String uid) {
    return _db.collection('users').doc(uid).collection('transactions');
  }

  CollectionReference<Map<String, dynamic>> _wallets(String uid) {
    return _db.collection('users').doc(uid).collection('wallets');
  }

  // ==================================================
  // 2. KIỂM TRA ĐĂNG NHẬP
  // ==================================================

  String _requireUid() {
    final uid = _auth.currentUser?.uid;

    if (uid == null) {
      throw StateError('Bạn cần đăng nhập để quản lý giao dịch.');
    }

    return uid;
  }

  // ==================================================
  // 3. KIỂM TRA DỮ LIỆU ĐẦU VÀO
  // ==================================================

  void _checkInput({
    required String type,
    required int amount,
    required String category,
    required String note,
  }) {
    if (type != 'expense' && type != 'income') {
      throw ArgumentError('Loại giao dịch không hợp lệ.');
    }

    if (amount <= 0 || amount > 999999999999) {
      throw ArgumentError('Số tiền phải lớn hơn 0 và trong giới hạn cho phép.');
    }

    final safeCategory = category.trim();
    final safeNote = note.trim();

    if (safeCategory.isEmpty || safeCategory.length > 40) {
      throw ArgumentError('Danh mục phải có từ 1 đến 40 ký tự.');
    }

    if (safeNote.length > 200) {
      throw ArgumentError('Ghi chú không được quá 200 ký tự.');
    }
  }

  // ==================================================
  // 4. SỬA GIAO DỊCH
  // ==================================================

  Future<void> updateTransaction({
    required String transactionId,
    required String type,
    required int amount,
    required String category,
    required String note,
    DateTime? occurredAt,
  }) async {
    final safeCategory = category.trim();
    final safeNote = note.trim();

    if (transactionId.trim().isEmpty) {
      throw ArgumentError('Mã giao dịch không hợp lệ.');
    }

    _checkInput(
      type: type,
      amount: amount,
      category: safeCategory,
      note: safeNote,
    );

    final uid = _requireUid();

    final transactionRef = _transactions(uid).doc(transactionId);

    await _db.runTransaction((transaction) async {
      // Bước 1: Đọc giao dịch cũ.
      final transactionSnap = await transaction.get(transactionRef);

      if (!transactionSnap.exists) {
        throw StateError('Giao dịch không còn tồn tại.');
      }

      final old = transactionSnap.data()!;

      // Bước 2: Xác định ví của giao dịch.
      final walletId = old['walletId'] as String;

      final walletRef = _wallets(uid).doc(walletId);

      // Bước 3: Đọc số dư ví hiện tại.
      final walletSnap = await transaction.get(walletRef);

      if (!walletSnap.exists) {
        throw StateError('Ví của giao dịch đã bị xóa.');
      }

      // Bước 4: Lấy thông tin giao dịch cũ.
      final oldAmount = (old['amount'] as num).toInt();
      final oldType = old['type'] as String;

      final currentBalance = (walletSnap.data()!['balance'] as num).toInt();

      // Bước 5: Tính số dư mới.
      //
      // Hoàn tác giao dịch cũ,
      // sau đó áp dụng giao dịch mới.
      final newBalance = BalanceCalculator.afterEdit(
        balance: currentBalance,
        oldType: oldType,
        oldAmount: oldAmount,
        newType: type,
        newAmount: amount,
      );

      // Bước 6: Cập nhật thông tin giao dịch.
      transaction.update(transactionRef, {
        'type': type,
        'amount': amount,
        'category': safeCategory,
        'note': safeNote,
        if (occurredAt != null)
          'occurredAt': transactionDayTimestamp(occurredAt),
      });

      // Bước 7: Cập nhật số dư ví.
      transaction.update(walletRef, {
        'balance': newBalance,
        'updatedAt': FieldValue.serverTimestamp(),
        'lastTransactionId': transactionId,
      });
    });
  }

  // ==================================================
  // 5. XÓA GIAO DỊCH
  // ==================================================

  Future<void> deleteTransaction(String transactionId) async {
    if (transactionId.trim().isEmpty) {
      throw ArgumentError('Mã giao dịch không hợp lệ.');
    }

    final uid = _requireUid();

    final transactionRef = _transactions(uid).doc(transactionId);

    await _db.runTransaction((transaction) async {
      // Bước 1: Đọc giao dịch cần xóa.
      final transactionSnap = await transaction.get(transactionRef);

      if (!transactionSnap.exists) {
        throw StateError('Giao dịch đã bị xóa trước đó.');
      }

      final old = transactionSnap.data()!;

      // Bước 2: Xác định ví liên quan.
      final walletId = old['walletId'] as String;

      final walletRef = _wallets(uid).doc(walletId);

      // Bước 3: Đọc số dư ví.
      final walletSnap = await transaction.get(walletRef);

      if (!walletSnap.exists) {
        throw StateError('Ví của giao dịch đã bị xóa.');
      }

      // Bước 4: Lấy thông tin cũ.
      final oldAmount = (old['amount'] as num).toInt();
      final oldType = old['type'] as String;

      final currentBalance = (walletSnap.data()!['balance'] as num).toInt();

      // Bước 5: Hoàn tác ảnh hưởng của giao dịch.
      final restoredBalance = BalanceCalculator.afterDelete(
        currentBalance,
        oldType,
        oldAmount,
      );

      // Bước 6: Xóa giao dịch.
      transaction.delete(transactionRef);

      // Bước 7: Cập nhật số dư ví.
      transaction.update(walletRef, {
        'balance': restoredBalance,
        'updatedAt': FieldValue.serverTimestamp(),
        'lastTransactionId': transactionId,
      });
    });
  }
}
