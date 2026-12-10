import '../utils/transaction_dates.dart';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../models/category_model.dart';
import '../utils/receipt_batch.dart';
import '../utils/receipt_duplicate.dart';

/// Same document schema and one-wallet/one-transaction invariant as old rules.
/// The batch is sequential, not globally atomic. A stable ID makes a retry
/// safe even if a commit response was lost (while that record still exists).
class ReceiptBatchService {
  ReceiptBatchService(this.uid);
  final String uid;
  static const _server = GetOptions(source: Source.server);
  DocumentReference<Map<String, dynamic>> get _user =>
      FirebaseFirestore.instance.collection('users').doc(uid);
  CollectionReference<Map<String, dynamic>> get _transactions =>
      _user.collection('transactions');
  CollectionReference<Map<String, dynamic>> get wallets =>
      _user.collection('wallets');
  String newId() => _transactions.doc().id;
  void checkUser() {
    if (FirebaseAuth.instance.currentUser?.uid != uid) {
      throw StateError('Tài khoản đã thay đổi.');
    }
  }

  Future<Set<String>> preflight(
    List<BatchReceiptDraft> rows, {
    Set<String> knownSaved = const <String>{},
  }) async {
    checkUser();
    if (rows.isEmpty || rows.length > batchReceiptLimit) {
      throw StateError('Số hóa đơn không hợp lệ.');
    }
    batchTotalsByWallet(rows);
    final done = <String>{};
    for (final row in rows) {
      final existing = await _transactions.doc(row.id).get(_server);
      if (!existing.exists && knownSaved.contains(row.id)) {
        throw StateError(
          'Một giao dịch đã lưu bị xóa ở nơi khác. Dừng để kiểm tra lịch sử.',
        );
      }
      if (existing.exists) {
        if (!row.matches(existing.data()!)) {
          throw StateError(
            'Giao dịch đã thay đổi. Kiểm tra lịch sử trước khi tiếp tục.',
          );
        }
        done.add(row.id);
      }
    }
    final pending = rows.where((row) => !done.contains(row.id)).toList();
    final totals = batchTotalsByWallet(pending);
    for (final entry in totals.entries) {
      final data = (await wallets.doc(entry.key).get(_server)).data();
      if (data == null || data['archived'] == true) {
        throw StateError('Ví không còn hoạt động.');
      }
      final balance = data['balance'];
      if (balance is! int) {
        throw StateError('Không xác minh được số dư ví.');
      }
      if (balance < entry.value) {
        final shortage = BatchWalletShortage(entry.key, balance, entry.value);
        throw StateError(
          'Không đủ số dư. ${shortage.describe((data['name'] ?? 'Ví').toString())}',
        );
      }
    }
    for (final id in pending.map((row) => row.category).toSet()) {
      if (CategoryCatalog.expense.contains(id)) {
        continue;
      }
      final data = (await _user.collection('categories').doc(id).get(_server))
          .data();
      if (data == null ||
          data['type'] != 'expense' ||
          data['archived'] == true) {
        throw StateError('Danh mục không còn hoạt động.');
      }
    }
    checkUser();
    return done;
  }

  Future<List<String>> duplicateWarnings(List<BatchReceiptDraft> rows) async {
    checkUser();
    final warnings = <String>[];
    final ids = rows.map((r) => r.id).toSet();
    final cache = <int, QuerySnapshot<Map<String, dynamic>>>{};
    for (var i = 0; i < rows.length; i++) {
      final row = rows[i];
      for (var j = 0; j < i; j++) {
        if (batchPossibleDuplicate(row, rows[j])) {
          warnings.add('Hóa đơn ${j + 1} và ${i + 1} có thông tin tương tự.');
        }
      }
      final query = cache[row.amount] ??= await _transactions
          .where('amount', isEqualTo: row.amount)
          .limit(201)
          .get(_server);
      if (query.docs.length > 200 ||
          query.metadata.isFromCache ||
          query.metadata.hasPendingWrites) {
        warnings.add(
          'Hóa đơn ${i + 1}: kết quả kiểm tra trùng có thể chưa đầy đủ.',
        );
      }
      final duplicate = query.docs.take(200).any((doc) {
        if (ids.contains(doc.id)) {
          return false;
        }
        final data = doc.data();
        final created = data['createdAt'];
        return receiptDuplicateRisk(
              amount: row.amount,
              type: 'expense',
              merchant: row.merchant,
              receiptDate: row.date,
              existing: data,
              existingCreatedAt: created is Timestamp ? created.toDate() : null,
              now: DateTime.now(),
            ) !=
            ReceiptDuplicateRisk.none;
      });
      if (duplicate) {
        warnings.add('Hóa đơn ${i + 1} có thể trùng giao dịch trong lịch sử.');
      }
    }
    return warnings;
  }

  Future<void> saveOne(BatchReceiptDraft row) async {
    checkUser();
    if (!row.valid) {
      throw ArgumentError('Hóa đơn không hợp lệ.');
    }
    final ref = _transactions.doc(row.id);
    final wallet = wallets.doc(row.walletId);
    await FirebaseFirestore.instance.runTransaction<void>((tx) async {
      checkUser();
      final existing = await tx.get(ref);
      if (existing.exists) {
        if (!row.matches(existing.data()!)) {
          throw StateError('Mã giao dịch đã được sử dụng với dữ liệu khác.');
        }
        return;
      }
      final data = (await tx.get(wallet)).data();
      if (data == null || data['archived'] == true) {
        throw StateError('Ví không còn hoạt động.');
      }
      final balance = data['balance'];
      if (balance is! int) {
        throw StateError('Không xác minh được số dư ví.');
      }
      if (balance < row.amount) {
        final shortage = BatchWalletShortage(row.walletId, balance, row.amount);
        throw StateError(
          'Không đủ số dư. ${shortage.describe((data['name'] ?? 'Ví').toString())}',
        );
      }
      if (!CategoryCatalog.expense.contains(row.category)) {
        final category = (await tx.get(
          _user.collection('categories').doc(row.category),
        )).data();
        if (category == null ||
            category['archived'] == true ||
            category['type'] != 'expense') {
          throw StateError('Danh mục không còn hoạt động.');
        }
      }
      checkUser();
      tx.set(ref, {
        'walletId': row.walletId,
        'type': 'expense',
        'amount': row.amount,
        'category': row.category,
        'note': row.note,
        'createdAt': FieldValue.serverTimestamp(),
        if (row.occurredAt != null)
          'occurredAt': transactionDayTimestamp(row.occurredAt!),
        if (row.date != null) 'receiptDate': transactionDayTimestamp(row.date!),
      });
      tx.update(wallet, {
        'balance': balance - row.amount,
        'lastTransactionId': row.id,
        'updatedAt': FieldValue.serverTimestamp(),
      });
    });
  }
}
