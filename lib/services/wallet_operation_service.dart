import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../utils/wallet_operation_math.dart';

class WalletOperationService {
  WalletOperationService({FirebaseFirestore? firestore, FirebaseAuth? auth})
    : _db = firestore ?? FirebaseFirestore.instance,
      _auth = auth ?? FirebaseAuth.instance;

  final FirebaseFirestore _db;
  final FirebaseAuth _auth;

  DocumentReference<Map<String, dynamic>> _user() {
    final uid = _auth.currentUser?.uid;
    if (uid == null) throw StateError('Vui lòng đăng nhập lại.');
    return _db.collection('users').doc(uid);
  }

  int _activeBalance(DocumentSnapshot<Map<String, dynamic>> snapshot) {
    final data = snapshot.data();
    if (data == null || data['archived'] == true) {
      throw StateError('Ví không tồn tại hoặc đã lưu trữ.');
    }
    final balance = data['balance'];
    if (balance is! int) throw StateError('Không đọc được số dư ví.');
    return balance;
  }

  String _note(String note, {bool requiredNote = false}) {
    final result = note.trim();
    if (result.length > 200 || (requiredNote && result.isEmpty)) {
      throw ArgumentError('Lý do/ghi chú không hợp lệ (tối đa 200 ký tự).');
    }
    return result;
  }

  Future<void> transfer({
    required String fromId,
    required String toId,
    required int amount,
    required int expectedFrom,
    required int expectedTo,
    String note = '',
  }) async {
    if (fromId.isEmpty || toId.isEmpty || fromId == toId) {
      throw ArgumentError('Chọn hai ví khác nhau.');
    }
    final safeNote = _note(note);
    final user = _user();
    final from = user.collection('wallets').doc(fromId);
    final to = user.collection('wallets').doc(toId);
    final op = user.collection('walletOperations').doc();
    await _db.runTransaction((tx) async {
      final fromSnap = await tx.get(from);
      final toSnap = await tx.get(to);
      final oldFrom = _activeBalance(fromSnap);
      final oldTo = _activeBalance(toSnap);
      if (oldFrom != expectedFrom || oldTo != expectedTo) {
        throw StateError(
          'Số dư đã thay đổi. Mở lại và kiểm tra trước khi xác nhận.',
        );
      }
      final result = WalletOperationMath.transfer(
        source: oldFrom,
        destination: oldTo,
        amount: amount,
      );
      tx.set(op, {
        'kind': 'transfer',
        'fromId': fromId,
        'toId': toId,
        'walletIds': [fromId, toId],
        'amount': amount,
        'beforeFrom': oldFrom,
        'afterFrom': result.source,
        'beforeTo': oldTo,
        'afterTo': result.destination,
        'note': safeNote,
        'createdAt': FieldValue.serverTimestamp(),
      });
      tx.update(from, {
        'balance': result.source,
        'lastOperationId': op.id,
        'updatedAt': FieldValue.serverTimestamp(),
      });
      tx.update(to, {
        'balance': result.destination,
        'lastOperationId': op.id,
        'updatedAt': FieldValue.serverTimestamp(),
      });
    });
  }

  Future<void> adjust({
    required String walletId,
    required int actual,
    required int expectedBalance,
    required String reason,
  }) async {
    final safeNote = _note(reason, requiredNote: true);
    final user = _user();
    final wallet = user.collection('wallets').doc(walletId);
    final op = user.collection('walletOperations').doc();
    await _db.runTransaction((tx) async {
      final snap = await tx.get(wallet);
      final old = _activeBalance(snap);
      if (old != expectedBalance) {
        throw StateError(
          'Số dư đã thay đổi. Mở lại và kiểm tra trước khi xác nhận.',
        );
      }
      final delta = WalletOperationMath.adjustment(
        current: old,
        actual: actual,
      );
      tx.set(op, {
        'kind': 'adjustment',
        'fromId': walletId,
        'toId': '',
        'walletIds': [walletId],
        'amount': delta,
        'beforeFrom': old,
        'afterFrom': actual,
        'beforeTo': 0,
        'afterTo': 0,
        'note': safeNote,
        'createdAt': FieldValue.serverTimestamp(),
      });
      tx.update(wallet, {
        'balance': actual,
        'lastOperationId': op.id,
        'updatedAt': FieldValue.serverTimestamp(),
      });
    });
  }

  /// Reverses a recent operation by creating a separate immutable record.
  /// All checks and writes occur in a single transaction. Existing rules
  /// validate the reverse transfer/adjustment just like any other operation.
  Future<void> reverse({
    required String operationId,
    required String expectedUid,
  }) async {
    final user = _user();
    if (user.id != expectedUid) {
      throw StateError('Tài khoản đã thay đổi. Vui lòng mở lại lịch sử.');
    }
    final operations = user.collection('walletOperations');
    final original = operations.doc(operationId);
    final reversal = operations.doc(
      WalletOperationMath.reversalId(operationId),
    );
    await _db.runTransaction((tx) async {
      final originalSnap = await tx.get(original);
      final reversalSnap = await tx.get(reversal);
      if (reversalSnap.exists) {
        throw StateError('Thao tác này đã được hoàn tác.');
      }
      final data = originalSnap.data();
      if (data == null) {
        throw StateError('Không tìm thấy bản ghi gốc.');
      }
      final kind = data['kind'];
      final fromId = data['fromId'] as String;
      final from = user.collection('wallets').doc(fromId);
      final fromSnap = await tx.get(from);
      final fromBalance = _activeBalance(fromSnap);
      WalletOperationMath.requireLatest(
        originalId: operationId,
        latestId: fromSnap.data()?['lastOperationId'] as String?,
        current: fromBalance,
        expected: data['afterFrom'] as int,
        archived: fromSnap.data()?['archived'] == true,
      );
      final note = 'Hoàn tác bản ghi $operationId';
      if (kind == 'transfer') {
        final toId = data['toId'] as String;
        final to = user.collection('wallets').doc(toId);
        final toSnap = await tx.get(to);
        final toBalance = _activeBalance(toSnap);
        WalletOperationMath.requireLatest(
          originalId: operationId,
          latestId: toSnap.data()?['lastOperationId'] as String?,
          current: toBalance,
          expected: data['afterTo'] as int,
          archived: toSnap.data()?['archived'] == true,
        );
        final amount = data['amount'] as int;
        final result = WalletOperationMath.transfer(
          source: toBalance,
          destination: fromBalance,
          amount: amount,
        );
        if (result.source != data['beforeTo'] ||
            result.destination != data['beforeFrom']) {
          throw StateError('Bản ghi không khớp số dư.');
        }
        tx.set(reversal, {
          'kind': 'transfer',
          'fromId': toId,
          'toId': fromId,
          'walletIds': [toId, fromId],
          'amount': amount,
          'beforeFrom': toBalance,
          'afterFrom': result.source,
          'beforeTo': fromBalance,
          'afterTo': result.destination,
          'note': note,
          'createdAt': FieldValue.serverTimestamp(),
        });
        tx.update(to, {
          'balance': result.source,
          'lastOperationId': reversal.id,
          'updatedAt': FieldValue.serverTimestamp(),
        });
        tx.update(from, {
          'balance': result.destination,
          'lastOperationId': reversal.id,
          'updatedAt': FieldValue.serverTimestamp(),
        });
      } else if (kind == 'adjustment') {
        final actual = data['beforeFrom'] as int;
        final delta = WalletOperationMath.adjustment(
          current: fromBalance,
          actual: actual,
        );
        tx.set(reversal, {
          'kind': 'adjustment',
          'fromId': fromId,
          'toId': '',
          'walletIds': [fromId],
          'amount': delta,
          'beforeFrom': fromBalance,
          'afterFrom': actual,
          'beforeTo': 0,
          'afterTo': 0,
          'note': note,
          'createdAt': FieldValue.serverTimestamp(),
        });
        tx.update(from, {
          'balance': actual,
          'lastOperationId': reversal.id,
          'updatedAt': FieldValue.serverTimestamp(),
        });
      } else {
        throw StateError('Loại bản ghi không được hỗ trợ.');
      }
    });
  }

  Future<void> setArchived({
    required String walletId,
    required bool archived,
  }) async {
    final wallet = _user().collection('wallets').doc(walletId);
    await _db.runTransaction((tx) async {
      final snap = await tx.get(wallet);
      final data = snap.data();
      if (data == null) throw StateError('Ví không tồn tại.');
      if ((data['archived'] == true) == archived) return;
      final balance = data['balance'];
      if (balance is! int || !WalletOperationMath.canArchive(balance)) {
        throw StateError('Chỉ lưu trữ hoặc khôi phục ví có số dư bằng 0.');
      }
      tx.update(wallet, {
        'archived': archived,
        'updatedAt': FieldValue.serverTimestamp(),
      });
    });
  }
}
