import '../utils/transaction_dates.dart';
import '../widgets/category_scope.dart';
import '../utils/transaction_view_helpers.dart';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../services/transaction_maintenance_service.dart';
import '../theme/app_theme.dart';
import '../utils/receipt_details.dart' show ReceiptDetailsParser;
import 'edit_transaction_screen.dart';
import 'transaction_screen.dart';

class TransactionHistoryScreen extends StatefulWidget {
  const TransactionHistoryScreen({super.key, this.initialWalletId});
  final String? initialWalletId;

  @override
  State<TransactionHistoryScreen> createState() =>
      _TransactionHistoryScreenState();
}

class _TransactionHistoryScreenState extends State<TransactionHistoryScreen> {
  final Set<String> _busyIds = {};

  String _money(int value) {
    // Tránh lỗi copy nhầm ký tự ở biểu thức chính quy khi dán code.
    final digits = value.abs().toString();
    final chunks = <String>[];
    for (var end = digits.length; end > 0; end -= 3) {
      final start = end < 3 ? 0 : end - 3;
      chunks.insert(0, digits.substring(start, end));
    }
    final formatted = chunks.join('.');
    return '$formatted đ';
  }

  String _date(dynamic value) {
    if (value is! Timestamp) return 'Không rõ thời gian';
    final dt = value.toDate();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(dt.day)}/${two(dt.month)}/${dt.year} '
        '${two(dt.hour)}:${two(dt.minute)}';
  }

  void _notify(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  void _newEntry({Map<String, dynamic>? template}) {
    final catalog = CategoryScope.of(context);
    final category = template == null
        ? (_categoryFilter.isEmpty ? null : _categoryFilter)
        : template['category'] as String?;
    final type = template != null
        ? (template['type'] == 'income' ? 'income' : 'expense')
        : EntryInput.preferredType(
            _filter,
            incomeCategory: catalog.choices('income').contains(category),
            expenseCategory: catalog.choices('expense').contains(category),
          );
    final usableCategory =
        category != null && catalog.choices(type).contains(category)
        ? category
        : null;
    if (category != null && usableCategory == null) {
      _notify(
        'Danh mục này không phù hợp hoặc đã lưu trữ. Hãy chọn danh mục đang sử dụng.',
      );
    }
    Navigator.of(context).push(
      MaterialPageRoute<bool>(
        builder: (_) => TransactionScreen(
          initialWalletId:
              (template?['walletId'] as String?) ??
              (_walletFilter.isEmpty ? null : _walletFilter),
          initialType: type,
          initialCategory: category,
        ),
      ),
    );
  }

  Future<void> _edit(String id, Map<String, dynamic> data) async {
    final changed = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            EditTransactionScreen(transactionId: id, initialData: data),
      ),
    );
    if (changed == true) _notify('Đã cập nhật giao dịch và số dư ví.');
  }

  Future<void> _delete(String id, Map<String, dynamic> data) async {
    final isExpense = data['type'] == 'expense';
    final amount = ((data['amount'] as num?) ?? 0).toInt();
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Xóa giao dịch?'),
        content: Text(
          '${isExpense ? 'Khoản chi' : 'Khoản thu'} '
          '${_money(amount)} sẽ bị xóa. '
          'Số dư ví sẽ được tính lại. Bạn có chắc chắn không?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Hủy'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Xóa'),
          ),
        ],
      ),
    );
    if (!mounted || confirm != true) return;
    setState(() => _busyIds.add(id));
    try {
      await TransactionMaintenanceService().deleteTransaction(id);
      _notify('Đã xóa giao dịch và cập nhật số dư ví.');
    } catch (error) {
      _notify('Xóa giao dịch thất bại: $error');
    } finally {
      if (mounted) setState(() => _busyIds.remove(id));
    }
  }

  Stream<QuerySnapshot<Map<String, dynamic>>>? _historyStream;

  final _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _clearFilters() {
    _searchController.clear();
    setState(() {
      _query = '';
      _filter = 'all';
      _walletFilter = '';
      _categoryFilter = '';
      _monthFilter = '';
      _dayFilter = '';
    });
  }

  String _filter = 'all';
  late String _walletFilter = widget.initialWalletId ?? '';
  String _categoryFilter = '';
  String _monthFilter = '';
  String _dayFilter = '';
  Stream<QuerySnapshot<Map<String, dynamic>>>? _walletStream;

  Future<void> _chooseFilters(
    Map<String, String> wallets,
    Map<String, String> categories,
    List<String> months,
  ) async {
    var wallet = _walletFilter;
    var category = _categoryFilter;
    var month = _monthFilter;
    var day = _dayFilter;
    final applied = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, update) {
          Widget picker(
            String label,
            String value,
            Map<String, String> choices,
            ValueChanged<String> change,
          ) => DropdownButtonFormField<String>(
            key: ValueKey('$label-$value'),
            initialValue: value,
            isExpanded: true,
            decoration: InputDecoration(labelText: label),
            items: [
              for (final entry in choices.entries)
                DropdownMenuItem(
                  value: entry.key,
                  child: Text(entry.value, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: (v) {
              if (v != null) {
                update(() => change(v));
              }
            },
          );
          return AlertDialog(
            title: const Text('Lọc giao dịch'),
            scrollable: true,
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                picker('Ví', wallet, {
                  '': 'Tất cả ví',
                  ...wallets,
                  if (wallet.isNotEmpty && !wallets.containsKey(wallet))
                    wallet: 'Ví chưa tải',
                }, (v) => wallet = v),
                const SizedBox(height: 12),
                picker('Danh mục', category, {
                  '': 'Tất cả danh mục',
                  ...categories,
                  if (category.isNotEmpty && !categories.containsKey(category))
                    category: 'Danh mục chưa tải',
                }, (v) => category = v),
                const SizedBox(height: 12),
                picker(
                  'Tháng',
                  month,
                  {
                    '': 'Tất cả thời gian',
                    for (final key in months)
                      key: '${key.substring(5)}/${key.substring(0, 4)}',
                    if (month.isNotEmpty && !months.contains(month))
                      month: month,
                  },
                  (v) {
                    month = v;
                    day = '';
                  },
                ),
                if (day.isNotEmpty)
                  TextButton.icon(
                    onPressed: () => update(() => day = ''),
                    icon: const Icon(Icons.close),
                    label: const Text('Bỏ lọc ngày hiện tại'),
                  ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => update(() {
                  wallet = '';
                  category = '';
                  month = '';
                  day = '';
                }),
                child: const Text('Xóa lọc'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('Hủy'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('Áp dụng'),
              ),
            ],
          );
        },
      ),
    );
    if (mounted && applied == true) {
      setState(() {
        _walletFilter = wallet;
        _categoryFilter = category;
        _monthFilter = month;
        _dayFilter = day;
      });
    }
  }

  String _day(dynamic value) {
    if (value is! Timestamp) return 'Không rõ ngày';
    final dt = value.toDate();
    return '${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}/${dt.year}';
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      return const Scaffold(body: Center(child: Text('Vui lòng đăng nhập')));
    }
    final catalog = CategoryScope.of(context);
    final stream = _historyStream ??= FirebaseFirestore.instance
        .collection('users')
        .doc(user.uid)
        .collection('transactions')
        .orderBy('createdAt', descending: true)
        .snapshots(includeMetadataChanges: true);
    final walletStream = _walletStream ??= FirebaseFirestore.instance
        .collection('users')
        .doc(user.uid)
        .collection('wallets')
        .snapshots(includeMetadataChanges: true);
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.initialWalletId == null
              ? 'Lịch sử giao dịch'
              : 'Giao dịch theo ví',
        ),
        actions: [
          IconButton(
            tooltip: 'Thêm giao dịch (ngày hiện tại)',
            onPressed: () => _newEntry(),
            icon: const Icon(Icons.add_circle_outline),
          ),
        ],
      ),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: walletStream,
        builder: (context, walletSnapshot) {
          final walletBalances = <String, int>{
            for (final doc
                in walletSnapshot.data?.docs ??
                    <QueryDocumentSnapshot<Map<String, dynamic>>>[])
              if (doc.data()['balance'] is num)
                doc.id: (doc.data()['balance'] as num).toInt(),
          };
          final archivedIds = <String>{
            for (final doc
                in walletSnapshot.data?.docs ??
                    <QueryDocumentSnapshot<Map<String, dynamic>>>[])
              if (doc.data()['archived'] == true) doc.id,
          };
          final walletNames = <String, String>{
            for (final doc
                in walletSnapshot.data?.docs ??
                    <QueryDocumentSnapshot<Map<String, dynamic>>>[])
              doc.id:
                  '${doc.data()['name'] ?? 'Ví'}${archivedIds.contains(doc.id) ? ' (lưu trữ)' : ''}',
          };
          return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: stream,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return const Center(
                  child: Text('Không thể tải lịch sử. Kiểm tra kết nối mạng.'),
                );
              }
              if (!snapshot.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              final all = snapshot.data!.docs;
              final categoryNames = <String, String>{};
              final months = <String>{HistoryFilter.monthKey(DateTime.now())};
              for (final doc in all) {
                final data = doc.data();
                final category = data['category'] as String? ?? '';
                if (category.isNotEmpty) {
                  categoryNames[category] = catalog.label(category);
                }
                final date = transactionEffectiveTimestamp(data);
                if (date is Timestamp) {
                  months.add(HistoryFilter.monthKey(date.toDate()));
                }
              }
              final monthOptions = months.toList()
                ..sort((a, b) => b.compareTo(a));
              final filter = HistoryFilter(
                walletId: _walletFilter,
                category: _categoryFilter,
                month: _monthFilter,
                day: _dayFilter,
                type: _filter,
              );
              final needle = ReceiptDetailsParser.normalize(_query);
              final docs =
                  all.where((doc) {
                    final data = doc.data();
                    final date = transactionEffectiveTimestamp(data);
                    if (!filter.matches(
                      wallet: data['walletId'] as String? ?? '',
                      categoryId: data['category'] as String? ?? '',
                      transactionType: data['type'] as String? ?? '',
                      date: date is Timestamp ? date.toDate() : null,
                    )) {
                      return false;
                    }
                    if (needle.isEmpty) {
                      return true;
                    }
                    final amount = (data['amount'] as num?)?.toInt() ?? 0;
                    final text =
                        '${catalog.label(data['category'] as String? ?? '')} ${walletNames[data['walletId']] ?? ''} ${data['note'] ?? ''} $amount ${_money(amount)} ${_date(date)}';
                    return ReceiptDetailsParser.normalize(text)
                        .contains(needle);
                  }).toList()..sort((a, b) {
                    final av =
                        transactionEffectiveTimestamp(a.data())
                            ?.millisecondsSinceEpoch ??
                        0;
                    final bv =
                        transactionEffectiveTimestamp(b.data())
                            ?.millisecondsSinceEpoch ??
                        0;
                    final byDate = bv.compareTo(av);
                    if (byDate != 0) {
                      return byDate;
                    }
                    final ac = a.data()['createdAt'];
                    final bc = b.data()['createdAt'];
                    return ac is Timestamp && bc is Timestamp
                        ? bc.compareTo(ac)
                        : a.id.compareTo(b.id);
                  });
              var totalIncome = 0;
              var totalExpense = 0;
              for (final doc in docs) {
                final data = doc.data();
                final amount = (data['amount'] as num?)?.toInt() ?? 0;
                if (data['type'] == 'income') {
                  totalIncome += amount;
                } else if (data['type'] == 'expense') {
                  totalExpense += amount;
                }
              }
              final activeFilters = [
                _walletFilter,
                _categoryFilter,
                _monthFilter,
                _dayFilter,
              ].where((v) => v.isNotEmpty).length;
              return Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _searchController,
                                onChanged: (value) =>
                                    setState(() => _query = value.trim()),
                                decoration: InputDecoration(
                                  hintText: 'Tìm giao dịch, tên ví...',
                                  prefixIcon: const Icon(Icons.search),
                                  suffixIcon: _query.isEmpty
                                      ? null
                                      : IconButton(
                                          tooltip: 'Xóa tìm kiếm',
                                          icon: const Icon(Icons.close),
                                          onPressed: () {
                                            _searchController.clear();
                                            setState(() => _query = '');
                                          },
                                        ),
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: 'Lọc theo ví, danh mục, tháng',
                              onPressed: () => _chooseFilters(
                                walletNames,
                                categoryNames,
                                monthOptions,
                              ),
                              icon: Icon(
                                activeFilters > 0
                                    ? Icons.filter_alt
                                    : Icons.filter_alt_outlined,
                                color: AppColors.primary,
                              ),
                            ),
                          ],
                        ),
                        if (MediaQuery.viewInsetsOf(context).bottom == 0)
                          Wrap(
                            spacing: 8,
                            children: [
                              TextButton.icon(
                                onPressed: () => setState(() {
                                  final today = HistoryFilter.dayKey(
                                    DateTime.now(),
                                  );
                                  _dayFilter = _dayFilter == today ? '' : today;
                                  _monthFilter = '';
                                }),
                                icon: const Icon(
                                  Icons.today_outlined,
                                  size: 17,
                                ),
                                label: Text(
                                  _dayFilter ==
                                          HistoryFilter.dayKey(DateTime.now())
                                      ? 'Bỏ lọc hôm nay'
                                      : 'Hôm nay',
                                ),
                              ),
                              TextButton.icon(
                                onPressed: () => setState(() {
                                  final month = HistoryFilter.monthKey(
                                    DateTime.now(),
                                  );
                                  _monthFilter = _monthFilter == month
                                      ? ''
                                      : month;
                                  _dayFilter = '';
                                }),
                                icon: const Icon(
                                  Icons.calendar_today_outlined,
                                  size: 17,
                                ),
                                label: Text(
                                  _monthFilter ==
                                          HistoryFilter.monthKey(DateTime.now())
                                      ? 'Bỏ lọc tháng này'
                                      : 'Tháng này',
                                ),
                              ),
                            ],
                          ),
                        if (_walletFilter.isNotEmpty &&
                            walletBalances.containsKey(_walletFilter) &&
                            !walletSnapshot.hasError &&
                            walletSnapshot.data?.metadata.isFromCache ==
                                false &&
                            walletSnapshot.data?.metadata.hasPendingWrites ==
                                false)
                          Text(
                            'Số dư hiện tại: ${walletBalances[_walletFilter]! < 0 ? '−' : ''}${_money(walletBalances[_walletFilter]!)}',
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        Wrap(
                          spacing: 8,
                          children: [
                            for (final entry in const {
                              'all': 'Tất cả',
                              'expense': 'Khoản chi',
                              'income': 'Khoản thu',
                            }.entries)
                              ChoiceChip(
                                label: Text(entry.value),
                                selected: _filter == entry.key,
                                onSelected: (_) =>
                                    setState(() => _filter = entry.key),
                              ),
                          ],
                        ),
                        if (activeFilters > 0 &&
                            MediaQuery.viewInsetsOf(context).bottom == 0)
                          Wrap(
                            spacing: 5,
                            runSpacing: 3,
                            children: [
                              if (_walletFilter.isNotEmpty)
                                InputChip(
                                  label: Text(
                                    walletNames[_walletFilter] ?? 'Ví chưa tải',
                                  ),
                                  onDeleted: () =>
                                      setState(() => _walletFilter = ''),
                                ),
                              if (_categoryFilter.isNotEmpty)
                                InputChip(
                                  label: Text(catalog.label(_categoryFilter)),
                                  onDeleted: () =>
                                      setState(() => _categoryFilter = ''),
                                ),
                              if (_dayFilter.isNotEmpty)
                                InputChip(
                                  label: Text(
                                    '${_dayFilter.substring(8)}/${_dayFilter.substring(5, 7)}/${_dayFilter.substring(0, 4)}',
                                  ),
                                  onDeleted: () =>
                                      setState(() => _dayFilter = ''),
                                ),
                              if (_monthFilter.isNotEmpty)
                                InputChip(
                                  label: Text(
                                    '${_monthFilter.substring(5)}/${_monthFilter.substring(0, 4)}',
                                  ),
                                  onDeleted: () =>
                                      setState(() => _monthFilter = ''),
                                ),
                            ],
                          ),
                        if ((activeFilters > 0 ||
                                _query.isNotEmpty ||
                                _filter != 'all') &&
                            MediaQuery.viewInsetsOf(context).bottom == 0)
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton(
                              onPressed: _clearFilters,
                              child: const Text('Đặt lại bộ lọc'),
                            ),
                          ),
                        Text(
                          '${docs.length} giao dịch · Thu ${_money(totalIncome)} · Chi ${_money(totalExpense)}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.muted,
                          ),
                        ),
                        if (snapshot.data!.metadata.isFromCache ||
                            snapshot.data!.metadata.hasPendingWrites)
                          const Text(
                            'Dữ liệu chưa được máy chủ xác nhận đầy đủ.',
                            style: TextStyle(
                              color: AppColors.warning,
                              fontSize: 12,
                            ),
                          ),
                        if (walletSnapshot.hasError)
                          const Text(
                            'Chưa tải được tên ví.',
                            style: TextStyle(
                              color: AppColors.warning,
                              fontSize: 12,
                            ),
                          ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: docs.isEmpty
                        ? Center(
                            child: Text(
                              all.isEmpty
                                  ? 'Chưa có giao dịch nào.'
                                  : 'Không tìm thấy giao dịch phù hợp.',
                            ),
                          )
                        : ListView.builder(
                            padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
                            itemCount: docs.length,
                            itemBuilder: (context, index) {
                              final doc = docs[index];
                              final data = doc.data();
                              final day = _day(
                                transactionEffectiveTimestamp(data),
                              );
                              final firstOfDay =
                                  index == 0 ||
                                  day !=
                                      _day(
                                        transactionEffectiveTimestamp(
                                          docs[index - 1].data(),
                                        ),
                                      );
                              final expense = data['type'] == 'expense';
                              final amount = ((data['amount'] as num?) ?? 0)
                                  .toInt();
                              final busy = _busyIds.contains(doc.id);
                              final tone = expense
                                  ? AppColors.expense
                                  : AppColors.income;
                              final note = data['note'] as String? ?? '';
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  if (firstOfDay)
                                    Padding(
                                      padding: const EdgeInsets.fromLTRB(
                                        2,
                                        12,
                                        2,
                                        8,
                                      ),
                                      child: Text(
                                        day,
                                        style: const TextStyle(
                                          color: AppColors.muted,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                  Card(
                                    child: Padding(
                                      padding: const EdgeInsets.fromLTRB(
                                        12,
                                        10,
                                        4,
                                        10,
                                      ),
                                      child: Row(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          CircleAvatar(
                                            backgroundColor: tone.withValues(
                                              alpha: 0.10,
                                            ),
                                            foregroundColor: tone,
                                            child: Icon(
                                              catalog.find(
                                                        data['category']
                                                                as String? ??
                                                            '',
                                                      ) !=
                                                      null
                                                  ? categoryIcon(
                                                      catalog
                                                          .find(
                                                            data['category']
                                                                    as String? ??
                                                                '',
                                                          )!
                                                          .icon,
                                                    )
                                                  : expense
                                                  ? Icons.north_east
                                                  : Icons.south_west,
                                            ),
                                          ),
                                          const SizedBox(width: 10),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  catalog.label(
                                                    data['category']
                                                            as String? ??
                                                        'Khác',
                                                  ),
                                                  style: const TextStyle(
                                                    fontWeight: FontWeight.w700,
                                                  ),
                                                ),
                                                const SizedBox(height: 4),
                                                Text(
                                                  '${expense ? '−' : '+'}${_money(amount)}',
                                                  style: TextStyle(
                                                    color: tone,
                                                    fontWeight: FontWeight.w700,
                                                    fontSize: 16,
                                                  ),
                                                ),
                                                const SizedBox(height: 3),
                                                Text(
                                                  walletNames[data['walletId']] ??
                                                      'Ví chưa tải',
                                                  style: const TextStyle(
                                                    color: AppColors.muted,
                                                    fontSize: 12,
                                                  ),
                                                ),
                                                if (note.isNotEmpty) ...[
                                                  const SizedBox(height: 4),
                                                  Text(
                                                    note,
                                                    style: const TextStyle(
                                                      color: AppColors.muted,
                                                    ),
                                                  ),
                                                ],
                                                const SizedBox(height: 4),
                                                Text(
                                                  data['occurredAt']
                                                          is Timestamp
                                                      ? 'Ngày ghi nhận: ${_day(transactionEffectiveTimestamp(data))} · Tạo: ${_date(data['createdAt'])}'
                                                      : _date(
                                                          data['createdAt'],
                                                        ),
                                                  style: const TextStyle(
                                                    color: AppColors.muted,
                                                    fontSize: 12,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                          PopupMenuButton<String>(
                                            enabled: !busy,
                                            tooltip: 'Tùy chọn giao dịch',
                                            onSelected: (value) {
                                              if (archivedIds.contains(
                                                data['walletId'],
                                              )) {
                                                _notify(
                                                  'Ví đã lưu trữ. Hãy khôi phục ví trước khi sửa, xóa hoặc ghi giao dịch tương tự.',
                                                );
                                                return;
                                              }
                                              if (value == 'similar') {
                                                _newEntry(template: data);
                                              } else if (value == 'edit') {
                                                _edit(doc.id, data);
                                              } else if (value == 'delete') {
                                                _delete(doc.id, data);
                                              }
                                            },
                                            itemBuilder: (_) => const [
                                              PopupMenuItem(
                                                value: 'similar',
                                                child: Text(
                                                  'Ghi giao dịch tương tự',
                                                ),
                                              ),
                                              PopupMenuItem(
                                                value: 'edit',
                                                child: Text('Sửa giao dịch'),
                                              ),
                                              PopupMenuItem(
                                                value: 'delete',
                                                child: Text('Xóa giao dịch'),
                                              ),
                                            ],
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                ],
                              );
                            },
                          ),
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }
}
