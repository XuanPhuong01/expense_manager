import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../models/category_model.dart';

class CategoryService {
  static CollectionReference<Map<String, dynamic>> collection(String uid) =>
      FirebaseFirestore.instance
          .collection('users')
          .doc(uid)
          .collection('categories');
  static List<ExpenseCategory> decode(
    QuerySnapshot<Map<String, dynamic>> snapshot,
  ) => [
    for (final doc in snapshot.docs)
      if (CategoryCatalog.isCustom(doc.id) &&
          doc.data()['name'] is String &&
          (doc.data()['type'] == 'income' || doc.data()['type'] == 'expense'))
        ExpenseCategory(
          id: doc.id,
          name: doc.data()['name'] as String,
          type: doc.data()['type'] as String,
          icon: doc.data()['icon'] as String? ?? 'other',
          archived: doc.data()['archived'] == true,
        ),
  ]..sort((a, b) => a.name.compareTo(b.name));

  static Future<String> save({
    required String type,
    required String name,
    required String icon,
    ExpenseCategory? existing,
  }) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) throw StateError('Vui lòng đăng nhập.');
    final clean = name.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (clean.isEmpty || clean.length > 40) {
      throw ArgumentError('Tên cần từ 1 đến 40 ký tự.');
    }
    if (type != 'income' && type != 'expense') {
      throw ArgumentError('Loại danh mục không hợp lệ.');
    }
    final ref = collection(uid);
    final current = CategoryCatalog(
      decode(await ref.get(const GetOptions(source: Source.server))),
    );
    if (current.duplicateName(clean, type, except: existing?.id)) {
      throw StateError('Tên danh mục đã tồn tại.');
    }
    if (FirebaseAuth.instance.currentUser?.uid != uid) {
      throw StateError('Tài khoản đã thay đổi.');
    }
    if (existing != null) {
      await ref.doc(existing.id).update({
        'name': clean,
        'icon': icon,
        'updatedAt': FieldValue.serverTimestamp(),
      });
      return existing.id;
    }
    // Auto IDs remain stable after rename, and never replace legacy labels.
    final id = 'cat_${ref.doc().id}';
    await ref.doc(id).set({
      'name': clean,
      'type': type,
      'icon': icon,
      'archived': false,
      'updatedAt': FieldValue.serverTimestamp(),
    });
    return id;
  }

  static Future<void> setArchived(ExpenseCategory item, bool archived) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) throw StateError('Vui lòng đăng nhập.');
    await collection(uid).doc(item.id).update({
      'archived': archived,
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }
}
