import '../widgets/category_scope.dart';

import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../models/transaction_model.dart';
import '../services/report_export_service.dart';
import '../theme/app_theme.dart';

// Man hinh thong ke su dung du lieu giao dich that tu Firestore.
// Khong tinh initialBalance thanh thu nhap trong thang.
class StatisticsScreen extends StatefulWidget {
  const StatisticsScreen({super.key});

  @override
  State<StatisticsScreen> createState() => _StatisticsScreenState();
}

class _StatisticsScreenState extends State<StatisticsScreen> {
  static const _blue = AppColors.primary;
  static const _ink = AppColors.ink;
  static const _muted = AppColors.muted;
  static const _background = AppColors.background;
  static const _categoryColors = <Color>[
    Color(0xFF5474F5),
    Color(0xFFF5A34B),
    Color(0xFF20B69A),
    Color(0xFFAD7CF5),
    Color(0xFFEF718B),
    Color(0xFF5AB6CE),
  ];

  DateTime _selectedMonth = DateTime(DateTime.now().year, DateTime.now().month);
  String? _selectedWalletId;
  bool _isExporting = false;
  String? _selectedCategory;

  String _money(int value) {
    final negative = value < 0;
    final digits = value.abs().toString();
    final grouped = digits.replaceAllMapped(
      RegExp(r'(\d)(?=(\d{3})+(?!\d))'),
      (match) => '${match[1]}.',
    );
    return '${negative ? '-' : ''}$grouped ₫';
  }

  void _changeMonth(int months) {
    setState(() {
      _selectedCategory = null;
      _selectedMonth = DateTime(
        _selectedMonth.year,
        _selectedMonth.month + months,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      return const Scaffold(
        body: Center(child: Text('Vui lòng đăng nhập để xem thống kê.')),
      );
    }

    final userRef = FirebaseFirestore.instance
        .collection('users')
        .doc(user.uid);
    final start = DateTime(_selectedMonth.year, _selectedMonth.month);
    final end = DateTime(_selectedMonth.year, _selectedMonth.month + 1);

    // Doc tu dau ky ghi nhan tro di; loc ngay hieu luc de tinh ca giao dich nhap muon.
    final transactionsStream = userRef
        .collection('transactions')
        .where('createdAt', isGreaterThanOrEqualTo: Timestamp.fromDate(start))
        .snapshots(includeMetadataChanges: true);

    return Scaffold(
      backgroundColor: _background,
      appBar: AppBar(
        title: const Text(
          'Thống kê thu chi',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
        backgroundColor: _background,
        surfaceTintColor: Colors.transparent,
      ),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: userRef.collection('wallets').snapshots(),
        builder: (context, walletsSnapshot) {
          if (walletsSnapshot.hasError) {
            return const Center(child: Text('Không thể tải danh sách ví.'));
          }
          if (!walletsSnapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }

          final wallets = walletsSnapshot.data!.docs;
          final chosenWalletId =
              _selectedWalletId != null &&
                  wallets.any((wallet) => wallet.id == _selectedWalletId)
              ? _selectedWalletId
              : null;

          return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            key: ValueKey(start),
            stream: transactionsStream,
            builder: (context, transactionsSnapshot) {
              if (transactionsSnapshot.hasError) {
                return const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                      'Không thể tải thống kê. Hãy kiểm tra mạng và quyền Firestore.',
                    ),
                  ),
                );
              }
              if (!transactionsSnapshot.hasData) {
                return const Center(child: CircularProgressIndicator());
              }

              final items = <MoneyTransaction>[];
              for (final doc in transactionsSnapshot.data!.docs) {
                try {
                  final item = MoneyTransaction.fromDocument(doc);
                  if (chosenWalletId == null ||
                      item.walletId == chosenWalletId) {
                    final date = item.effectiveDate?.toLocal();
                    if (date != null &&
                        !date.isBefore(start) &&
                        date.isBefore(end) &&
                        item.amount > 0 &&
                        (item.isIncome || item.isExpense)) {
                      items.add(item);
                    }
                  }
                } catch (_) {
                  // Bo qua document sai cau truc; khong lam hong ca man hinh.
                }
              }
              final report = _MonthlyReport.fromTransactions(items);

              return ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 30),
                children: [
                  _buildFilters(wallets, chosenWalletId),
                  const SizedBox(height: 12),
                  if (transactionsSnapshot.data!.metadata.isFromCache ||
                      transactionsSnapshot.data!.metadata.hasPendingWrites) ...[
                    const Text(
                      'Dữ liệu tạm thời, đang chờ đồng bộ.',
                      style: TextStyle(color: AppColors.warning, fontSize: 12),
                    ),
                    const SizedBox(height: 8),
                  ],
                  _buildHero(report),
                  const SizedBox(height: 12),
                  _buildComparisonAction(userRef, chosenWalletId, {
                    for (final doc in wallets)
                      doc.id: (doc.data()['name'] as String?) ?? 'Ví',
                  }),
                  const SizedBox(height: 12),
                  _buildExportButtons(
                    wallets: wallets,
                    chosenWalletId: chosenWalletId,
                    transactions: transactionsSnapshot.data!,
                  ),
                  const SizedBox(height: 18),
                  _panel(
                    child: CashFlowCard(
                      key: ValueKey((start, chosenWalletId)),
                      items: items,
                      month: _selectedMonth,
                      walletNames: {
                        for (final doc in wallets)
                          doc.id: (doc.data()['name'] as String?) ?? 'Ví',
                      },
                    ),
                  ),
                  const SizedBox(height: 18),
                  _buildCategoryCard(report, items, {
                    for (final doc in wallets)
                      doc.id: (doc.data()['name'] as String?) ?? 'Ví',
                  }),
                  const SizedBox(height: 18),
                  _buildReviewCard(items, {
                    for (final doc in wallets)
                      doc.id: (doc.data()['name'] as String?) ?? 'Ví',
                  }),
                  const SizedBox(height: 8),
                ],
              );
            },
          );
        },
      ),
    );
  }

  Widget _buildReviewCard(
    List<MoneyTransaction> items,
    Map<String, String> walletNames,
  ) {
    final review = SpendingReview.fromTransactions(items, _selectedMonth);
    return _panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: _sectionHeading(
                  'Điểm đáng chú ý',
                  Icons.insights_outlined,
                ),
              ),
              IconButton(
                tooltip: 'Giải thích chỉ số',
                onPressed: () => _info(
                  'Điểm đáng chú ý',
                  'Ngày chi nhiều nhất là ngày có tổng chi cao nhất. Bình quân ngày có chi = tổng chi / số ngày phát sinh khoản chi, không phải hạn mức.',
                ),
                icon: const Icon(Icons.info_outline, size: 20),
              ),
            ],
          ),
          if (review.expenseCount == 0)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text('Chưa có khoản chi trong kỳ.'),
            )
          else ...[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: _reviewTile(
                    Icons.event_outlined,
                    'Ngày chi nhiều nhất',
                    _money(review.peakAmount),
                    '${review.peakDay!.day}/${review.peakDay!.month} · Xem',
                    AppColors.expense,
                    onTap: () => _showReviewTransactions(
                      'Chi tiêu ngày ${review.peakDay!.day}/${review.peakDay!.month}',
                      review.expenses
                          .where(
                            (t) =>
                                t.effectiveDate!.toLocal().day ==
                                review.peakDay!.day,
                          )
                          .toList(),
                      walletNames,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _reviewTile(
                    Icons.calculate_outlined,
                    'Chi TB/ngày có chi',
                    _money(review.averageOnSpendingDays),
                    '${review.activeDays} ngày có chi',
                    _blue,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () => _showReviewTransactions(
                'Các khoản chi lớn nhất',
                review.expenses.take(3).toList(),
                walletNames,
              ),
              icon: const Icon(Icons.sort_rounded),
              label: Text(
                'Xem ${math.min(3, review.expenseCount)} khoản chi lớn nhất',
              ),
            ),
          ],
        ],
      ),
    );
  }

  void _info(String title, String content) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(content),
        scrollable: true,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Đóng'),
          ),
        ],
      ),
    );
  }

  Widget _reviewTile(
    IconData icon,
    String label,
    String value,
    String detail,
    Color tone, {
    VoidCallback? onTap,
  }) {
    return Material(
      color: AppColors.background,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, color: tone, size: 21),
              const SizedBox(height: 8),
              Text(label, style: const TextStyle(color: _muted, fontSize: 12)),
              const SizedBox(height: 5),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  value,
                  style: TextStyle(
                    color: tone,
                    fontWeight: FontWeight.w800,
                    fontSize: 19,
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Text(detail, style: const TextStyle(color: _muted, fontSize: 12)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildComparisonAction(
    DocumentReference<Map<String, dynamic>> userRef,
    String? walletId,
    Map<String, String> walletNames,
  ) {
    final month = _selectedMonth;
    final now = DateTime.now();
    final fullWindow = FullMonthComparisonWindow.forMonth(month, now);
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      child: ListTile(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        leading: const CircleAvatar(
          backgroundColor: AppColors.primarySoft,
          foregroundColor: _blue,
          child: Icon(Icons.compare_arrows_rounded),
        ),
        title: const Text(
          'So sánh với tháng trước',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
        subtitle: const Text(
          'Cùng kỳ hoặc toàn tháng',
          style: TextStyle(fontSize: 12),
        ),
        trailing: const Icon(Icons.chevron_right),
        enabled: fullWindow != null,
        onTap: fullWindow == null
            ? null
            : () => _showComparison(
                userRef,
                walletId,
                walletId == null
                    ? 'Tất cả ví'
                    : (walletNames[walletId] ?? 'Ví'),
                month,
                now,
              ),
      ),
    );
  }

  void _showReviewTransactions(
    String title,
    List<MoneyTransaction> items,
    Map<String, String> walletNames,
  ) {
    _showTransactionSheet(
      context,
      title,
      '${items.length} khoản chi',
      items,
      walletNames,
    );
  }

  // Read once per sheet; both modes use the same server snapshot.
  // A lower createdAt bound is intentional: backdated entries may have
  // been created after the reporting period ended.
  Future<List<MoneyTransaction>> _readComparisonTransactions(
    DocumentReference<Map<String, dynamic>> userRef,
    DateTime start,
  ) async {
    final snapshot = await userRef
        .collection('transactions')
        .where('createdAt', isGreaterThanOrEqualTo: Timestamp.fromDate(start))
        .get(const GetOptions(source: Source.server));
    if (snapshot.metadata.isFromCache || snapshot.metadata.hasPendingWrites) {
      throw StateError('Dữ liệu chưa đồng bộ');
    }
    final items = <MoneyTransaction>[];
    for (final doc in snapshot.docs) {
      try {
        items.add(MoneyTransaction.fromDocument(doc));
      } catch (_) {
        // Match the main statistics screen's invalid-document policy.
      }
    }
    return items;
  }

  void _showComparison(
    DocumentReference<Map<String, dynamic>> userRef,
    String? walletId,
    String walletLabel,
    DateTime month,
    DateTime now,
  ) {
    final full = FullMonthComparisonWindow.forMonth(month, now);
    if (full == null) return;
    final same = MonthComparisonWindow.forMonth(month, now);
    var useFull = same == null;
    final request = _readComparisonTransactions(userRef, full.previousStart);
    String periodLabel(DateTime start, DateTime end) {
      final last = DateTime(end.year, end.month, end.day - 1);
      return '01–${last.day.toString().padLeft(2, '0')}/${start.month.toString().padLeft(2, '0')}/${start.year}';
    }

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: Colors.white,
      builder: (ctx) => StatefulBuilder(
        builder: (sheetContext, setSheetState) {
          final currentStart = full.currentStart;
          final previousStart = full.previousStart;
          final currentEnd = useFull ? full.currentEnd : same!.currentEnd;
          final previousEnd = useFull ? full.previousEnd : same!.previousEnd;
          return SafeArea(
            top: false,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(sheetContext).height * .85,
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'So sánh thu chi',
                      style: Theme.of(sheetContext).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      walletLabel,
                      style: const TextStyle(color: _muted, fontSize: 12),
                    ),
                    const SizedBox(height: 12),
                    SegmentedButton<bool>(
                      segments: [
                        ButtonSegment<bool>(
                          value: false,
                          label: const Text('Cùng kỳ'),
                          enabled: same != null,
                        ),
                        const ButtonSegment<bool>(
                          value: true,
                          label: Text('Toàn tháng'),
                        ),
                      ],
                      selected: {useFull},
                      onSelectionChanged: (selection) {
                        setSheetState(() => useFull = selection.first);
                      },
                    ),
                    const SizedBox(height: 12),
                    Text(
                      '${periodLabel(currentStart, currentEnd)} so với ${periodLabel(previousStart, previousEnd)}',
                      style: const TextStyle(color: _muted, fontSize: 12),
                    ),
                    if (same == null) ...[
                      const SizedBox(height: 6),
                      const Text(
                        'Chưa có ngày hoàn tất để so sánh cùng kỳ.',
                        style: TextStyle(color: _muted, fontSize: 12),
                      ),
                    ],
                    if (useFull && full.isCurrentMonth) ...[
                      const SizedBox(height: 8),
                      const Text(
                        'Tháng hiện tại chưa kết thúc. So sánh số liệu đến hôm nay với toàn bộ tháng trước; hai kỳ có thể khác độ dài.',
                        style: TextStyle(
                          color: AppColors.warning,
                          fontSize: 12,
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    FutureBuilder<List<MoneyTransaction>>(
                      future: request,
                      builder: (context, snapshot) {
                        if (snapshot.connectionState != ConnectionState.done) {
                          return const Padding(
                            padding: EdgeInsets.all(24),
                            child: Center(child: CircularProgressIndicator()),
                          );
                        }
                        if (snapshot.hasError || !snapshot.hasData) {
                          return const Text(
                            'Không tải được dữ liệu. Kiểm tra mạng và mở lại.',
                            textAlign: TextAlign.center,
                          );
                        }
                        final current = _MonthlyReport.fromTransactions(
                          comparisonTransactionsInPeriod(
                            snapshot.data!,
                            walletId,
                            currentStart,
                            currentEnd,
                          ),
                        );
                        final previous = _MonthlyReport.fromTransactions(
                          comparisonTransactionsInPeriod(
                            snapshot.data!,
                            walletId,
                            previousStart,
                            previousEnd,
                          ),
                        );
                        final comparable =
                            current.count > 0 && previous.count > 0;
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (!comparable) ...[
                              const Text(
                                'Chưa đủ dữ liệu để so sánh',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 18,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                previous.count == 0
                                    ? 'Chưa ghi nhận giao dịch trong kỳ tháng trước.'
                                    : 'Chưa ghi nhận giao dịch trong kỳ đang chọn.',
                                textAlign: TextAlign.center,
                                style: const TextStyle(color: _muted),
                              ),
                              const SizedBox(height: 12),
                            ],
                            _comparisonMetric(
                              'Chi tiêu',
                              current.expense,
                              previous.expense,
                              AppColors.expense,
                              showDelta: comparable,
                            ),
                            const SizedBox(height: 8),
                            _comparisonMetric(
                              'Thu nhập',
                              current.income,
                              previous.income,
                              AppColors.income,
                              showDelta: comparable,
                            ),
                            const SizedBox(height: 8),
                            _comparisonMetric(
                              'Thu trừ chi',
                              current.income - current.expense,
                              previous.income - previous.expense,
                              _blue,
                              percentage: false,
                              showDelta: comparable,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'Số giao dịch: ${current.count} / ${previous.count}',
                              style: const TextStyle(
                                color: _muted,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                    ExpansionTile(
                      tilePadding: EdgeInsets.zero,
                      title: const Text('Cách so sánh'),
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Text(
                            useFull
                                ? 'Toàn tháng: tính theo ngày ghi nhận; tháng hiện tại tính đến hết ngày hôm nay theo dữ liệu đã lưu. Tháng trước lấy đủ tháng. Không tính số dư ban đầu của ví.'
                                : 'Cùng kỳ: chỉ dùng các ngày đã kết thúc và cùng độ dài từ đầu hai tháng. Số liệu có thể khác tổng cả tháng. Tính theo ngày ghi nhận, không tính số dư ban đầu của ví.',
                            style: const TextStyle(color: _muted, fontSize: 12),
                          ),
                        ),
                      ],
                    ),
                    FilledButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('Đóng'),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _comparisonMetric(
    String label,
    int current,
    int previous,
    Color tone, {
    bool percentage = true,
    bool showDelta = true,
  }) {
    final delta = current - previous;
    final percent = percentage ? comparisonPercent(current, previous) : null;
    final maxValue = math.max(1, math.max(current, previous));
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
          if (showDelta) ...[
            const SizedBox(height: 5),
            Text(
              delta == 0
                  ? 'Không thay đổi'
                  : '${delta > 0 ? '↑' : '↓'} ${_money(delta.abs())}',
              style: const TextStyle(
                color: _ink,
                fontSize: 22,
                fontWeight: FontWeight.w800,
              ),
            ),
            if (percentage && percent != null && delta != 0)
              Text(
                '${percent.abs().toStringAsFixed(1).replaceAll('.', ',')}% ${delta > 0
                    ? 'cao hơn'
                    : delta < 0
                    ? 'thấp hơn'
                    : ''} kỳ trước',
                style: const TextStyle(color: _muted, fontSize: 12),
              ),
            if (percentage && percent == null)
              const Text(
                'Kỳ trước bằng 0, không tính tỷ lệ %.',
                style: TextStyle(color: _muted, fontSize: 12),
              ),
          ],
          const SizedBox(height: 12),
          _comparisonLine(
            'Kỳ đang chọn',
            current,
            tone,
            percentage ? current / maxValue : null,
          ),
          const SizedBox(height: 10),
          _comparisonLine(
            'Tháng trước',
            previous,
            _muted,
            percentage ? previous / maxValue : null,
          ),
        ],
      ),
    );
  }

  Widget _comparisonLine(String label, int amount, Color tone, double? ratio) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(fontSize: 12, color: _muted),
                ),
              ),
              Flexible(
                child: Text(
                  _money(amount),
                  textAlign: TextAlign.end,
                  style: TextStyle(fontWeight: FontWeight.w700, color: tone),
                ),
              ),
            ],
          ),
          if (ratio != null) ...[
            const SizedBox(height: 5),
            LinearProgressIndicator(
              value: ratio,
              color: tone,
              backgroundColor: AppColors.primarySoft,
              minHeight: 8,
              borderRadius: BorderRadius.circular(8),
            ),
          ],
        ],
      );

  Widget _buildExportButtons({
    required List<QueryDocumentSnapshot<Map<String, dynamic>>> wallets,
    required String? chosenWalletId,
    required QuerySnapshot<Map<String, dynamic>> transactions,
  }) {
    final synced =
        CategoryScope.available(context) &&
        !transactions.metadata.isFromCache &&
        !transactions.metadata.hasPendingWrites;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OutlinedButton.icon(
          icon: const Icon(Icons.file_download_outlined),
          label: const Text('Xuất báo cáo'),
          onPressed: (_isExporting || !synced)
              ? null
              : () async {
                  final asPdf = await showModalBottomSheet<bool>(
                    context: context,
                    showDragHandle: true,
                    backgroundColor: Colors.white,
                    builder: (ctx) => SafeArea(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const ListTile(
                            title: Text(
                              'Chọn định dạng báo cáo',
                              style: TextStyle(fontWeight: FontWeight.w700),
                            ),
                          ),
                          ListTile(
                            leading: const Icon(
                              Icons.table_view_outlined,
                              color: AppColors.income,
                            ),
                            title: const Text('Excel (.xlsx)'),
                            subtitle: const Text('Xem và xử lý bảng dữ liệu'),
                            onTap: () => Navigator.pop(ctx, false),
                          ),
                          ListTile(
                            leading: const Icon(
                              Icons.picture_as_pdf_outlined,
                              color: AppColors.expense,
                            ),
                            title: const Text('PDF (.pdf)'),
                            subtitle: const Text('Đọc, in hoặc chia sẻ'),
                            onTap: () => Navigator.pop(ctx, true),
                          ),
                        ],
                      ),
                    ),
                  );
                  if (!mounted || asPdf == null) {
                    return;
                  }
                  await _exportReport(
                    asPdf,
                    chosenWalletId,
                    wallets,
                    transactions,
                  );
                },
        ),
        if (_isExporting) const LinearProgressIndicator(),
        if (!synced)
          const Text(
            'Chờ đồng bộ để xuất báo cáo.',
            style: TextStyle(fontSize: 12, color: AppColors.warning),
          ),
      ],
    );
  }

  Future<void> _exportReport(
    bool asPdf,
    String? chosenWalletId,
    List<QueryDocumentSnapshot<Map<String, dynamic>>> wallets,
    QuerySnapshot<Map<String, dynamic>> transactions,
  ) async {
    if (_isExporting ||
        !CategoryScope.available(context) ||
        transactions.metadata.isFromCache ||
        transactions.metadata.hasPendingWrites) {
      return;
    }
    setState(() => _isExporting = true);
    try {
      final walletNames = <String, String>{
        for (final doc in wallets)
          doc.id: (doc.data()['name'] as String?) ?? 'Ví',
      };
      final report = MonthlyExportReport.fromFirestore(
        month: _selectedMonth,
        walletId: chosenWalletId,
        walletNames: walletNames,
        documents: transactions.docs,
        categoryLabel: CategoryScope.of(context).label,
      );
      if (asPdf) {
        await ReportExportService.sharePdf(report);
      } else {
        await ReportExportService.shareExcel(report);
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Không thể xuất báo cáo: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _isExporting = false);
    }
  }

  Widget _buildFilters(
    List<QueryDocumentSnapshot<Map<String, dynamic>>> wallets,
    String? chosenWalletId,
  ) {
    final now = DateTime.now();
    final isCurrent =
        now.year == _selectedMonth.year && now.month == _selectedMonth.month;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            IconButton(
              tooltip: 'Tháng trước',
              onPressed: () => _changeMonth(-1),
              icon: const Icon(Icons.chevron_left),
            ),
            Expanded(
              child: Text(
                'Tháng ${_selectedMonth.month.toString().padLeft(2, '0')}/${_selectedMonth.year}',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 16,
                ),
              ),
            ),
            IconButton(
              tooltip: 'Tháng sau',
              onPressed: () => _changeMonth(1),
              icon: const Icon(Icons.chevron_right),
            ),
            if (!isCurrent)
              IconButton(
                tooltip: 'Về tháng này',
                onPressed: () => setState(() {
                  _selectedMonth = DateTime(now.year, now.month);
                  _selectedCategory = null;
                }),
                icon: const Icon(Icons.today_outlined, color: _blue),
              ),
          ],
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppColors.border),
          ),
          child: Row(
            children: [
              const Icon(
                Icons.account_balance_wallet_outlined,
                color: _blue,
                size: 20,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    isExpanded: true,
                    value: chosenWalletId ?? 'all',
                    items: [
                      const DropdownMenuItem(
                        value: 'all',
                        child: Text('Tất cả ví'),
                      ),
                      for (final doc in wallets)
                        DropdownMenuItem(
                          value: doc.id,
                          child: Text(
                            doc.data()['name'] as String? ?? 'Ví',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (value) => setState(() {
                      _selectedWalletId = value == 'all' ? null : value;
                      _selectedCategory = null;
                    }),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildHero(_MonthlyReport report) {
    final difference = report.income - report.expense;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [AppColors.deepBlue, AppColors.primary],
        ),
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          BoxShadow(
            color: _blue.withValues(alpha: 0.20),
            blurRadius: 16,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(
                Icons.auto_graph_rounded,
                color: Color(0xFFB8C7FF),
                size: 18,
              ),
              SizedBox(width: 8),
              Text(
                'CHÊNH LỆCH THU − CHI',
                style: TextStyle(
                  color: Color(0xFFD7E0FF),
                  fontSize: 12,
                  letterSpacing: 0.8,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              '${difference > 0 ? '+' : ''}${_money(difference)}',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 31,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          const SizedBox(height: 5),
          Text(
            report.count == 0
                ? 'Chưa có giao dịch trong kỳ'
                : difference > 0
                ? 'Thu nhập lớn hơn chi tiêu'
                : difference < 0
                ? 'Chi tiêu lớn hơn thu nhập'
                : 'Thu nhập bằng chi tiêu',
            style: const TextStyle(color: Color(0xFFC9D6FF), fontSize: 13),
          ),
          const SizedBox(height: 18),
          const Divider(color: Color(0x55FFFFFF), height: 1),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: _heroMetric(
                  'TỔNG THU',
                  _money(report.income),
                  Icons.south_west,
                  const Color(0xFFA6F0CD),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _heroMetric(
                  'TỔNG CHI',
                  _money(report.expense),
                  Icons.north_east,
                  const Color(0xFFFFC1C9),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (report.income > 0) ...[
            LinearProgressIndicator(
              value: (report.expense / report.income)
                  .clamp(0.0, 1.0)
                  .toDouble(),
              color: const Color(0xFFFFC1C9),
              backgroundColor: const Color(0x44FFFFFF),
              minHeight: 7,
              borderRadius: BorderRadius.circular(8),
            ),
            const SizedBox(height: 6),
          ],
          Row(
            children: [
              Expanded(
                child: Text(
                  report.income > 0
                      ? 'Chi bằng ${(report.expense / report.income * 100).toStringAsFixed(1).replaceAll('.', ',')}% thu nhập'
                      : 'Chưa có thu nhập ghi nhận',
                  style: const TextStyle(
                    color: Color(0xFFD7E0FF),
                    fontSize: 12,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Giải thích số liệu',
                onPressed: () => _info(
                  'Cách đọc tổng quan',
                  'Tổng thu trừ tổng chi trong kỳ, không phải số dư ví. Không tính số dư ban đầu. Tỷ lệ chi/thu = tổng chi / tổng thu × 100%; không tính khi thu bằng 0.',
                ),
                icon: const Icon(
                  Icons.info_outline,
                  color: Colors.white,
                  size: 20,
                ),
              ),
            ],
          ),
          Text(
            '${report.count} giao dịch',
            style: const TextStyle(color: Color(0xFFD7E0FF), fontSize: 12),
          ),
        ],
      ),
    );
  }

  Widget _heroMetric(String label, String value, IconData icon, Color accent) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, color: accent, size: 16),
            const SizedBox(width: 5),
            Text(
              label,
              style: const TextStyle(color: Color(0xFFD7E0FF), fontSize: 11),
            ),
          ],
        ),
        const SizedBox(height: 7),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            value,
            style: TextStyle(
              color: accent,
              fontSize: 20,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildCategoryCard(
    _MonthlyReport report,
    List<MoneyTransaction> items,
    Map<String, String> walletNames,
  ) {
    final entries = report.categories.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final selectedIndex = entries.indexWhere(
      (entry) => entry.key == _selectedCategory,
    );
    final selected = selectedIndex < 0 ? null : entries[selectedIndex];
    final colors = List.generate(
      entries.length,
      (i) => _categoryColors[i % _categoryColors.length],
    );
    return _panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: _sectionHeading(
                  'Cơ cấu chi tiêu',
                  Icons.donut_large_rounded,
                ),
              ),
              if (selected != null)
                TextButton(
                  onPressed: () => setState(() => _selectedCategory = null),
                  child: const Text('Tổng chi'),
                ),
            ],
          ),
          if (entries.isEmpty)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: Text('Chưa có khoản chi trong kỳ.')),
            )
          else ...[
            const SizedBox(height: 10),
            Center(
              child: SizedBox(
                width: 160,
                height: 160,
                child: GestureDetector(
                  onTapUp: (event) {
                    final offset = event.localPosition - const Offset(80, 80);
                    if (offset.distance < 54) {
                      setState(() => _selectedCategory = null);
                      return;
                    }
                    if (offset.distance > 80) {
                      return;
                    }
                    final angle =
                        (math.atan2(offset.dy, offset.dx) +
                            math.pi / 2 +
                            2 * math.pi) %
                        (2 * math.pi);
                    var end = 0.0;
                    for (var i = 0; i < entries.length; i++) {
                      end += 2 * math.pi * entries[i].value / report.expense;
                      if (angle < end) {
                        setState(() => _selectedCategory = entries[i].key);
                        break;
                      }
                    }
                  },
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      CustomPaint(
                        size: const Size(160, 160),
                        painter: _DonutPainter(
                          amounts: entries.map((e) => e.value).toList(),
                          colors: colors,
                          selectedIndex: selectedIndex,
                        ),
                      ),
                      SizedBox(
                        width: 112,
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 180),
                          child: Column(
                            key: ValueKey(selected?.key ?? 'total'),
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                selected == null
                                    ? 'Tổng chi'
                                    : CategoryScope.of(context)
                                          .label(selected.key),
                                maxLines: 2,
                                textAlign: TextAlign.center,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: _muted,
                                  fontSize: 12,
                                ),
                              ),
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  _money(selected?.value ?? report.expense),
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 17,
                                  ),
                                ),
                              ),
                              if (selected != null)
                                Text(
                                  '${(selected.value / report.expense * 100).toStringAsFixed(2).replaceAll('.', ',')}%',
                                  style: TextStyle(
                                    color: colors[selectedIndex],
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            for (var i = 0; i < entries.length; i++)
              Material(
                color: i == selectedIndex
                    ? AppColors.primarySoft
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(12),
                child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                  leading: CircleAvatar(
                    radius: 19,
                    backgroundColor: colors[i].withValues(alpha: .13),
                    foregroundColor: colors[i],
                    child: Icon(
                      CategoryScope.of(context).find(entries[i].key) == null
                          ? _categoryIcon(entries[i].key)
                          : categoryIcon(
                              CategoryScope.of(context)
                                  .find(entries[i].key)!
                                  .icon,
                            ),
                      size: 20,
                    ),
                  ),
                  title: Text(
                    CategoryScope.of(context).label(entries[i].key),
                    style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                    ),
                  ),
                  subtitle: Text(_money(entries[i].value)),
                  trailing: Text(
                    '${(entries[i].value / report.expense * 100).toStringAsFixed(2).replaceAll('.', ',')}%',
                  ),
                  selected: i == selectedIndex,
                  onTap: () => setState(
                    () => _selectedCategory = i == selectedIndex
                        ? null
                        : entries[i].key,
                  ),
                ),
              ),
            const SizedBox(height: 4),
            OutlinedButton.icon(
              onPressed: () {
                final matches =
                    items
                        .where(
                          (t) =>
                              t.isExpense &&
                              (selected == null ||
                                  (t.category.trim().isEmpty
                                          ? 'Khác'
                                          : t.category) ==
                                      selected.key),
                        )
                        .toList()
                      ..sort(
                        (a, b) => b.effectiveDate!.compareTo(a.effectiveDate!),
                      );
                _showTransactionSheet(
                  context,
                  selected == null
                      ? 'Các khoản chi'
                      : CategoryScope.of(context).label(selected.key),
                  '${matches.length} khoản chi · ${_money(selected?.value ?? report.expense)}',
                  matches,
                  walletNames,
                );
              },
              icon: const Icon(Icons.receipt_long_outlined),
              label: Text(
                selected == null
                    ? 'Xem các khoản chi'
                    : 'Xem giao dịch danh mục',
              ),
            ),
          ],
        ],
      ),
    );
  }

  IconData _categoryIcon(String category) => switch (category) {
    'Ăn uống' => Icons.restaurant_outlined,
    'Mua sắm' => Icons.shopping_bag_outlined,
    'Di chuyển' => Icons.directions_bus_outlined,
    'Học tập' => Icons.school_outlined,
    'Sức khỏe' => Icons.medical_services_outlined,
    _ => Icons.category_outlined,
  };

  Widget _sectionHeading(String text, IconData icon) {
    return Row(
      children: [
        Icon(icon, size: 20, color: _blue),
        const SizedBox(width: 9),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(
              color: _ink,
              fontSize: 16,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
      ],
    );
  }

  Widget _panel({required Widget child}) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0B213A72),
            blurRadius: 16,
            offset: Offset(0, 5),
          ),
        ],
      ),
      child: Material(type: MaterialType.transparency, child: child),
    );
  }
}

/// Full-month mode uses exclusive end boundaries. For the current month,
/// include today (only already recorded data), not future calendar days.
class FullMonthComparisonWindow {
  const FullMonthComparisonWindow._(
    this.currentStart,
    this.currentEnd,
    this.previousStart,
    this.previousEnd,
    this.isCurrentMonth,
  );

  final DateTime currentStart;
  final DateTime currentEnd;
  final DateTime previousStart;
  final DateTime previousEnd;
  final bool isCurrentMonth;

  static FullMonthComparisonWindow? forMonth(DateTime month, DateTime now) {
    final start = DateTime(month.year, month.month);
    final thisMonth = DateTime(now.year, now.month);
    if (start.isAfter(thisMonth)) return null;
    final isCurrent = start == thisMonth;
    return FullMonthComparisonWindow._(
      start,
      isCurrent
          ? DateTime(now.year, now.month, now.day + 1)
          : DateTime(start.year, start.month + 1),
      DateTime(start.year, start.month - 1),
      start,
      isCurrent,
    );
  }
}

/// Use the recorded date; older records fall back to their creation time.
List<MoneyTransaction> comparisonTransactionsInPeriod(
  Iterable<MoneyTransaction> items,
  String? walletId,
  DateTime start,
  DateTime end,
) => items.where((item) {
  final date = item.effectiveDate?.toLocal();
  return (walletId == null || item.walletId == walletId) &&
      item.amount > 0 &&
      (item.isIncome || item.isExpense) &&
      date != null &&
      !date.isBefore(start) &&
      date.isBefore(end);
}).toList();

/// Cùng số ngày đã hoàn tất từ đầu hai tháng; không so sánh ngày đang diễn ra.
class MonthComparisonWindow {
  const MonthComparisonWindow._(
    this.currentStart,
    this.previousStart,
    this.days,
  );
  final DateTime currentStart;
  final DateTime previousStart;
  final int days;
  DateTime get currentEnd =>
      DateTime(currentStart.year, currentStart.month, days + 1);
  DateTime get previousEnd =>
      DateTime(previousStart.year, previousStart.month, days + 1);

  static MonthComparisonWindow? forMonth(DateTime month, DateTime now) {
    final start = DateTime(month.year, month.month);
    final thisMonth = DateTime(now.year, now.month);
    if (start.isAfter(thisMonth)) {
      return null;
    }
    final previous = DateTime(start.year, start.month - 1);
    final currentDays = DateTime(start.year, start.month + 1, 0).day;
    final previousDays = DateTime(start.year, start.month, 0).day;
    final completed = start == thisMonth ? now.day - 1 : currentDays;
    final days = math.min(completed, previousDays);
    if (days <= 0) {
      return null;
    }
    return MonthComparisonWindow._(start, previous, days);
  }
}

/// Tránh chia cho 0; không gán 100% tùy ý khi kỳ trước chưa có giá trị.
double? comparisonPercent(int current, int previous) =>
    previous <= 0 ? null : (current - previous) / previous * 100;

/// Tổng hợp thuần Dart, không truy vấn hay ghi dữ liệu.
class SpendingReview {
  const SpendingReview._(
    this.expenses,
    this.activeDays,
    this.peakDay,
    this.peakAmount,
    this.averageOnSpendingDays,
  );
  final List<MoneyTransaction> expenses;
  final int activeDays;
  final DateTime? peakDay;
  final int peakAmount;
  final int averageOnSpendingDays;
  int get expenseCount => expenses.length;

  factory SpendingReview.fromTransactions(
    List<MoneyTransaction> items,
    DateTime month,
  ) {
    final expenses =
        items.where((t) {
          final date = t.effectiveDate?.toLocal();
          return t.isExpense &&
              t.amount > 0 &&
              date != null &&
              date.year == month.year &&
              date.month == month.month;
        }).toList()..sort((a, b) {
          final amountOrder = b.amount.compareTo(a.amount);
          return amountOrder != 0
              ? amountOrder
              : b.effectiveDate!.compareTo(a.effectiveDate!);
        });
    final perDay = <int, int>{};
    var total = 0;
    for (final t in expenses) {
      final day = t.effectiveDate!.toLocal().day;
      perDay[day] = (perDay[day] ?? 0) + t.amount;
      total += t.amount;
    }
    int? peak;
    var peakAmount = 0;
    for (final entry in perDay.entries) {
      if (entry.value > peakAmount ||
          (entry.value == peakAmount && (peak == null || entry.key < peak))) {
        peak = entry.key;
        peakAmount = entry.value;
      }
    }
    return SpendingReview._(
      List<MoneyTransaction>.unmodifiable(expenses),
      perDay.length,
      peak == null ? null : DateTime(month.year, month.month, peak),
      peakAmount,
      perDay.isEmpty ? 0 : (total / perDay.length).round(),
    );
  }
}

class _MonthlyReport {
  _MonthlyReport({
    required this.income,
    required this.expense,
    required this.count,
    required this.categories,
  });

  final int income;
  final int expense;
  final int count;
  final Map<String, int> categories;

  factory _MonthlyReport.fromTransactions(List<MoneyTransaction> items) {
    var income = 0;
    var expense = 0;
    var count = 0;
    final categories = <String, int>{};

    for (final item in items) {
      if (item.amount <= 0) continue;
      if (item.isIncome) {
        count++;
        income += item.amount;
      } else if (item.isExpense) {
        count++;
        expense += item.amount;
        final category = item.category.trim().isEmpty ? 'Khác' : item.category;
        categories[category] = (categories[category] ?? 0) + item.amount;
      }
    }

    return _MonthlyReport(
      income: income,
      expense: expense,
      count: count,
      categories: categories,
    );
  }
}

class _DonutPainter extends CustomPainter {
  const _DonutPainter({
    required this.amounts,
    required this.colors,
    this.selectedIndex = -1,
  });
  final int selectedIndex;

  final List<int> amounts;
  final List<Color> colors;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final rect = Rect.fromCircle(center: center, radius: size.width / 2 - 12);
    final total = amounts.fold<int>(
      0,
      (currentTotal, value) => currentTotal + value,
    );
    final basePaint = Paint()
      ..color = const Color(0xFFECF0F8)
      ..strokeWidth = 17
      ..style = PaintingStyle.stroke;
    canvas.drawArc(rect, 0, 2 * math.pi, false, basePaint);
    if (total == 0) {
      return;
    }

    var start = -math.pi / 2;
    for (var i = 0; i < amounts.length; i++) {
      final sweep = 2 * math.pi * amounts[i] / total;
      final paint = Paint()
        ..color = selectedIndex < 0 || selectedIndex == i
            ? colors[i]
            : colors[i].withValues(alpha: .25)
        ..strokeWidth = selectedIndex == i ? 22 : 17
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.butt;
      canvas.drawArc(rect, start, sweep, false, paint);
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(covariant _DonutPainter oldDelegate) => true;
}

/// Nhóm dữ liệu của tháng đang chọn, không thay đổi kỳ báo cáo.
enum CashFlowPeriod { day, week, month }

class CashFlowBucket {
  const CashFlowBucket({
    required this.start,
    required this.end,
    required this.income,
    required this.expense,
  });

  final DateTime start;
  final DateTime end; // Ngày cuối, tính cả ngày này.
  final int income;
  final int expense;
  int get difference => income - expense;
}

List<CashFlowBucket> buildCashFlowBuckets(
  List<MoneyTransaction> items,
  DateTime month,
  CashFlowPeriod period,
) {
  final lastDay = DateTime(month.year, month.month + 1, 0).day;
  final groupSize = switch (period) {
    CashFlowPeriod.day => 1,
    CashFlowPeriod.week => 7,
    CashFlowPeriod.month => lastDay,
  };
  final count = (lastDay + groupSize - 1) ~/ groupSize;
  final incomes = List<int>.filled(count, 0);
  final expenses = List<int>.filled(count, 0);
  for (final item in items) {
    final date = item.effectiveDate?.toLocal();
    if (date == null ||
        date.year != month.year ||
        date.month != month.month ||
        item.amount <= 0) {
      continue;
    }
    final index = (date.day - 1) ~/ groupSize;
    if (item.isIncome) {
      incomes[index] += item.amount;
    } else if (item.isExpense) {
      expenses[index] += item.amount;
    }
  }
  return List.generate(
    count,
    (i) => CashFlowBucket(
      start: DateTime(month.year, month.month, i * groupSize + 1),
      end: DateTime(
        month.year,
        month.month,
        math.min((i + 1) * groupSize, lastDay),
      ),
      income: incomes[i],
      expense: expenses[i],
    ),
    growable: false,
  );
}

/// Giao dịch hợp lệ theo khoảng ngày địa phương (bao gồm ngày cuối).
List<MoneyTransaction> transactionsForBucket(
  List<MoneyTransaction> items,
  CashFlowBucket bucket,
) {
  final endExclusive = DateTime(
    bucket.end.year,
    bucket.end.month,
    bucket.end.day + 1,
  );
  return items.where((t) {
    final date = t.effectiveDate?.toLocal();
    return date != null &&
        !date.isBefore(bucket.start) &&
        date.isBefore(endExclusive) &&
        t.amount > 0 &&
        (t.isIncome || t.isExpense);
  }).toList()..sort((a, b) => b.effectiveDate!.compareTo(a.effectiveDate!));
}

Widget _transactionDetail(
  BuildContext context,
  MoneyTransaction t,
  Map<String, String> walletNames,
) {
  final date = t.effectiveDate?.toLocal();
  final dateText = date == null
      ? 'Chưa có ngày'
      : '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}';
  final digits = t.amount.toString().replaceAllMapped(
    RegExp(r'(\d)(?=(\d{3})+(?!\d))'),
    (m) => '${m[1]}.',
  );
  final tone = t.isIncome ? AppColors.income : AppColors.expense;
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          t.isIncome ? Icons.south_west : Icons.north_east,
          color: tone,
          size: 20,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                CategoryScope.of(context).label(t.category),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              Text(
                '${t.isIncome ? '+' : '−'}$digits ₫',
                style: TextStyle(color: tone, fontWeight: FontWeight.w700),
              ),
              Text(
                '$dateText · ${walletNames[t.walletId] ?? 'Ví'}',
                style: const TextStyle(color: AppColors.muted, fontSize: 12),
              ),
              if (t.note.isNotEmpty)
                Text(t.note, style: const TextStyle(fontSize: 12)),
            ],
          ),
        ),
      ],
    ),
  );
}

void _showTransactionSheet(
  BuildContext context,
  String title,
  String subtitle,
  List<MoneyTransaction> items,
  Map<String, String> walletNames,
) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    backgroundColor: Colors.white,
    builder: (ctx) => SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(ctx).height * .76,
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
                  Text(title, style: Theme.of(ctx).textTheme.titleLarge),
                  Text(
                    subtitle,
                    style: const TextStyle(
                      color: AppColors.muted,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                padding: const EdgeInsets.symmetric(horizontal: 20),
                itemCount: items.length,
                separatorBuilder: (_, _) => const Divider(),
                itemBuilder: (context, i) =>
                    _transactionDetail(context, items[i], walletNames),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
              child: FilledButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Đóng'),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

enum _FlowSeries { both, income, expense }

/// Trục số tiền với các bước 1, 2, 5 nhân lũy thừa của 10.
class CashFlowScale {
  const CashFlowScale({required this.step, required this.intervals});
  final int step;
  final int intervals;
  int get top => step * intervals;

  factory CashFlowScale.forPeak(int peak) {
    if (peak <= 0) {
      return const CashFlowScale(step: 1000, intervals: 5);
    }
    final target = (peak + 4) ~/ 5;
    var base = 1;
    while (base * 10 < target) {
      base *= 10;
    }
    final step = [
      base,
      base * 2,
      base * 5,
      base * 10,
    ].firstWhere((value) => value >= target);
    return CashFlowScale(step: step, intervals: (peak + step - 1) ~/ step);
  }
}

class CashFlowCard extends StatefulWidget {
  const CashFlowCard({
    super.key,
    required this.items,
    required this.month,
    this.walletNames = const {},
  });
  final List<MoneyTransaction> items;
  final DateTime month;
  final Map<String, String> walletNames;

  @override
  State<CashFlowCard> createState() => _CashFlowCardState();
}

class _CashFlowCardState extends State<CashFlowCard> {
  CashFlowPeriod _period = CashFlowPeriod.week;
  bool _showTable = false;
  _FlowSeries _series = _FlowSeries.both;
  DateTime? _highlighted;
  bool get _showIncome => _series != _FlowSeries.expense;
  bool get _showExpense => _series != _FlowSeries.income;
  final _scroll = ScrollController();
  static const _plotHeight = 180.0;
  static const _topPad = 10.0;
  static const _labelHeight = 38.0;
  static const _axisWidth = 54.0;
  static const _green = AppColors.income;
  static const _red = AppColors.expense;
  static const _muted = AppColors.muted;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  String _money(int value) {
    final grouped = value.abs().toString().replaceAllMapped(
      RegExp(r'(\d)(?=(\d{3})+(?!\d))'),
      (m) => '${m[1]}.',
    );
    return '${value < 0 ? '−' : ''}$grouped ₫';
  }

  String _two(int value) => value.toString().padLeft(2, '0');
  String _date(DateTime date) => '${_two(date.day)}/${_two(date.month)}';
  String _range(CashFlowBucket bucket) => bucket.start == bucket.end
      ? _date(bucket.start)
      : '${_date(bucket.start)} – ${_date(bucket.end)}';

  String _axisLabel(int value) {
    if (value == 0) {
      return '0';
    }
    final divisor = value >= 1000000000
        ? 1000000000
        : value >= 1000000
        ? 1000000
        : value >= 1000
        ? 1000
        : 1;
    final suffix = switch (divisor) {
      1000000000 => ' tỷ',
      1000000 => ' tr',
      1000 => 'k',
      _ => '',
    };
    final scaled = value / divisor;
    final text = scaled.toStringAsFixed(3).replaceFirst(RegExp(r'\.?0+$'), '');
    return '${text.replaceAll('.', ',')}$suffix';
  }

  String _shortLabel(CashFlowBucket bucket, int index) => switch (_period) {
    CashFlowPeriod.day => _two(bucket.start.day),
    CashFlowPeriod.week =>
      'T${index + 1}\n${_two(bucket.start.day)}–${_two(bucket.end.day)}',
    CashFlowPeriod.month => '${_two(bucket.start.month)}/${bucket.start.year}',
  };

  void _scrollToLatestDay() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients || _period != CashFlowPeriod.day) {
        return;
      }
      final days = buildCashFlowBuckets(widget.items, widget.month, _period);
      final index = days.lastIndexWhere(
        (b) => (_showIncome && b.income > 0) || (_showExpense && b.expense > 0),
      );
      if (index < 0) {
        return;
      }
      final position = _scroll.position;
      if (!position.hasContentDimensions) {
        return;
      }
      final width =
          (position.maxScrollExtent + position.viewportDimension) / days.length;
      _scroll.jumpTo(
        (index * width - position.viewportDimension / 2 + width / 2)
            .clamp(0.0, position.maxScrollExtent)
            .toDouble(),
      );
    });
  }

  void _selectPeriod(Set<CashFlowPeriod> selected) {
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() {
      _period = selected.first;
      _highlighted = null;
      _showTable = false;
    });
    if (_period == CashFlowPeriod.day) _scrollToLatestDay();
  }

  void _showDetails(CashFlowBucket bucket) {
    setState(() => _highlighted = bucket.start);
    final matches = transactionsForBucket(widget.items, bucket);
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Chi tiết dòng tiền'),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${_range(bucket)}/${bucket.start.year}',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 16),
            _detailLine('Tổng thu', bucket.income, _green),
            const SizedBox(height: 8),
            _detailLine('Tổng chi', bucket.expense, _red),
            const Divider(height: 24),
            _detailLine(
              'Thu trừ chi',
              bucket.difference,
              bucket.difference < 0 ? _red : AppColors.ink,
            ),
            if (matches.isNotEmpty) ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () {
                  Navigator.pop(dialogContext);
                  _showBucketTransactions(bucket, matches);
                },
                icon: const Icon(Icons.receipt_long_outlined),
                label: Text('Xem ${matches.length} giao dịch'),
              ),
            ],
            if (bucket.income == 0 && bucket.expense == 0) ...[
              const SizedBox(height: 12),
              const Text('Không có thu chi được ghi nhận trong khoảng này.'),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Đóng'),
          ),
        ],
      ),
    );
  }

  void _showBucketTransactions(
    CashFlowBucket bucket,
    List<MoneyTransaction> matches,
  ) {
    _showTransactionSheet(
      context,
      'Giao dịch ${_range(bucket)}/${bucket.start.year}',
      '${matches.length} giao dịch',
      matches,
      widget.walletNames,
    );
  }

  Widget _detailLine(String title, int amount, Color color) => Row(
    children: [
      Expanded(child: Text(title)),
      Flexible(
        child: Text(
          _money(amount),
          textAlign: TextAlign.end,
          style: TextStyle(color: color, fontWeight: FontWeight.w700),
        ),
      ),
    ],
  );

  // At least one series stays visible; legend doubles as a filter.
  void _toggleSeries(bool income) {
    final next = income
        ? (_series == _FlowSeries.both ? _FlowSeries.expense : _FlowSeries.both)
        : (_series == _FlowSeries.both ? _FlowSeries.income : _FlowSeries.both);
    if ((income && !_showExpense) || (!income && !_showIncome)) {
      return;
    }
    setState(() {
      _series = next;
      _highlighted = null;
    });
    if (_period == CashFlowPeriod.day) {
      _scrollToLatestDay();
    }
  }

  Widget _seriesChip(bool income) {
    final visible = income ? _showIncome : _showExpense;
    final color = income ? _green : _red;
    return FilterChip(
      key: ValueKey(
        income ? 'cash-flow-toggle-income' : 'cash-flow-toggle-expense',
      ),
      avatar: Icon(
        visible ? Icons.visibility_outlined : Icons.visibility_off_outlined,
        size: 18,
        color: visible ? color : _muted,
      ),
      label: Text(
        income ? 'Thu nhập' : 'Chi tiêu',
        style: TextStyle(color: visible ? AppColors.ink : _muted),
      ),
      selected: visible,
      showCheckmark: false,
      selectedColor: color.withValues(alpha: .10),
      shape: const StadiumBorder(),
      onSelected: (income ? _showExpense : _showIncome)
          ? (_) => _toggleSeries(income)
          : null,
    );
  }

  Widget _bar(int amount, int top, Color color, double width, Key key) =>
      SizedBox(
        key: key,
        width: width,
        height: _plotHeight * amount / top,
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [color.withValues(alpha: .74), color],
            ),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(5)),
          ),
        ),
      );

  Widget _chart(List<CashFlowBucket> buckets, CashFlowScale scale) {
    const height = _topPad + _plotHeight + _labelHeight;
    final daily = _period == CashFlowPeriod.day;
    return SizedBox(
      height: height,
      child: Row(
        children: [
          SizedBox(
            width: _axisWidth,
            child: Stack(
              children: [
                for (var i = 0; i <= scale.intervals; i++)
                  Positioned(
                    top: _topPad + _plotHeight * i / scale.intervals - 8,
                    right: 6,
                    left: 0,
                    height: 16,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: Text(
                        _axisLabel(scale.top - i * scale.step),
                        style: const TextStyle(color: _muted, fontSize: 10),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final groupWidth = math.max(
                  daily ? 44.0 : 48.0,
                  constraints.maxWidth / buckets.length,
                );
                final contentWidth = groupWidth * buckets.length;
                final barWidth = math.min(
                  _series == _FlowSeries.both ? 22.0 : 36.0,
                  (groupWidth - 10) / (_series == _FlowSeries.both ? 2 : 1),
                );
                return Scrollbar(
                  controller: _scroll,
                  thumbVisibility: daily,
                  child: SingleChildScrollView(
                    controller: _scroll,
                    scrollDirection: Axis.horizontal,
                    child: SizedBox(
                      width: contentWidth,
                      height: height,
                      child: Stack(
                        children: [
                          for (var i = 0; i <= scale.intervals; i++)
                            Positioned(
                              left: 0,
                              right: 0,
                              top: _topPad + _plotHeight * i / scale.intervals,
                              child: Container(
                                height: 1,
                                color: const Color(0xFFE2E8F2),
                              ),
                            ),
                          Positioned.fill(
                            child: Row(
                              children: [
                                for (var i = 0; i < buckets.length; i++)
                                  SizedBox(
                                    width: groupWidth,
                                    child: Semantics(
                                      button: true,
                                      label:
                                          '${_range(buckets[i])}: Thu ${_money(buckets[i].income)}, Chi ${_money(buckets[i].expense)}',
                                      child: Material(
                                        color: _highlighted == buckets[i].start
                                            ? AppColors.primarySoft
                                            : Colors.transparent,
                                        borderRadius: BorderRadius.circular(8),
                                        child: InkWell(
                                          borderRadius: BorderRadius.circular(
                                            8,
                                          ),
                                          onTap: () => _showDetails(buckets[i]),
                                          child: Column(
                                            children: [
                                              const SizedBox(height: _topPad),
                                              SizedBox(
                                                height: _plotHeight,
                                                child: Row(
                                                  mainAxisAlignment:
                                                      MainAxisAlignment.center,
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.end,
                                                  children: [
                                                    if (_showIncome)
                                                      _bar(
                                                        buckets[i].income,
                                                        scale.top,
                                                        _green,
                                                        barWidth,
                                                        ValueKey(
                                                          'cash-flow-income-$i',
                                                        ),
                                                      ),
                                                    if (_showIncome &&
                                                        _showExpense)
                                                      const SizedBox(width: 4),
                                                    if (_showExpense)
                                                      _bar(
                                                        buckets[i].expense,
                                                        scale.top,
                                                        _red,
                                                        barWidth,
                                                        ValueKey(
                                                          'cash-flow-expense-$i',
                                                        ),
                                                      ),
                                                  ],
                                                ),
                                              ),
                                              const SizedBox(height: 4),
                                              SizedBox(
                                                height: 25,
                                                width: groupWidth - 4,
                                                child: FittedBox(
                                                  fit: BoxFit.scaleDown,
                                                  child: Text(
                                                    _shortLabel(buckets[i], i),
                                                    textAlign: TextAlign.center,
                                                    style: const TextStyle(
                                                      color: _muted,
                                                      fontSize: 10,
                                                      height: 1.2,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final buckets = buildCashFlowBuckets(widget.items, widget.month, _period);
    final peak = buckets.fold<int>(
      0,
      (runningTotal, bucket) => math.max(
        runningTotal,
        math.max(
          _showIncome ? bucket.income : 0,
          _showExpense ? bucket.expense : 0,
        ),
      ),
    );
    final scale = CashFlowScale.forPeak(peak);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(
              Icons.bar_chart_rounded,
              color: AppColors.primary,
              size: 20,
            ),
            const SizedBox(width: 9),
            const Expanded(
              child: Text(
                'Dòng tiền',
                style: TextStyle(
                  color: AppColors.ink,
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            IconButton(
              tooltip: 'Cách đọc biểu đồ',
              icon: const Icon(Icons.info_outline, size: 20),
              onPressed: () => showDialog<void>(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: const Text('Dòng tiền'),
                  content: const Text(
                    'Ngày, tuần và tháng là cách nhóm giao dịch trong tháng đang chọn. Tuần gồm 7 ngày từ đầu tháng. Bộ lọc chỉ thay đổi cột và trục tiền; chi tiết vẫn gồm cả thu và chi. Giao dịch được nhóm theo ngày tạo.',
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('Đóng'),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          '${widget.month.month}/${widget.month.year} · Chạm cột để xem',
          style: const TextStyle(color: _muted, fontSize: 12),
        ),
        const SizedBox(height: 12),
        Center(
          child: SegmentedButton<CashFlowPeriod>(
            showSelectedIcon: false,
            style: ButtonStyle(
              backgroundColor: WidgetStateProperty.resolveWith(
                (states) => states.contains(WidgetState.selected)
                    ? AppColors.primary
                    : AppColors.background,
              ),
              foregroundColor: WidgetStateProperty.resolveWith(
                (states) => states.contains(WidgetState.selected)
                    ? Colors.white
                    : AppColors.ink,
              ),
              side: const WidgetStatePropertyAll(
                BorderSide(color: AppColors.border),
              ),
            ),
            segments: const [
              ButtonSegment(value: CashFlowPeriod.day, label: Text('Ngày')),
              ButtonSegment(value: CashFlowPeriod.week, label: Text('Tuần')),
              ButtonSegment(value: CashFlowPeriod.month, label: Text('Tháng')),
            ],
            selected: {_period},
            onSelectionChanged: _selectPeriod,
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [_seriesChip(true), _seriesChip(false)],
        ),
        const SizedBox(height: 4),
        const Text(
          'Chạm Thu nhập / Chi tiêu để lọc',
          style: TextStyle(color: _muted, fontSize: 12),
        ),
        const SizedBox(height: 8),
        if (peak == 0)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Center(
              child: Text('Chưa có dữ liệu cho loại dòng tiền đang chọn.'),
            ),
          )
        else ...[
          const Text(
            'Đơn vị: ₫ (k = nghìn, tr = triệu, tỷ)',
            style: TextStyle(color: _muted, fontSize: 11),
          ),
          const SizedBox(height: 8),
          _chart(buckets, scale),
          const SizedBox(height: 8),
          if (_period == CashFlowPeriod.day)
            const Text(
              'Vuốt ngang để xem các ngày khác.',
              style: TextStyle(color: _muted, fontSize: 12),
            ),
          for (final bucket in buckets.where((b) => b.start == _highlighted))
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(top: 6),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: AppColors.background,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _range(bucket),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 12,
                    runSpacing: 4,
                    children: [
                      Text(
                        'Thu: ${_money(bucket.income)}',
                        style: const TextStyle(
                          color: _green,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        'Chi: ${_money(bucket.expense)}',
                        style: const TextStyle(
                          color: _red,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                  TextButton(
                    onPressed: () => _showDetails(bucket),
                    child: const Text('Xem chi tiết'),
                  ),
                ],
              ),
            ),
        ],
        const SizedBox(height: 8),
        TextButton.icon(
          onPressed: () => setState(() => _showTable = !_showTable),
          icon: Icon(_showTable ? Icons.expand_less : Icons.expand_more),
          label: Text(_showTable ? 'Ẩn bảng chi tiết' : 'Xem bảng chi tiết'),
        ),
        if (_showTable)
          for (final bucket in buckets)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                _range(bucket),
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 13,
                ),
              ),
              subtitle: Text(
                'Thu ${_money(bucket.income)}\nChi ${_money(bucket.expense)}',
                style: const TextStyle(fontSize: 12),
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _showDetails(bucket),
            ),
      ],
    );
  }
}
