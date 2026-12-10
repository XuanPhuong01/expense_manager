import '../utils/transaction_dates.dart';
import '../utils/wallet_overview.dart';
import '../models/category_model.dart';
import 'edit_transaction_screen.dart';
import 'receipt_scan_screen.dart' show ReceiptMoneyFormatter;
import '../widgets/category_scope.dart';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../services/budget_service.dart';
import '../utils/budget_insights.dart';
import '../theme/app_theme.dart';
import 'transaction_screen.dart';
import 'budget_screen.dart';
import 'statistics_screen.dart';
import 'transaction_history_screen.dart';
import 'category_management_screen.dart';
import 'wallet_management_screen.dart';

// ==========================================
// MAN HINH QUAN LY VI TIEN
// ==========================================

class WalletScreen extends StatefulWidget {
  const WalletScreen({super.key, this.onNavigate});

  final ValueChanged<int>? onNavigate;
  @override
  State<WalletScreen> createState() => _WalletScreenState();
}

class _WalletScreenState extends State<WalletScreen> {
  bool _hideAmounts = false;
  bool _showAllWallets = false;
  String? _streamUid;
  String? _streamMonth;
  Stream<QuerySnapshot<Map<String, dynamic>>>? _walletsStream;
  Stream<QuerySnapshot<Map<String, dynamic>>>? _monthlyStream;
  Stream<QuerySnapshot<Map<String, dynamic>>>? _budgetsStream;

  IconData _walletIcon(String type) => switch (type) {
    'bank' => Icons.account_balance_outlined,
    'savings' => Icons.savings_outlined,
    'ewallet' => Icons.phone_android_outlined,
    _ => Icons.wallet_outlined,
  };

  // Dinh dang so tien: 500000 -> 500.000
  String _formatMoney(int amount) {
    if (_hideAmounts) {
      return '••••';
    }
    return amount.toString().replaceAllMapped(
      RegExp(r'(\d)(?=(\d{3})+$)'),
      (match) => '${match[1]}.',
    );
  }

  // ==========================================
  // CHUC NANG 1: THEM VI MOI
  // ==========================================

  Future<void> _addWallet(BuildContext context) async {
    final user = FirebaseAuth.instance.currentUser;

    if (user == null) return;

    final wallet = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => const _CreateWalletDialog(),
    );

    if (wallet == null || !context.mounted) return;

    try {
      await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .collection('wallets')
          .add({
            ...wallet,
            'currency': 'VND',
            'createdAt': FieldValue.serverTimestamp(),
          });

      if (!context.mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Đã tạo ví thành công!'),
          backgroundColor: AppColors.income,
        ),
      );
    } on FirebaseException catch (e) {
      if (!context.mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Không thể lưu ví: ${e.code}'),
          backgroundColor: AppColors.expense,
        ),
      );
    }
  }

  // ==========================================
  // CHUC NANG 2: CHINH SUA VI
  // ==========================================

  Future<void> _editWallet(
    BuildContext context,
    DocumentReference<Map<String, dynamic>> walletRef,
    String currentName,
    String currentType,
  ) async {
    // Mo hop thoai chinh sua vi
    final result = await showDialog<Map<String, String>>(
      context: context,
      builder: (_) => _EditWalletDialog(name: currentName, type: currentType),
    );

    // Neu nguoi dung nhan Huy
    if (result == null || !context.mounted) return;

    try {
      // Cap nhat thong tin tren Firestore
      await walletRef.update({
        'name': result['name'],
        'type': result['type'],
        'updatedAt': FieldValue.serverTimestamp(),
      });

      if (!context.mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Cập nhật ví thành công!'),
          backgroundColor: AppColors.income,
        ),
      );
    } on FirebaseException catch (e) {
      if (!context.mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Không thể cập nhật ví: ${e.code}'),
          backgroundColor: AppColors.expense,
        ),
      );
    }
  }

  // ==========================================
  // GIAO DIEN DANH SACH VI
  // ==========================================

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      return const Scaffold(body: Center(child: Text('Vui lòng đăng nhập')));
    }
    final ref = FirebaseFirestore.instance.collection('users').doc(user.uid);
    final now = DateTime.now();
    final start = DateTime(now.year, now.month);
    final end = DateTime(now.year, now.month + 1);
    final monthKey = BudgetService.monthKey(now);
    if (_streamUid != user.uid || _streamMonth != monthKey) {
      _streamUid = user.uid;
      _streamMonth = monthKey;
      _walletsStream = ref
          .collection('wallets')
          .snapshots(includeMetadataChanges: true);
      _monthlyStream = ref
          .collection('transactions')
          .where('createdAt', isGreaterThanOrEqualTo: Timestamp.fromDate(start))
          .snapshots(includeMetadataChanges: true);
      _budgetsStream = ref
          .collection('budgets')
          .where('month', isEqualTo: monthKey)
          .snapshots(includeMetadataChanges: true);
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('Tổng quan'),
        actions: [
          IconButton(
            tooltip: _hideAmounts
                ? 'Hiện số tiền trên Trang chủ'
                : 'Ẩn số tiền trên Trang chủ',
            icon: Icon(
              _hideAmounts
                  ? Icons.visibility_off_outlined
                  : Icons.visibility_outlined,
            ),
            onPressed: () => setState(() => _hideAmounts = !_hideAmounts),
          ),
          IconButton(
            tooltip: 'Đăng xuất',
            icon: const Icon(Icons.logout),
            onPressed: () async {
              final confirm = await showDialog<bool>(
                context: context,
                builder: (dialogContext) => AlertDialog(
                  title: const Text('Đăng xuất?'),
                  content: const Text(
                    'Bạn có thể đăng nhập lại để xem dữ liệu của mình.',
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(dialogContext, false),
                      child: const Text('Hủy'),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.pop(dialogContext, true),
                      child: const Text('Đăng xuất'),
                    ),
                  ],
                ),
              );
              if (confirm == true && context.mounted) {
                try {
                  await FirebaseAuth.instance.signOut();
                } catch (_) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Không thể đăng xuất. Vui lòng thử lại.'),
                      ),
                    );
                  }
                }
              }
            },
          ),
        ],
      ),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: _walletsStream,
        builder: (context, walletSnapshot) {
          final allWallets =
              walletSnapshot.connectionState == ConnectionState.waiting
              ? null
              : walletSnapshot.data?.docs;
          final wallets = allWallets
              ?.where((doc) => doc.data()['archived'] != true)
              .toList();
          final totals = WalletOverview.totals(
            (allWallets ?? []).map(
              (doc) => (
                type: doc.data()['type'] as String? ?? 'cash',
                balance: (doc.data()['balance'] as num?)?.toInt() ?? 0,
              ),
            ),
          );
          final balance = allWallets == null ? null : totals.total;
          final hasSavings =
              wallets?.any((doc) => doc.data()['type'] == 'savings') ?? false;
          final walletNames = <String, String>{
            for (final doc in allWallets ?? [])
              doc.id: doc.data()['name'] as String? ?? 'Ví',
          };
          final walletSection = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      wallets == null
                          ? 'Ví của tôi'
                          : 'Ví của tôi (${wallets.length})',
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (wallets != null && wallets.length > 3)
                    TextButton(
                      onPressed: () =>
                          setState(() => _showAllWallets = !_showAllWallets),
                      child: Text(_showAllWallets ? 'Thu gọn' : 'Xem tất cả'),
                    ),
                ],
              ),
              if (walletSnapshot.hasError)
                const Text('Không thể tải danh sách ví. Kiểm tra kết nối mạng.')
              else if (wallets == null)
                const LinearProgressIndicator()
              else if (wallets.isEmpty)
                const Card(
                  child: Padding(
                    padding: EdgeInsets.all(16),
                    child: Text(
                      'Chưa có ví đang sử dụng. Mở Quản lý ví để bắt đầu.',
                    ),
                  ),
                )
              else
                for (final doc
                    in (_showAllWallets ? wallets : wallets.take(3))) ...[
                  _walletCard(context, doc),
                  const SizedBox(height: 4),
                ],
            ],
          );
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: [
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [AppColors.deepBlue, AppColors.primary],
                  ),
                  borderRadius: BorderRadius.circular(22),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'TỔNG SỐ DƯ CÁC VÍ',
                      style: TextStyle(
                        color: Color(0xFFDCE4FF),
                        fontWeight: FontWeight.w600,
                        fontSize: 12,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      walletSnapshot.hasError
                          ? 'Không tải được số dư'
                          : balance == null
                          ? 'Đang tải...'
                          : '${_formatMoney(balance)} đ',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                        fontSize: 28,
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Tổng số dư ghi nhận, gồm cả tiền tiết kiệm.',
                      style: TextStyle(color: Color(0xFFDCE4FF), fontSize: 12),
                    ),
                    if (hasSavings && !walletSnapshot.hasError) ...[
                      const Divider(color: Colors.white38),
                      Text(
                        'Ví thường: ${_formatMoney(totals.everyday)} đ',
                        style: const TextStyle(color: Colors.white),
                      ),
                      Text(
                        'Ví tiết kiệm: ${_formatMoney(totals.savings)} đ',
                        style: const TextStyle(color: Colors.white),
                      ),
                    ],
                    if (walletSnapshot.data?.metadata.isFromCache == true ||
                        walletSnapshot.data?.metadata.hasPendingWrites == true)
                      const Text(
                        'Số dư chưa được máy chủ xác nhận.',
                        style: TextStyle(color: Colors.white, fontSize: 12),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed:
                          wallets?.isNotEmpty == true &&
                              !walletSnapshot.hasError
                          ? () => _openTransaction(context)
                          : null,
                      icon: const Icon(Icons.add),
                      label: const Text('Giao dịch'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed:
                          wallets?.isNotEmpty == true &&
                              !walletSnapshot.hasError
                          ? () => _openTransaction(context, scan: true)
                          : null,
                      icon: const Icon(Icons.document_scanner_outlined),
                      label: const Text('Quét hóa đơn'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: TextButton.icon(
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const CategoryManagementScreen(),
                        ),
                      ),
                      icon: const Icon(Icons.category_outlined),
                      label: const Text('Danh mục'),
                    ),
                  ),
                  Expanded(
                    child: TextButton.icon(
                      onPressed: () => _openWalletManagement(context),
                      icon: const Icon(Icons.account_balance_wallet_outlined),
                      label: const Text('Quản lý ví'),
                    ),
                  ),
                ],
              ),
              StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                stream: _monthlyStream,
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Card(
                          child: Padding(
                            padding: EdgeInsets.all(16),
                            child: Text('Không thể tải thu chi tháng này.'),
                          ),
                        ),
                        walletSection,
                      ],
                    );
                  }
                  if (!snapshot.hasData ||
                      snapshot.connectionState == ConnectionState.waiting) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const LinearProgressIndicator(),
                        walletSection,
                      ],
                    );
                  }
                  final docs = snapshot.data!.docs
                      .where(
                        (doc) => transactionInPeriod(doc.data(), start, end),
                      )
                      .toList();
                  var income = 0;
                  var expense = 0;
                  final spending = <String, int>{};
                  for (final doc in docs) {
                    final data = doc.data();
                    final amount = (data['amount'] as num?)?.toInt() ?? 0;
                    if (data['type'] == 'income') {
                      income += amount;
                    } else if (data['type'] == 'expense') {
                      expense += amount;
                      final category = CategoryCatalog.budgetKey(
                        data['category'] as String? ?? '',
                      );
                      spending[category] = (spending[category] ?? 0) + amount;
                    }
                  }
                  docs.sort((a, b) {
                    final ad = transactionEffectiveTimestamp(a.data());
                    final bd = transactionEffectiveTimestamp(b.data());
                    if (ad is Timestamp && bd is Timestamp) {
                      final dayOrder = bd.compareTo(ad);
                      if (dayOrder != 0) {
                        return dayOrder;
                      }
                      final createdA = a.data()['createdAt'];
                      final createdB = b.data()['createdAt'];
                      return createdA is Timestamp && createdB is Timestamp
                          ? createdB.compareTo(createdA)
                          : 0;
                    }
                    if (ad is Timestamp) return -1;
                    return bd is Timestamp ? 1 : 0;
                  });
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Thu chi ${now.month.toString().padLeft(2, '0')}/${now.year}',
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: () => _navigate(context, 2),
                            child: const Text('Chi tiết'),
                          ),
                        ],
                      ),
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: _metric(
                                      'Thu nhập',
                                      income,
                                      AppColors.income,
                                      Icons.south_west,
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: _metric(
                                      'Chi tiêu',
                                      expense,
                                      AppColors.expense,
                                      Icons.north_east,
                                    ),
                                  ),
                                ],
                              ),
                              const Divider(height: 24),
                              const Text(
                                'Chênh lệch thu − chi',
                                style: TextStyle(color: AppColors.muted),
                              ),
                              Text(
                                '${_formatMoney(income - expense)} đ',
                                style: const TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'Ngân sách tháng này',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: () => _navigate(context, 3),
                            child: const Text('Chi tiết'),
                          ),
                        ],
                      ),
                      StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                        stream: _budgetsStream,
                        builder: (context, budgetSnapshot) {
                          if (budgetSnapshot.hasError) {
                            return const Text('Không thể tải ngân sách.');
                          }
                          if (!budgetSnapshot.hasData ||
                              budgetSnapshot.connectionState ==
                                  ConnectionState.waiting) {
                            return const LinearProgressIndicator();
                          }
                          final limits = <String, int>{};
                          for (final doc in budgetSnapshot.data!.docs) {
                            final data = doc.data();
                            final key = data['categoryKey'];
                            final limit = data['limit'];
                            if (key is String && limit is int && limit > 0) {
                              limits[key] = limit;
                            }
                          }
                          final overview = BudgetOverview.calculate(
                            limits,
                            spending,
                          );
                          final attention = BudgetPlanning.limitAttentionCount(
                            limits,
                            spending,
                          );
                          final total = overview.totalLimit;
                          final used = overview.usedWithLimit;
                          return Card(
                            child: Padding(
                              padding: const EdgeInsets.all(16),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (total == 0)
                                    const Text(
                                      'Chưa đặt hạn mức. Mở Ngân sách để thiết lập.',
                                    )
                                  else ...[
                                    Text(
                                      'Đã chi ở mục có hạn mức: ${_formatMoney(used)} đ / ${_formatMoney(total)} đ',
                                    ),
                                    const SizedBox(height: 10),
                                    LinearProgressIndicator(
                                      value: (used / total)
                                          .clamp(0.0, 1.0)
                                          .toDouble(),
                                      minHeight: 8,
                                      borderRadius: BorderRadius.circular(8),
                                      color: used > total
                                          ? AppColors.expense
                                          : AppColors.primary,
                                    ),
                                    const SizedBox(height: 8),
                                    Text(
                                      '${used > total ? 'Vượt tổng' : 'Còn ở các mục đã lập ngân sách'} ${_formatMoney((total - used).abs())} đ',
                                      style: TextStyle(
                                        color: used > total
                                            ? AppColors.expense
                                            : AppColors.muted,
                                      ),
                                    ),
                                  ],
                                  const SizedBox(height: 8),
                                  Text(
                                    'Tổng chi tháng: ${_formatMoney(used + overview.unbudgetedSpending)} đ',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  if (attention > 0) ...[
                                    const SizedBox(height: 8),
                                    Text(
                                      '$attention danh mục cần chú ý · ${overview.overCount} vượt · ${overview.atLimitCount} hết · ${attention - overview.overCount - overview.atLimitCount} sắp hết',
                                      style: TextStyle(
                                        color:
                                            overview.overCount +
                                                    overview.atLimitCount >
                                                0
                                            ? AppColors.expense
                                            : AppColors.warning,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                  if (overview.unbudgetedSpending > 0) ...[
                                    const SizedBox(height: 8),
                                    Text(
                                      'Chi chưa có hạn mức: ${_formatMoney(overview.unbudgetedSpending)} đ',
                                      style: const TextStyle(
                                        color: AppColors.warning,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                      walletSection,
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'Giao dịch gần đây trong tháng',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: () => _navigate(context, 1),
                            child: const Text('Xem tất cả'),
                          ),
                        ],
                      ),
                      if (docs.isEmpty)
                        const Card(
                          child: Padding(
                            padding: EdgeInsets.all(16),
                            child: Text('Chưa có giao dịch trong tháng này.'),
                          ),
                        )
                      else
                        for (final doc in docs.take(3)) ...[
                          _recentCard(context, doc.id, doc.data(), walletNames),
                          const SizedBox(height: 8),
                        ],
                    ],
                  );
                },
              ),
            ],
          );
        },
      ),
    );
  }

  void _navigate(BuildContext context, int index) {
    final callback = widget.onNavigate;
    if (callback != null) {
      callback(index);
      return;
    }
    final screen = switch (index) {
      1 => const TransactionHistoryScreen(),
      2 => const StatisticsScreen(),
      _ => const BudgetScreen(),
    };
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));
  }

  void _openTransaction(BuildContext context, {bool scan = false}) {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => TransactionScreen(openScanner: scan)),
    );
  }

  Widget _metric(String label, int amount, Color tone, IconData icon) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        children: [
          Icon(icon, size: 18, color: tone),
          const SizedBox(width: 4),
          Expanded(
            child: Text(label, style: TextStyle(color: tone)),
          ),
        ],
      ),
      const SizedBox(height: 6),
      Text(
        '${_formatMoney(amount)} đ',
        style: TextStyle(
          color: tone,
          fontWeight: FontWeight.w700,
          fontSize: 17,
        ),
      ),
    ],
  );

  Future<void> _openWalletManagement(
    BuildContext context, {
    String? walletId,
  }) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => WalletManagementScreen(
          initialWalletId: walletId,
          onCreate: _addWallet,
          onEdit: _editWallet,
        ),
      ),
    );
  }

  Widget _walletCard(
    BuildContext context,
    QueryDocumentSnapshot<Map<String, dynamic>> doc,
  ) {
    final data = doc.data();
    final name = data['name'] as String? ?? 'Ví';
    final type = data['type'] as String? ?? 'cash';
    final balance = (data['balance'] as num?)?.toInt() ?? 0;
    return Card(
      child: ListTile(
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => TransactionHistoryScreen(initialWalletId: doc.id),
          ),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
        leading: CircleAvatar(
          backgroundColor: AppColors.primarySoft,
          foregroundColor: AppColors.primary,
          child: Icon(_walletIcon(type)),
        ),
        title: Text(name, style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text(
          '${WalletOverview.label(type)} · ${_formatMoney(balance)} đ',
          style: const TextStyle(
            color: AppColors.ink,
            fontWeight: FontWeight.w500,
          ),
        ),
        trailing: IconButton(
          tooltip: 'Quản lý ví',
          icon: const Icon(Icons.more_vert, color: AppColors.muted),
          onPressed: () => _openWalletManagement(context, walletId: doc.id),
        ),
      ),
    );
  }

  Widget _recentCard(
    BuildContext context,
    String id,
    Map<String, dynamic> data,
    Map<String, String> walletNames,
  ) {
    final income = data['type'] == 'income';
    final tone = income ? AppColors.income : AppColors.expense;
    final amount = (data['amount'] as num?)?.toInt() ?? 0;
    final note = data['note'] as String? ?? '';
    return Card(
      child: ListTile(
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<bool>(
            builder: (_) =>
                EditTransactionScreen(transactionId: id, initialData: data),
          ),
        ),
        leading: CircleAvatar(
          backgroundColor: tone.withValues(alpha: 0.1),
          foregroundColor: tone,
          child: Icon(income ? Icons.south_west : Icons.north_east),
        ),
        title: Text(
          CategoryScope.of(context)
              .label(data['category'] as String? ?? 'Khác'),
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${income ? '+' : '−'}${_formatMoney(amount)} đ',
              style: TextStyle(color: tone, fontWeight: FontWeight.w700),
            ),
            Text(
              walletNames[data['walletId']] ?? 'Ví chưa tải',
              style: const TextStyle(color: AppColors.muted, fontSize: 12),
            ),
            if (note.isNotEmpty)
              Text(
                _hideAmounts ? 'Có ghi chú' : note,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
          ],
        ),
        isThreeLine: true,
      ),
    );
  }
}

// ==========================================
// HOP THOAI TAO VI MOI
// ==========================================

class _CreateWalletDialog extends StatefulWidget {
  const _CreateWalletDialog();

  @override
  State<_CreateWalletDialog> createState() => _CreateWalletDialogState();
}

class _CreateWalletDialogState extends State<_CreateWalletDialog> {
  final _formKey = GlobalKey<FormState>();

  final _nameController = TextEditingController();

  final _balanceController = TextEditingController(text: '0');

  String _type = 'cash';

  @override
  void dispose() {
    _nameController.dispose();
    _balanceController.dispose();
    super.dispose();
  }

  void _save() {
    if (!_formKey.currentState!.validate()) return;

    final balance = int.parse(_balanceController.text.replaceAll('.', ''));

    Navigator.of(context).pop({
      'name': _nameController.text.trim(),
      'type': _type,
      'initialBalance': balance,
      'balance': balance,
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Tạo ví mới'),

      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Ten vi
              TextFormField(
                controller: _nameController,
                maxLength: 40,
                decoration: const InputDecoration(
                  labelText: 'Tên ví',
                  hintText: 'Ví dụ: Ví tiền mặt',
                  prefixIcon: Icon(Icons.wallet_outlined),
                ),
                validator: (value) {
                  if ((value ?? '').trim().isEmpty) {
                    return 'Vui lòng nhập tên ví';
                  }
                  return null;
                },
              ),

              const SizedBox(height: 12),

              // Loai vi
              DropdownButtonFormField<String>(
                initialValue: _type,
                decoration: const InputDecoration(labelText: 'Loại ví'),
                items: const [
                  DropdownMenuItem(value: 'cash', child: Text('Tiền mặt')),
                  DropdownMenuItem(value: 'bank', child: Text('Ngân hàng')),
                  DropdownMenuItem(value: 'savings', child: Text('Tiết kiệm')),
                  DropdownMenuItem(value: 'ewallet', child: Text('Ví điện tử')),
                ],
                onChanged: (value) {
                  if (value != null) {
                    setState(() {
                      _type = value;
                    });
                  }
                },
              ),

              const SizedBox(height: 16),

              if (_type == 'savings')
                const Padding(
                  padding: EdgeInsets.only(bottom: 8),
                  child: Text(
                    'Chỉ nhập số tiền tiết kiệm chưa được ghi ở ví khác để tránh tính trùng.',
                    style: TextStyle(color: AppColors.muted),
                  ),
                ),
              // So du ban dau
              TextFormField(
                controller: _balanceController,
                keyboardType: TextInputType.number,
                inputFormatters: [ReceiptMoneyFormatter()],
                decoration: const InputDecoration(
                  labelText: 'Số dư ban đầu (VND)',
                  helperText:
                      'Số tiền thực tế đang có, không phải khoản thu mới.',
                  helperMaxLines: 2,
                  prefixIcon: Icon(Icons.payments_outlined),
                ),
                validator: (value) {
                  if (value == null || value.isEmpty) {
                    return 'Vui lòng nhập số dư';
                  }

                  if (int.tryParse(value.replaceAll('.', '')) == null) {
                    return 'Số tiền không hợp lệ';
                  }

                  return null;
                },
              ),
            ],
          ),
        ),
      ),

      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Hủy'),
        ),
        FilledButton(onPressed: _save, child: const Text('Lưu ví')),
      ],
    );
  }
}

// ==========================================
// HOP THOAI CHINH SUA VI
// ==========================================

class _EditWalletDialog extends StatefulWidget {
  final String name;
  final String type;

  const _EditWalletDialog({required this.name, required this.type});

  @override
  State<_EditWalletDialog> createState() => _EditWalletDialogState();
}

class _EditWalletDialogState extends State<_EditWalletDialog> {
  final _formKey = GlobalKey<FormState>();

  late final TextEditingController _nameController;
  late String _type;

  @override
  void initState() {
    super.initState();

    // Hien thi thong tin vi cu
    _nameController = TextEditingController(text: widget.name);

    _type = WalletOverview.labels.containsKey(widget.type)
        ? widget.type
        : 'cash';
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  void _save() {
    if (!_formKey.currentState!.validate()) return;

    // Tra thong tin moi ve WalletScreen
    Navigator.of(
      context,
    ).pop(<String, String>{'name': _nameController.text.trim(), 'type': _type});
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Chỉnh sửa ví'),

      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Sua ten vi
              TextFormField(
                controller: _nameController,
                maxLength: 40,
                decoration: const InputDecoration(
                  labelText: 'Tên ví',
                  prefixIcon: Icon(Icons.edit_outlined),
                ),
                validator: (value) {
                  if ((value ?? '').trim().isEmpty) {
                    return 'Vui lòng nhập tên ví';
                  }
                  return null;
                },
              ),

              const SizedBox(height: 12),

              // Sua loai vi
              DropdownButtonFormField<String>(
                initialValue: _type,
                decoration: const InputDecoration(labelText: 'Loại ví'),
                items: const [
                  DropdownMenuItem(value: 'cash', child: Text('Tiền mặt')),
                  DropdownMenuItem(value: 'bank', child: Text('Ngân hàng')),
                  DropdownMenuItem(value: 'savings', child: Text('Tiết kiệm')),
                  DropdownMenuItem(value: 'ewallet', child: Text('Ví điện tử')),
                ],
                onChanged: (value) {
                  if (value != null) {
                    setState(() {
                      _type = value;
                    });
                  }
                },
              ),
            ],
          ),
        ),
      ),

      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Hủy'),
        ),
        FilledButton(onPressed: _save, child: const Text('Lưu thay đổi')),
      ],
    );
  }
}
