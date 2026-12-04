import '../widgets/category_scope.dart';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../services/transaction_maintenance_service.dart';
import '../theme/app_theme.dart';
import '../utils/receipt_details.dart' show ReceiptDetailsParser;
import 'edit_transaction_screen.dart';

class TransactionHistoryScreen extends StatefulWidget {
  const TransactionHistoryScreen({super.key});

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

  String _query = '';
  String _filter = 'all';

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
        .snapshots();
    return Scaffold(
      appBar: AppBar(title: const Text('Lịch sử giao dịch')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  onChanged: (value) => setState(() => _query = value.trim()),
                  decoration: const InputDecoration(
                    hintText: 'Tìm danh mục, ghi chú, số tiền',
                    prefixIcon: Icon(Icons.search),
                  ),
                ),
                const SizedBox(height: 10),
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
                        onSelected: (_) => setState(() => _filter = entry.key),
                      ),
                  ],
                ),
              ],
            ),
          ),
          Expanded(
            child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: stream,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return const Center(
                    child: Text(
                      'Không thể tải lịch sử. Kiểm tra kết nối mạng.',
                    ),
                  );
                }
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final all = snapshot.data!.docs;
                final needle = ReceiptDetailsParser.normalize(_query);
                final docs = all.where((doc) {
                  final data = doc.data();
                  if (_filter != 'all' && data['type'] != _filter) return false;
                  if (needle.isEmpty) return true;
                  final amount = (data['amount'] as num?)?.toInt() ?? 0;
                  final text =
                      '${catalog.label(data['category'] as String? ?? '')} ${data['note'] ?? ''} $amount ${_money(amount)} ${_date(data['createdAt'])}';
                  return ReceiptDetailsParser.normalize(text).contains(needle);
                }).toList();
                if (docs.isEmpty) {
                  return Center(
                    child: Text(
                      all.isEmpty
                          ? 'Chưa có giao dịch nào.'
                          : 'Không tìm thấy giao dịch phù hợp.',
                    ),
                  );
                }
                return ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
                  itemCount: docs.length,
                  itemBuilder: (context, index) {
                    final doc = docs[index];
                    final data = doc.data();
                    final day = _day(data['createdAt']);
                    final firstOfDay =
                        index == 0 ||
                        day != _day(docs[index - 1].data()['createdAt']);
                    final expense = data['type'] == 'expense';
                    final amount = ((data['amount'] as num?) ?? 0).toInt();
                    final busy = _busyIds.contains(doc.id);
                    final tone = expense ? AppColors.expense : AppColors.income;
                    final note = data['note'] as String? ?? '';
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (firstOfDay)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(2, 12, 2, 8),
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
                            padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                CircleAvatar(
                                  backgroundColor: tone.withValues(alpha: 0.10),
                                  foregroundColor: tone,
                                  child: Icon(
                                    expense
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
                                          data['category'] as String? ?? 'Khác',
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
                                        _date(data['createdAt']),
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
                                    if (value == 'edit') {
                                      _edit(doc.id, data);
                                    } else if (value == 'delete') {
                                      _delete(doc.id, data);
                                    }
                                  },
                                  itemBuilder: (_) => const [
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
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
