import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../models/category_model.dart';
import '../services/category_service.dart';

class CategoryScope extends InheritedWidget {
  const CategoryScope({
    super.key,
    required this.catalog,
    required this.ready,
    required super.child,
  });
  final CategoryCatalog catalog;
  final bool ready;
  static CategoryCatalog of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<CategoryScope>()?.catalog ??
      const CategoryCatalog([]);
  static bool available(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<CategoryScope>()?.ready ??
      false;
  @override
  bool updateShouldNotify(CategoryScope oldWidget) =>
      oldWidget.catalog != catalog || oldWidget.ready != ready;
}

/// Sits above Navigator so pushed screens, dialogs and tabs share the same catalog.
class CategoryHost extends StatefulWidget {
  const CategoryHost({super.key, required this.child});
  final Widget child;
  @override
  State<CategoryHost> createState() => _CategoryHostState();
}

class _CategoryHostState extends State<CategoryHost> {
  late final Stream<User?> _auth = FirebaseAuth.instance.authStateChanges();
  String? _uid;
  Stream<QuerySnapshot<Map<String, dynamic>>>? _stream;
  @override
  Widget build(BuildContext context) => StreamBuilder<User?>(
    stream: _auth,
    builder: (context, auth) {
      final uid = auth.data?.uid;
      if (uid != _uid) {
        _uid = uid;
        _stream = uid == null
            ? null
            : CategoryService.collection(uid)
                  .snapshots(includeMetadataChanges: true);
      }
      return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: _stream,
        builder: (context, snapshot) {
          // StreamBuilder retains the previous snapshot on stream changes.
          final data = snapshot.data;
          if (uid != null &&
              snapshot.connectionState == ConnectionState.active &&
              !snapshot.hasError &&
              data != null) {
            return CategoryScope(
              catalog: CategoryCatalog(CategoryService.decode(data)),
              ready:
                  !data.metadata.isFromCache && !data.metadata.hasPendingWrites,
              child: widget.child,
            );
          }
          return CategoryScope(
            catalog: const CategoryCatalog([]),
            ready: false,
            child: widget.child,
          );
        },
      );
    },
  );
}

const categoryIcons = <String, IconData>{
  'other': Icons.category_outlined,
  'home': Icons.home_outlined,
  'gift': Icons.card_giftcard_outlined,
  'heart': Icons.favorite_border,
  'school': Icons.school_outlined,
  'food': Icons.restaurant_outlined,
  'travel': Icons.flight_outlined,
  'pet': Icons.pets_outlined,
  'bills': Icons.receipt_outlined,
  'work': Icons.work_outline,
};
IconData categoryIcon(String key) =>
    categoryIcons[key] ?? Icons.category_outlined;
