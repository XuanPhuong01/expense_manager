import '../utils/transaction_dates.dart';
import '../models/category_model.dart';
import '../widgets/category_scope.dart';
import 'category_management_screen.dart';
import 'edit_transaction_screen.dart';
import '../theme/app_theme.dart';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../utils/receipt_details.dart' show formatReceiptMoney;
import 'receipt_scan_screen.dart' show ReceiptMoneyFormatter;

import '../services/budget_service.dart';
import '../utils/budget_insights.dart';
import '../widgets/budget_daily_hint.dart';

class BudgetScreen extends StatefulWidget {
  const BudgetScreen({super.key});

  @override
  State<BudgetScreen> createState() => _BudgetScreenState();
}

class _BudgetCategory {
  final String key;
  final String label;
  final IconData icon;

  const _BudgetCategory(this.key, this.label, this.icon);
}

class _BudgetScreenState extends State<BudgetScreen> {
  static const _blue = AppColors.primary;
  static const _background = AppColors.background;
  static const _green = AppColors.income;
  static const _red = AppColors.expense;

  static const _defaultCategories = <_BudgetCategory>[
    _BudgetCategory('food', 'Ăn uống', Icons.restaurant_outlined),
    _BudgetCategory('transport', 'Di chuyển', Icons.directions_bus_outlined),
    _BudgetCategory('shopping', 'Mua sắm', Icons.shopping_bag_outlined),
    _BudgetCategory('education', 'Học tập', Icons.school_outlined),
    _BudgetCategory('health', 'Sức khỏe', Icons.health_and_safety_outlined),
    _BudgetCategory('other', 'Khác', Icons.category_outlined),
  ];

  List<_BudgetCategory> _categoriesFor(
    CategoryCatalog catalog, {
    bool includeArchived = false,
  }) => [
    ..._defaultCategories,
    for (final category in catalog.custom)
      if (category.type == 'expense' && (includeArchived || !category.archived))
        _BudgetCategory(
          category.id,
          category.name,
          categoryIcon(category.icon),
        ),
  ];

  final BudgetService _service = BudgetService();
  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);
  Stream<QuerySnapshot<Map<String, dynamic>>>? _budgetStream;
  Stream<QuerySnapshot<Map<String, dynamic>>>? _transactionStream;
  bool _saving = false;
  int _filter = 0;
  int _loadRevision = 0;

  bool get _isCurrentMonth {
    final now = DateTime.now();
    return now.year == _month.year && now.month == _month.month;
  }

  void _selectMonth(DateTime month) {
    if (_saving || month.year < 2000 || month.year > 2099) return;
    setState(() {
      _month = DateTime(month.year, month.month);
      _budgetStream = null;
      _transactionStream = null;
      _filter = 0;
    });
  }

  void _retryLoading() {
    if (_saving) return;
    setState(() {
      _loadRevision++;
      _budgetStream = null;
      _transactionStream = null;
    });
  }

  Widget _loadState({String? error}) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        _monthPicker(),
        const SizedBox(height: 24),
        if (error == null)
          const Center(child: CircularProgressIndicator())
        else ...[
          const Icon(
            Icons.cloud_off_outlined,
            size: 40,
            color: AppColors.muted,
          ),
          const SizedBox(height: 12),
          Text(error, textAlign: TextAlign.center),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: _saving ? null : _retryLoading,
            icon: const Icon(Icons.refresh),
            label: const Text('Thử lại'),
          ),
        ],
      ],
    );
  }

  Future<void> _copyPrevious() async {
    if (_saving) return;
    final target = _month;
    final catalog = CategoryScope.of(context);
    final available = _categoriesFor(catalog);
    final previous = DateTime(target.year, target.month - 1);
    setState(() => _saving = true);
    try {
      final old = await _service.readLimits(previous);
      final current = await _service.readLimits(target);
      final activeKeys = available.map((c) => c.key).toSet();
      final missing = BudgetPlanning.missingLimits({
        for (final entry in old.entries)
          if (activeKeys.contains(entry.key)) entry.key: entry.value,
      }, current.keys.toSet());
      if (!mounted) return;
      if (missing.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Không có hạn mức phù hợp cần thêm. Các hạn mức hiện có được giữ nguyên.',
            ),
          ),
        );
        return;
      }
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Dùng hạn mức tháng trước'),
          scrollable: true,
          content: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Tháng ${previous.month}/${previous.year} → ${target.month}/${target.year}',
              ),
              const SizedBox(height: 12),
              for (final category in available)
                if (missing.containsKey(category.key))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      '${category.label}: ${_money(missing[category.key]!)}',
                    ),
                  ),
              const Divider(),
              Text(
                'Tổng hạn mức thêm: ${_money(missing.values.fold<int>(0, (total, value) => total + value))}',
              ),
              const SizedBox(height: 8),
              const Text(
                'Chỉ thêm các mục chưa đặt. Không sao chép giao dịch, không đổi số dư ví và không ghi đè hạn mức hiện có.',
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Hủy'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Sao chép'),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
      final count = await _service.copyMissingLimits(
        month: target,
        limits: missing,
      );
      if (!mounted) return;
      setState(() => _filter = 0);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Đã thêm $count hạn mức. Các hạn mức có sẵn được giữ nguyên.',
          ),
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              error is StateError
                  ? error.message.toString()
                  : 'Không thể sao chép. Hãy kiểm tra kết nối mạng và thử lại.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String _money(int amount) {
    final digits = amount.abs().toString().replaceAllMapped(
      RegExp(r'(\d)(?=(\d{3})+(?!\d))'),
      (match) => '${match[1]}.',
    );
    return '${amount < 0 ? '-' : ''}$digits đ';
  }

  void _moveMonth(int delta) {
    _selectMonth(DateTime(_month.year, _month.month + delta));
  }

  Future<void> _editBudget(
    _BudgetCategory category,
    int? current,
    int spent,
  ) async {
    if (_saving) return;
    final selectedMonth = _month;
    final limit = await showDialog<int>(
      context: context,
      builder: (context) => _BudgetEditorDialog(
        categoryName: category.label,
        currentLimit: current,
        spent: spent,
        month: selectedMonth,
      ),
    );
    if (limit == null || !mounted) return;

    if (limit == 0) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Bỏ hạn mức?'),
          content: Text(
            'Bỏ hạn mức ${category.label} trong tháng đã chọn. Các giao dịch và số dư ví vẫn được giữ nguyên.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Hủy'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Bỏ hạn mức'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) {
        return;
      }
    }
    setState(() => _saving = true);
    try {
      if (limit == 0) {
        await _service.removeBudget(
          month: selectedMonth,
          categoryKey: category.key,
        );
      } else {
        await _service.saveBudget(
          month: selectedMonth,
          categoryKey: category.key,
          limit: limit,
        );
      }
      if (!mounted) return;
      setState(() => _filter = 0);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            limit == 0 ? 'Đã bỏ hạn mức' : 'Đã lưu ngân sách thành công',
          ),
        ),
      );
    } on FirebaseException catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Không thể lưu ngân sách: ${error.code}')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Không thể lưu ngân sách: $error')),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _showExpenses(
    _BudgetCategory category,
    List<QueryDocumentSnapshot<Map<String, dynamic>>> docs,
    int? limit,
  ) async {
    final matches =
        docs.where((doc) {
          final data = doc.data();
          return data['type'] == 'expense' &&
              data['amount'] is num &&
              CategoryCatalog.budgetKey(data['category'] as String? ?? '') ==
                  category.key;
        }).toList()..sort(
          (a, b) =>
              (transactionEffectiveTimestamp(b.data())
                          ?.millisecondsSinceEpoch ??
                      0)
                  .compareTo(
                    transactionEffectiveTimestamp(a.data())
                            ?.millisecondsSinceEpoch ??
                        0,
                  ),
        );

    final total = matches.fold<int>(
      0,
      (runningTotal, doc) =>
          runningTotal + (doc.data()['amount'] as num).toInt(),
    );
    final insights = limit == null
        ? null
        : BudgetInsights.calculate(
            limit: limit,
            spent: total,
            month: _month,
            today: DateTime.now(),
          );
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    final wallets = FirebaseFirestore.instance
        .collection('users')
        .doc(uid)
        .collection('wallets')
        .snapshots();
    final selected =
        await showModalBottomSheet<QueryDocumentSnapshot<Map<String, dynamic>>>(
          context: context,
          showDragHandle: true,
          isScrollControlled: true,
          useSafeArea: true,
          backgroundColor: Colors.white,
          builder: (context) => SafeArea(
            top: false,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * .76,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Chi tiêu ${category.label}',
                                style: Theme.of(context).textTheme.titleLarge,
                              ),
                            ),
                            IconButton(
                              tooltip: 'Đóng',
                              onPressed: () => Navigator.pop(context),
                              icon: const Icon(Icons.close),
                            ),
                          ],
                        ),
                        Text(
                          '${matches.length} khoản chi · tháng ${_month.month}/${_month.year}',
                          style: const TextStyle(color: AppColors.muted),
                        ),
                        const SizedBox(height: 10),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: AppColors.background,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('Tổng chi'),
                              Text(
                                _money(total),
                                style: const TextStyle(
                                  fontSize: 22,
                                  fontWeight: FontWeight.w800,
                                  color: _red,
                                ),
                              ),
                              if (limit != null) ...[
                                Text('Hạn mức: ${_money(limit)}'),
                                Text(
                                  total > limit
                                      ? 'Vượt ${_money(total - limit)}'
                                      : total == limit
                                      ? 'Đã hết hạn mức (còn 0 đ)'
                                      : 'Còn ${_money(limit - total)}',
                                  style: TextStyle(
                                    color: total >= limit ? _red : _green,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                if (insights != null)
                                  BudgetDailyHint(insights: insights),
                                if (insights != null &&
                                    insights.projectedOverLimit)
                                  Text(
                                    'Nếu giữ nhịp chi hiện tại: khoảng ${_money(insights.projectedSpending!)} cuối tháng (tham khảo).',
                                    style: const TextStyle(
                                      color: AppColors.muted,
                                      fontSize: 12,
                                    ),
                                  ),
                              ] else
                                const Text('Chưa đặt hạn mức'),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  Flexible(
                    child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                      stream: wallets,
                      builder: (context, snapshot) {
                        final names = <String, String>{
                          for (final doc
                              in snapshot.data?.docs ??
                                  <
                                    QueryDocumentSnapshot<Map<String, dynamic>>
                                  >[])
                            doc.id: doc.data()['name'] as String? ?? 'Ví',
                        };
                        return ListView.separated(
                          shrinkWrap: true,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          itemCount: matches.length,
                          separatorBuilder: (_, _) => const Divider(height: 1),
                          itemBuilder: (context, index) {
                            final doc = matches[index];
                            final data = doc.data();
                            final date = transactionEffectiveDate(data);
                            final note = data['note'] as String? ?? '';
                            return ListTile(
                              leading: Icon(category.icon, color: _blue),
                              title: Text(
                                _money((data['amount'] as num).toInt()),
                                style: const TextStyle(
                                  color: _red,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              subtitle: Text(
                                [
                                  if (date != null)
                                    '${date.day}/${date.month}/${date.year}',
                                  names[data['walletId']] ?? 'Ví chưa tải',
                                  if (note.isNotEmpty) note,
                                ].join(' · '),
                              ),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: () => Navigator.pop(context, doc),
                            );
                          },
                        );
                      },
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                    child: FilledButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Đóng'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
    if (!mounted || selected == null) return;
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => EditTransactionScreen(
          transactionId: selected.id,
          initialData: selected.data(),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (FirebaseAuth.instance.currentUser == null) {
      return const Scaffold(body: Center(child: Text('Vui lòng đăng nhập')));
    }

    final catalog = CategoryScope.of(context);
    final catalogReady = CategoryScope.available(context);
    return Scaffold(
      backgroundColor: _background,
      appBar: AppBar(
        backgroundColor: _background,
        surfaceTintColor: Colors.transparent,
        title: const Text(
          'Ngân sách',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
        actions: [
          IconButton(
            tooltip: 'Quản lý danh mục',
            icon: const Icon(Icons.category_outlined),
            onPressed: _saving
                ? null
                : () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const CategoryManagementScreen(),
                    ),
                  ),
          ),
        ],
      ),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        key: ValueKey((BudgetService.monthKey(_month), _loadRevision)),
        stream: _budgetStream ??= _service.watchBudgets(_month),
        builder: (context, budgetsSnapshot) {
          if (budgetsSnapshot.hasError) {
            return _loadState(error: 'Không thể tải ngân sách. Hãy thử lại.');
          }
          if (!budgetsSnapshot.hasData) {
            return _loadState();
          }

          final limits = <String, int>{};
          for (final doc in budgetsSnapshot.data!.docs) {
            final data = doc.data();
            final key = data['categoryKey'];
            final limit = data['limit'];
            if (key is String && limit is int && limit > 0) {
              limits[key] = limit;
            }
          }

          return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            key: ValueKey((BudgetService.monthKey(_month), _loadRevision)),
            stream: _transactionStream ??= _service.watchTransactions(_month),
            builder: (context, transactionsSnapshot) {
              if (transactionsSnapshot.hasError) {
                return _loadState(
                  error: 'Không thể tải giao dịch trong tháng.',
                );
              }
              if (!transactionsSnapshot.hasData) {
                return _loadState();
              }

              final monthStart = DateTime(_month.year, _month.month);
              final monthEnd = DateTime(_month.year, _month.month + 1);
              final monthDocs = transactionsSnapshot.data!.docs
                  .where(
                    (doc) =>
                        transactionInPeriod(doc.data(), monthStart, monthEnd),
                  )
                  .toList();
              final spending = <String, int>{};
              for (final doc in monthDocs) {
                final data = doc.data();
                if (data['type'] != 'expense' || data['amount'] is! num) {
                  continue;
                }
                final key = CategoryCatalog.budgetKey(
                  data['category'] as String? ?? '',
                );
                spending[key] =
                    (spending[key] ?? 0) + (data['amount'] as num).toInt();
              }

              final overview = BudgetOverview.calculate(limits, spending);
              final ordered = _categoriesFor(catalog, includeArchived: true)
                  .where(
                    (c) =>
                        catalog.find(c.key)?.archived != true ||
                        limits.containsKey(c.key) ||
                        (spending[c.key] ?? 0) > 0,
                  )
                  .toList();
              for (final key in {...spending.keys, ...limits.keys}) {
                if (!ordered.any((c) => c.key == key)) {
                  ordered.add(
                    _BudgetCategory(
                      key,
                      catalog.label(CategoryCatalog.transactionCategory(key)),
                      Icons.category_outlined,
                    ),
                  );
                }
              }
              final today = DateTime.now();
              BudgetStatus status(_BudgetCategory category) =>
                  BudgetPlanning.status(
                    limits[category.key],
                    spending[category.key] ?? 0,
                  );
              bool needsReview(_BudgetCategory category) =>
                  BudgetPlanning.needsLimitAttention(status(category));
              int rank(_BudgetCategory category) => BudgetPlanning.reviewRank(
                status(category),
                projectedRisk: false,
              );
              ordered.sort((a, b) {
                final order = rank(a).compareTo(rank(b));
                if (order != 0) return order;
                final spendOrder = (spending[b.key] ?? 0).compareTo(
                  spending[a.key] ?? 0,
                );
                return spendOrder != 0
                    ? spendOrder
                    : a.label.compareTo(b.label);
              });
              final attention = BudgetPlanning.limitAttentionCount(
                limits,
                spending,
              );
              final unplanned = ordered
                  .where((c) => status(c) == BudgetStatus.unplanned)
                  .length;
              final planned = ordered
                  .where((c) => limits.containsKey(c.key))
                  .length;
              final visible = ordered
                  .where(
                    (c) => switch (_filter) {
                      1 => needsReview(c),
                      2 => limits.containsKey(c.key),
                      3 => !limits.containsKey(c.key),
                      4 => status(c) == BudgetStatus.unplanned,
                      _ => true,
                    },
                  )
                  .toList();
              final cached =
                  budgetsSnapshot.data!.metadata.isFromCache ||
                  transactionsSnapshot.data!.metadata.isFromCache;
              final pending =
                  budgetsSnapshot.data!.metadata.hasPendingWrites ||
                  transactionsSnapshot.data!.metadata.hasPendingWrites;

              return ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
                children: [
                  _monthPicker(),
                  if (!_isCurrentMonth)
                    Align(
                      alignment: Alignment.center,
                      child: TextButton.icon(
                        onPressed: _saving
                            ? null
                            : () => _selectMonth(DateTime.now()),
                        icon: const Icon(Icons.today_outlined),
                        label: const Text('Về tháng hiện tại'),
                      ),
                    ),
                  const SizedBox(height: 16),
                  if (_saving) const LinearProgressIndicator(),
                  if (cached || pending) ...[
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Text(
                        pending ? 'Có thay đổi đang chờ đồng bộ.' : 'Đang xem dữ liệu lưu trên máy; có thể chưa cập nhật.',
                        style: const TextStyle(
                          color: AppColors.muted,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ],
                  _summaryCard(overview),
                  const SizedBox(height: 10),
                  if (attention > 0) ...[
                    Card(
                      margin: EdgeInsets.zero,
                      child: ListTile(
                        leading: const Icon(
                          Icons.info_outline,
                          color: AppColors.warning,
                        ),
                        title: Text(
                          '$attention danh mục cần chú ý',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        subtitle: const Text(
                          'Sắp hết (từ 80%), đã hết hoặc đã vượt hạn mức',
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => setState(() => _filter = 1),
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],
                  if (unplanned > 0) ...[
                    Card(
                      margin: EdgeInsets.zero,
                      child: ListTile(
                        leading: const Icon(
                          Icons.playlist_add_outlined,
                          color: AppColors.warning,
                        ),
                        title: Text(
                          '$unplanned danh mục đã chi nhưng chưa đặt hạn mức',
                        ),
                        subtitle: const Text(
                          'Đặt hạn mức nếu muốn theo dõi các khoản này.',
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => setState(() => _filter = 4),
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],
                  OutlinedButton.icon(
                    onPressed:
                        _saving ||
                            !catalogReady ||
                            (_month.year == 2000 && _month.month == 1)
                        ? null
                        : _copyPrevious,
                    icon: const Icon(Icons.copy_all_outlined),
                    label: const Text('Dùng hạn mức tháng trước'),
                  ),
                  const SizedBox(height: 20),
                  const Text(
                    'Ngân sách theo danh mục',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                  ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: _saving || !catalogReady
                          ? null
                          : () async {
                              await createCategory(context, 'expense');
                            },
                      icon: const Icon(Icons.add_circle_outline),
                      label: const Text('Tạo danh mục cá nhân'),
                    ),
                  ),
                  if (!catalogReady)
                    const Text(
                      'Đang chờ đồng bộ danh mục.',
                      style: TextStyle(color: AppColors.muted, fontSize: 12),
                    ),
                  const Text(
                    'Số đã chi tự động tính từ giao dịch trong tháng.',
                    style: TextStyle(color: AppColors.muted, fontSize: 12),
                  ),
                  if (_isCurrentMonth) ...[
                    const SizedBox(height: 4),
                    Text(
                      'Gợi ý/ngày = tiền còn lại chia cho ${DateTime(today.year, today.month + 1, 0).day - today.day + 1} ngày còn lại (kể cả hôm nay).',
                      style: const TextStyle(
                        color: AppColors.muted,
                        fontSize: 12,
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      for (final entry in [
                        'Tất cả (${ordered.length})',
                        'Cần chú ý ($attention)',
                        'Đã đặt ($planned)',
                        'Chưa đặt (${ordered.length - planned})',
                        if (unplanned > 0 || _filter == 4)
                          'Chi chưa đặt ($unplanned)',
                      ].asMap().entries)
                        ChoiceChip(
                          label: Text(entry.value),
                          selected: _filter == entry.key,
                          onSelected: (_) =>
                              setState(() => _filter = entry.key),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (visible.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        children: [
                          Icon(
                            _filter == 1
                                ? Icons.check_circle_outline
                                : Icons.category_outlined,
                            color: AppColors.muted,
                            size: 32,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            _filter == 1
                                ? 'Chưa có mục cần chú ý theo dữ liệu hiện có.'
                                : 'Không có danh mục phù hợp.',
                            textAlign: TextAlign.center,
                          ),
                          TextButton(
                            onPressed: () => setState(() => _filter = 0),
                            child: const Text('Xem tất cả danh mục'),
                          ),
                        ],
                      ),
                    ),
                  for (final category in visible) ...[
                    _categoryCard(
                      category,
                      limit: limits[category.key],
                      spent: spending[category.key] ?? 0,
                      today: today,
                      onDetails: () => _showExpenses(
                        category,
                        monthDocs,
                        limits[category.key],
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],
                  const SizedBox(height: 8),
                  const Text(
                    'Hạn mức là kế hoạch, không phải số dư ví. Chi tiêu tính theo ngày tạo giao dịch.',
                    style: TextStyle(color: AppColors.muted, fontSize: 12),
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }

  Widget _monthPicker() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          IconButton(
            tooltip: 'Tháng trước',
            onPressed: _saving || (_month.year == 2000 && _month.month == 1)
                ? null
                : () => _moveMonth(-1),
            icon: const Icon(Icons.chevron_left),
          ),
          Expanded(
            child: Text(
              'Ngân sách tháng ${_month.month.toString().padLeft(2, '0')}/${_month.year}',
              textAlign: TextAlign.center,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
          IconButton(
            tooltip: 'Tháng sau',
            onPressed: _saving || (_month.year == 2099 && _month.month == 12)
                ? null
                : () => _moveMonth(1),
            icon: const Icon(Icons.chevron_right),
          ),
        ],
      ),
    );
  }

  void _showBreakdown(BudgetOverview overview) {
    final insights = overview.totalLimit > 0
        ? BudgetInsights.calculate(
            limit: overview.totalLimit,
            spent: overview.usedWithLimit,
            month: _month,
            today: DateTime.now(),
          )
        : null;
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Chi tiết ngân sách'),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Tổng chi tháng: ${_money(overview.usedWithLimit + overview.unbudgetedSpending)}',
            ),
            const SizedBox(height: 8),
            Text('Chi ở mục đã đặt: ${_money(overview.usedWithLimit)}'),
            Text('Chi ở mục chưa đặt: ${_money(overview.unbudgetedSpending)}'),
            const Divider(),
            Text(
              'Còn ở các mục chưa hết: ${_money(overview.remainingInCategories)}',
            ),
            Text('Tổng vượt từng mục: ${_money(overview.overage)}'),
            Text(
              '${overview.overCount} mục vượt · ${overview.atLimitCount} mục hết hạn mức',
            ),
            if (overview.overCount == 0 &&
                overview.unbudgetedSpending == 0 &&
                insights != null &&
                insights.dailyAllowance != null) ...[
              const Divider(),
              Text(
                'Gợi ý chi thêm theo tổng: ${_money(insights.dailyAllowance!)} / ngày trong ${insights.daysRemaining} ngày còn lại. Vẫn cần xem hạn mức riêng của từng danh mục.',
              ),
            ],
            if (insights != null && insights.projectedOverLimit) ...[
              const Divider(),
              Text(
                'Ước tính cuối tháng ở các mục đã đặt: ${_money(insights.projectedSpending!)}. Đây là phép ngoại suy từ chi tiêu đã ghi nhận, không phải dự đoán chắc chắn.',
              ),
            ],
            const SizedBox(height: 12),
            const Text(
              'Gợi ý chi thêm mỗi ngày = (hạn mức − đã chi) chia cho số ngày còn lại, kể cả hôm nay; làm tròn xuống. Nếu hết hoặc vượt hạn mức, gợi ý là 0 đ. Chỉ áp dụng cho tháng hiện tại.',
            ),
            const SizedBox(height: 8),
            const Text(
              'Cần chú ý: đã sử dụng từ 80% hạn mức. Chi chưa có hạn mức được nhắc riêng. Dự báo từ ngày thứ 5 chỉ để tham khảo, không dùng để phân loại cảnh báo.',
            ),
            const SizedBox(height: 8),
            const Text(
              'Còn theo tổng hạn mức = tổng hạn mức trừ chi ở các mục đã đặt. Không phải số dư ví hoặc số tiền chắc chắn có thể chi.',
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Đóng'),
          ),
        ],
      ),
    );
  }

  Widget _summaryCard(BudgetOverview overview) {
    final totalLimit = overview.totalLimit;
    final used = overview.usedWithLimit;
    final remaining = overview.netRemaining;
    final hasBudget = totalLimit > 0;
    return Container(
      decoration: BoxDecoration(
        gradient: const LinearGradient(colors: [AppColors.deepBlue, _blue]),
        borderRadius: BorderRadius.circular(22),
      ),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'TỔNG HẠN MỨC',
            style: TextStyle(
              color: Color(0xFFDCE4FF),
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            hasBudget ? _money(totalLimit) : 'Chưa đặt ngân sách',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 24,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            'Tổng chi tháng: ${_money(used + overview.unbudgetedSpending)}',
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w600,
            ),
          ),
          if (hasBudget) ...[
            const SizedBox(height: 6),
            Text(
              'Chi ở mục đã đặt: ${_money(used)}',
              style: const TextStyle(color: Color(0xFFDCE4FF), fontSize: 13),
            ),
            const SizedBox(height: 6),
            Text(
              '${remaining < 0 ? 'Vượt tổng hạn mức' : 'Còn theo tổng hạn mức'}: ${_money(remaining.abs())}',
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w700,
                fontSize: 16,
              ),
            ),
            const SizedBox(height: 12),
            LinearProgressIndicator(
              value: (used / totalLimit).clamp(0.0, 1.0).toDouble(),
              minHeight: 8,
              borderRadius: BorderRadius.circular(12),
              color: remaining < 0 ? const Color(0xFFFFB4B4) : Colors.white,
              backgroundColor: const Color(0xFF7287DA),
            ),
          ],
          if (overview.unbudgetedSpending > 0) ...[
            const SizedBox(height: 8),
            Text(
              'Chi chưa có hạn mức: ${_money(overview.unbudgetedSpending)}',
              style: const TextStyle(color: Color(0xFFFFDE94)),
            ),
          ],
          if (overview.overCount > 0 || overview.atLimitCount > 0) ...[
            const SizedBox(height: 8),
            Text(
              '${overview.overCount} mục vượt · ${overview.atLimitCount} mục hết hạn mức',
              style: const TextStyle(
                color: Color(0xFFFFDE94),
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              style: TextButton.styleFrom(foregroundColor: Colors.white),
              onPressed: () => _showBreakdown(overview),
              icon: const Icon(Icons.info_outline, size: 18),
              label: const Text('Xem cách tính'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _categoryCard(
    _BudgetCategory category, {
    required int? limit,
    required int spent,
    required DateTime today,
    required VoidCallback onDetails,
  }) {
    final ratio = limit == null ? 0.0 : spent / limit;
    final isOver = limit != null && spent > limit;
    final isAtLimit = limit != null && spent == limit;
    final isNear = BudgetPlanning.status(limit, spent) == BudgetStatus.near;
    final insights = limit == null
        ? null
        : BudgetInsights.calculate(
            limit: limit,
            spent: spent,
            month: _month,
            today: today,
          );

    final statusColor = isOver || isAtLimit
        ? _red
        : isNear
        ? AppColors.warning
        : _green;
    final status = isOver
        ? 'Đã vượt ngân sách'
        : isAtLimit
        ? 'Đã dùng hết ngân sách'
        : isNear
        ? 'Sắp hết ngân sách'
        : 'Trong hạn mức';
    final String? warning = isOver
        ? 'Đã vượt ${_money(spent - limit)} so với hạn mức.'
        : isAtLimit
        ? 'Bạn đã dùng hết hạn mức danh mục này.'
        : null;

    return Card(
      margin: EdgeInsets.zero,
      color: Colors.white,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  backgroundColor: AppColors.primarySoft,
                  child: Icon(category.icon, color: _blue),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        category.label,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 15,
                        ),
                      ),
                      Text(
                        limit == null
                            ? 'Chưa đặt hạn mức • Đã chi ${_money(spent)}'
                            : 'Đã chi ${_money(spent)} / ${_money(limit)}',
                        style: const TextStyle(
                          color: AppColors.muted,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                if (CategoryCatalog.isBudgetKey(category.key))
                  IconButton(
                    tooltip: limit == null ? 'Đặt ngân sách' : 'Sửa ngân sách',
                    onPressed: _saving
                        ? null
                        : () => _editBudget(category, limit, spent),
                    icon: Icon(
                      limit == null
                          ? Icons.add_circle_outline
                          : Icons.edit_outlined,
                      color: _blue,
                    ),
                  ),
              ],
            ),
            if (limit != null) ...[
              const SizedBox(height: 8),
              LinearProgressIndicator(
                value: ratio.clamp(0.0, 1.0).toDouble(),
                minHeight: 8,
                borderRadius: BorderRadius.circular(12),
                color: statusColor,
                backgroundColor: const Color(0xFFE8ECF5),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Icon(Icons.circle, size: 9, color: statusColor),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      status,
                      style: TextStyle(color: statusColor, fontSize: 12),
                    ),
                  ),
                  Text(
                    BudgetOverview.usageLabel(spent, limit),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ],
              ),
              if (insights != null && insights.remaining > 0) ...[
                const SizedBox(height: 4),
                Text(
                  'Còn ${_money(insights.remaining)}',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ],
              if (insights != null) BudgetDailyHint(insights: insights),
              if (warning != null) ...[
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: 0.09),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.info_outline, color: statusColor, size: 18),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          warning,
                          style: TextStyle(color: statusColor, fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
            if (!CategoryCatalog.isBudgetKey(category.key))
              const Text(
                'Danh mục ngoài bộ danh mục ngân sách hiện tại.',
                style: TextStyle(color: AppColors.muted, fontSize: 12),
              ),
            if (spent > 0)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: onDetails,
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  icon: const Icon(Icons.receipt_long_outlined),
                  label: const Text('Xem khoản chi'),
                ),
              ),
            if (limit == null && spent > 0) ...[
              const SizedBox(height: 10),
              const Text(
                'Chưa có hạn mức cho khoản chi này.',
                style: TextStyle(color: AppColors.warning, fontSize: 12),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _BudgetEditorDialog extends StatefulWidget {
  const _BudgetEditorDialog({
    required this.categoryName,
    required this.currentLimit,
    required this.spent,
    required this.month,
  });

  final String categoryName;
  final int? currentLimit;
  final int spent;
  final DateTime month;

  @override
  State<_BudgetEditorDialog> createState() => _BudgetEditorDialogState();
}

class _BudgetEditorDialogState extends State<_BudgetEditorDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(
      text: widget.currentLimit == null
          ? ''
          : formatReceiptMoney(widget.currentLimit!),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Ngân sách ${widget.categoryName}'),
      scrollable: true,
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Đã chi khi mở hộp thoại: ${formatReceiptMoney(widget.spent)} đ',
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _controller,
              onChanged: (_) => setState(() {}),
              autofocus: true,
              keyboardType: TextInputType.number,
              inputFormatters: [ReceiptMoneyFormatter()],
              decoration: const InputDecoration(
                labelText: 'Hạn mức (VND)',
                hintText: 'Ví dụ: 500.000',
              ),
              validator: (value) {
                final amount = int.tryParse((value ?? '').replaceAll('.', ''));
                if (amount == null || amount < 1000 || amount > 999999999999) {
                  return 'Nhập từ 1.000 đến 999.999.999.999đ';
                }
                return null;
              },
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 6,
              children: [
                for (final amount in [100000, 500000, 1000000, 2000000])
                  ActionChip(
                    label: Text('${formatReceiptMoney(amount)} đ'),
                    onPressed: () => setState(() {
                      _controller.text = formatReceiptMoney(amount);
                      _controller.selection = TextSelection.collapsed(
                        offset: _controller.text.length,
                      );
                    }),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Builder(
              builder: (context) {
                final amount = int.tryParse(
                  _controller.text.replaceAll('.', ''),
                );
                if (amount == null || amount < 1000 || amount > 999999999999) {
                  return const Text('Nhập hạn mức hoặc chọn mức nhanh.');
                }
                final delta = amount - widget.spent;
                final insights = BudgetInsights.calculate(
                  limit: amount,
                  spent: widget.spent,
                  month: widget.month,
                  today: DateTime.now(),
                );
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      delta < 0
                          ? 'Vượt ${formatReceiptMoney(delta.abs())} đ nếu lưu hạn mức này.'
                          : delta == 0
                          ? 'Đã dùng hết hạn mức nếu lưu.'
                          : 'Còn ${formatReceiptMoney(delta)} đ theo hạn mức mới.',
                      style: TextStyle(
                        color: delta < 0
                            ? AppColors.expense
                            : delta == 0
                            ? AppColors.warning
                            : AppColors.income,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    BudgetDailyHint(
                      insights: insights,
                      label: 'Nếu lưu, gợi ý chi thêm',
                    ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
      actions: [
        if (widget.currentLimit != null)
          TextButton(
            onPressed: () => Navigator.pop(context, 0),
            child: const Text(
              'Bỏ hạn mức',
              style: TextStyle(color: AppColors.expense),
            ),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Hủy'),
        ),
        FilledButton(
          onPressed: () {
            if (_formKey.currentState?.validate() != true) return;
            Navigator.pop(
              context,
              int.parse(_controller.text.replaceAll('.', '')),
            );
          },
          child: const Text('Lưu hạn mức'),
        ),
      ],
    );
  }
}
