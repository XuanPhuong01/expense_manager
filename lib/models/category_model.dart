/// Legacy transactions keep their original labels; custom ones use a stable ID.
class ExpenseCategory {
  const ExpenseCategory({
    required this.id,
    required this.name,
    required this.type,
    this.icon = 'other',
    this.archived = false,
  });
  final String id;
  final String name;
  final String type;
  final String icon;
  final bool archived;
}

class CategoryCatalog {
  const CategoryCatalog(this.custom);
  final List<ExpenseCategory> custom;
  static const expense = <String>[
    'Ăn uống',
    'Di chuyển',
    'Mua sắm',
    'Học tập',
    'Sức khỏe',
    'Khác',
  ];
  static const income = <String>[
    'Lương',
    'Thưởng',
    'Được tặng',
    'Thu nhập khác',
  ];
  static const budgetKeys = <String, String>{
    'food': 'Ăn uống',
    'transport': 'Di chuyển',
    'shopping': 'Mua sắm',
    'education': 'Học tập',
    'health': 'Sức khỏe',
    'other': 'Khác',
  };
  static bool isCustom(String id) =>
      RegExp(r'^cat_[A-Za-z0-9]{20}$').hasMatch(id);
  static bool isBudgetKey(String id) =>
      budgetKeys.containsKey(id) || isCustom(id);
  ExpenseCategory? find(String id) {
    for (final item in custom) {
      if (item.id == id) return item;
    }
    return null;
  }

  String label(String id) =>
      find(id)?.name ??
      (isCustom(id)
          ? 'Danh mục chưa tải (${id.substring(id.length - 4)})'
          : id.isEmpty
          ? 'Khác'
          : id);
  List<String> choices(String type, {String? selected}) => <String>{
    ...(type == 'income' ? income : expense),
    for (final c in custom)
      if (c.type == type && !c.archived) c.id,
    if (selected != null && selected.isNotEmpty) selected,
  }.toList();
  static String budgetKey(String category) {
    if (isCustom(category)) return category;
    for (final entry in budgetKeys.entries) {
      if (entry.value == category) return entry.key;
    }
    return 'unmapped:$category';
  }

  static String transactionCategory(String key) =>
      budgetKeys[key] ?? (key.startsWith('unmapped:') ? key.substring(9) : key);
  static String normalizeName(String name) =>
      name.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
  bool duplicateName(String name, String type, {String? except}) {
    final normalized = normalizeName(name);
    final defaults = type == 'income' ? income : expense;
    return defaults.any((n) => normalizeName(n) == normalized) ||
        custom.any(
          (c) =>
              c.type == type &&
              c.id != except &&
              normalizeName(c.name) == normalized,
        );
  }
}
