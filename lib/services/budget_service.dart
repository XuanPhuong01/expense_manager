import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../utils/budget_insights.dart';

/// Doc va luu han muc ngan sach. So da chi duoc tinh tu transactions.
class BudgetService {
  final FirebaseFirestore _db = FirebaseFirestore.instance;
  final FirebaseAuth _auth = FirebaseAuth.instance;

  CollectionReference<Map<String, dynamic>> _collection(String name) {
    final user = _auth.currentUser;
    if (user == null) {
      throw StateError('Ban can dang nhap de su dung ngan sach.');
    }
    return _db.collection('users').doc(user.uid).collection(name);
  }

  static String monthKey(DateTime month) {
    final value = month.month.toString().padLeft(2, '0');
    return '${month.year}-$value';
  }

  Stream<QuerySnapshot<Map<String, dynamic>>> watchBudgets(DateTime month) {
    return _collection('budgets')
        .where('month', isEqualTo: monthKey(month))
        .snapshots(includeMetadataChanges: true);
  }

  Stream<QuerySnapshot<Map<String, dynamic>>> watchTransactions(
    DateTime month,
  ) {
    final start = DateTime(month.year, month.month);
    final end = DateTime(month.year, month.month + 1);
    return _collection('transactions')
        .where('createdAt', isGreaterThanOrEqualTo: Timestamp.fromDate(start))
        .where('createdAt', isLessThan: Timestamp.fromDate(end))
        .snapshots(includeMetadataChanges: true);
  }

  Future<void> saveBudget({
    required DateTime month,
    required String categoryKey,
    required int limit,
  }) async {
    const allowedKeys = {
      'food',
      'transport',
      'shopping',
      'education',
      'health',
      'other',
    };
    if (!allowedKeys.contains(categoryKey) ||
        limit < 1000 ||
        limit > 999999999999) {
      throw ArgumentError('Han muc ngan sach khong hop le.');
    }

    final key = monthKey(month);
    // ID xac dinh: moi thang va danh muc chi co mot ngan sach.
    await _collection('budgets').doc('${key}_$categoryKey').set({
      'month': key,
      'categoryKey': categoryKey,
      'limit': limit,
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  /// Bỏ hạn mức của một tháng, không xóa giao dịch hay sửa số dư ví.
  Future<void> removeBudget({
    required DateTime month,
    required String categoryKey,
  }) async {
    const allowedKeys = {
      'food',
      'transport',
      'shopping',
      'education',
      'health',
      'other',
    };
    if (!allowedKeys.contains(categoryKey)) {
      throw ArgumentError('Danh mục ngân sách không hợp lệ.');
    }
    await _collection('budgets')
        .doc('${monthKey(month)}_$categoryKey')
        .delete();
  }

  /// Đọc hạn mức từ máy chủ để xem trước kế hoạch sao chép.
  Future<Map<String, int>> readLimits(DateTime month) async {
    final snapshot = await _collection('budgets')
        .where('month', isEqualTo: monthKey(month))
        .get(const GetOptions(source: Source.server));
    return {
      for (final doc in snapshot.docs)
        if (doc.data()['categoryKey'] is String && doc.data()['limit'] is int)
          (doc.data()['categoryKey'] as String): doc.data()['limit'] as int,
    };
  }

  /// Đọc tất cả đích trước khi ghi. Nếu có thiết bị khác đặt hạn mức,
  /// Transaction thử lại và bỏ qua tài liệu đã tồn tại, không ghi đè.
  Future<int> copyMissingLimits({
    required DateTime month,
    required Map<String, int> limits,
  }) async {
    if (month.year < 2000 || month.year > 2099) {
      throw ArgumentError('Tháng không hợp lệ.');
    }
    final candidates = BudgetPlanning.missingLimits(limits, <String>{});
    if (candidates.isEmpty) return 0;
    final collection = _collection('budgets');
    final key = monthKey(month);
    return _db.runTransaction<int>((transaction) async {
      final missing = <String, int>{};
      for (final entry in candidates.entries) {
        final ref = collection.doc('${key}_${entry.key}');
        final existing = await transaction.get(ref);
        if (!existing.exists) missing[entry.key] = entry.value;
      }
      for (final entry in missing.entries) {
        transaction.set(collection.doc('${key}_${entry.key}'), {
          'month': key,
          'categoryKey': entry.key,
          'limit': entry.value,
          'updatedAt': FieldValue.serverTimestamp(),
        });
      }
      return missing.length;
    });
  }
}
