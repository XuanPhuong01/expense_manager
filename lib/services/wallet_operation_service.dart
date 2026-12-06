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
