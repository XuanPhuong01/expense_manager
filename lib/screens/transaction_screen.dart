import '../utils/transaction_dates.dart';
import '../widgets/draft_exit_guard.dart';
import 'category_management_screen.dart';
import '../widgets/category_scope.dart';
import '../theme/app_theme.dart';

import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../services/transaction_service.dart';
import '../services/budget_service.dart';
import '../utils/budget_insights.dart';
import '../widgets/budget_daily_hint.dart';
import '../models/category_model.dart';
import '../utils/transaction_view_helpers.dart';
import 'receipt_scan_screen.dart';
import '../utils/receipt_details.dart';
import '../utils/receipt_duplicate.dart';

class TransactionScreen extends StatefulWidget {
  const TransactionScreen({
    super.key,
    this.openScanner = false,
    this.initialWalletId,
    this.initialType = 'expense',
    this.initialCategory,
  });

  final bool openScanner;
  final String? initialWalletId;
  final String initialType;
  final String? initialCategory;

  @override
  State<TransactionScreen> createState() => _TransactionScreenState();
}

class _TransactionScreenState extends State<TransactionScreen> {
  final _formKey = GlobalKey<FormState>();

  final _amountController = TextEditingController();
  final _noteController = TextEditingController();

  bool _isSaving = false;
  bool _isScanning = false;
  bool _isPreviewing = false;

  String _type = 'expense';
  String _category = 'Ăn uống';
  String? _walletId;
  String? _walletName;
  bool _walletReady = false;

  Stream<QuerySnapshot<Map<String, dynamic>>>? _walletStream;

  void _setAmount(int amount) {
    final text = formatReceiptMoney(amount);
    _amountController.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  bool _validateForm() {
    if (!_walletReady) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Chưa tải được danh sách ví. Hãy kiểm tra kết nối.'),
        ),
      );
      return false;
    }
    if (_formKey.currentState?.validate() != true) {
      return false;
    }
    _formKey.currentState!.save();
    return true;
  }

  DateTime? _receiptDate;
  DateTime? _occurredAt;
  DateTime get _effectiveDay => _occurredAt ?? transactionDay(DateTime.now());
  Future<void> _pickOccurrence() async {
    final now = transactionDay(DateTime.now());
    final selected = await showDatePicker(
      context: context,
      initialDate: _effectiveDay,
      firstDate: DateTime(1900),
      lastDate: now,
    );
    if (mounted && selected != null) {
      setState(() => _occurredAt = selected);
    }
  }

  String? _lastAutoNote;
  bool _fromReceipt = false;
  String? _receiptMerchant;

  String get _noteForSave {
    final note = _noteController.text.trim();
    final date = _receiptDate;
    if (date == null) {
      return note;
    }
    final suffix = 'Ngày hóa đơn: ${formatReceiptDate(date)}';
    return note.isEmpty ? suffix : '$note | $suffix';
  }

  @override
  void initState() {
    super.initState();
    _type = widget.initialType == 'income' ? 'income' : 'expense';
    _category =
        widget.initialCategory ?? (_type == 'income' ? 'Lương' : 'Ăn uống');
    _walletId = widget.initialWalletId;
    if (widget.openScanner) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _scanReceipt();
      });
    }
  }

  @override
  void dispose() {
    _amountController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  // Nhan ket qua OCR, chi dien du lieu vao form, KHONG ghi Firestore.
  Future<void> _scanReceipt() async {
    if (_isSaving || _isScanning) {
      return;
    }
    setState(() => _isScanning = true);

    try {
      final result = await Navigator.of(context).push<ReceiptScanResult>(
        MaterialPageRoute<ReceiptScanResult>(
          builder: (_) => const ReceiptScanScreen(),
        ),
      );

      if (!mounted || result == null) {
        return;
      }

      setState(() {
        _fromReceipt = true;
        _receiptMerchant = result.merchant;
        _type = 'expense';
        _category = result.category.isNotEmpty ? result.category : 'Khác';
        _amountController.text = formatReceiptMoney(result.amount);
        _receiptDate = result.receiptDate;
        final currentNote = _noteController.text.trim();
        if (currentNote.isEmpty || currentNote == _lastAutoNote) {
          final merchant = result.merchant?.trim() ?? '';
          final nextNote = merchant.isEmpty ? 'Hóa đơn' : 'Hóa đơn: $merchant';
          _noteController.text = nextNote;
          _lastAutoNote = nextNote;
        }
      });

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Đã điền thông tin hóa đơn. Hãy kiểm tra số tiền, ví, danh mục và ngày trước khi lưu.',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Không thể mở màn quét hóa đơn: $error')),
      );
    } finally {
      if (mounted) setState(() => _isScanning = false);
    }
  }

  // Read-only preview: the actual save still uses the existing atomic transaction.
  Future<void> _previewTransaction() async {
    if (_isSaving || _isScanning || _isPreviewing) {
      return;
    }
    if (!_validateForm()) {
      return;
    }
    final uid = FirebaseAuth.instance.currentUser?.uid;
    final walletId = _walletId;
    final amount = int.tryParse(
      _amountController.text.replaceAll('.', '').trim(),
    );
    if (uid == null || walletId == null || amount == null || amount <= 0) {
      return;
    }
    final isExpense = _type == 'expense';
    final category = _category;
    final label = CategoryScope.of(context).label(category);
    final note = _noteForSave;
    final now = DateTime.now();
    final chosenDay = _effectiveDay;
    final start = DateTime(chosenDay.year, chosenDay.month);
    final end = DateTime(chosenDay.year, chosenDay.month + 1);
    final ref = FirebaseFirestore.instance.collection('users').doc(uid);
    const options = GetOptions(source: Source.server);
    const timeout = Duration(seconds: 8);
    FocusScope.of(context).unfocus();
    setState(() => _isPreviewing = true);
    var saveAfterPreview = false;
    try {
      final wallet = await ref
          .collection('wallets')
          .doc(walletId)
          .get(options)
          .timeout(timeout);
      if (wallet.metadata.isFromCache || wallet.metadata.hasPendingWrites) {
        throw StateError('Số dư chưa được xác nhận từ máy chủ.');
      }
      final walletData = wallet.data();
      if (walletData?['archived'] == true) {
        throw StateError('Ví đã lưu trữ. Hãy chọn ví khác hoặc khôi phục ví.');
      }
      final balance = walletData?['balance'];
      if (balance is! num) {
        throw StateError('Không đọc được số dư ví.');
      }
      int? limit;
      int? spent;
      bool budgetAvailable = false;
      if (isExpense) {
        try {
          final key = CategoryCatalog.budgetKey(category);
          final budget = await ref
              .collection('budgets')
              .doc('${BudgetService.monthKey(chosenDay)}_$key')
              .get(options)
              .timeout(timeout);
          if (budget.metadata.isFromCache || budget.metadata.hasPendingWrites) {
            throw StateError('Hạn mức chưa được xác nhận từ máy chủ.');
          }
          final rawLimit = budget.data()?['limit'];
          if (rawLimit is num && rawLimit > 0) {
            limit = rawLimit.toInt();
            final month = await ref
                .collection('transactions')
                .where(
                  'createdAt',
                  isGreaterThanOrEqualTo: Timestamp.fromDate(start),
                )
                .get(options)
                .timeout(timeout);
            if (month.metadata.isFromCache || month.metadata.hasPendingWrites) {
              throw StateError('Giao dịch chưa được xác nhận từ máy chủ.');
            }
            var runningTotal = 0;
            for (final doc in month.docs) {
              final data = doc.data();
              if (transactionInPeriod(data, start, end) &&
                  data['type'] == 'expense' &&
                  CategoryCatalog.budgetKey(
                        data['category'] as String? ?? '',
                      ) ==
                      key &&
                  data['amount'] is num) {
                runningTotal += (data['amount'] as num).toInt();
              }
            }
            spent = runningTotal;
          }
          budgetAvailable = true;
        } catch (_) {
          // Do not present unknown data as zero.
          budgetAvailable = false;
        }
      }
      if (!mounted || FirebaseAuth.instance.currentUser?.uid != uid) {
        return;
      }
      final impact = TransactionImpact(
        balance: balance.toInt(),
        amount: amount,
        isExpense: isExpense,
        spent: spent,
        limit: limit,
      );
      final remaining = impact.remaining;
      final budgetLimit = limit;
      final budgetSpent = spent;
      String money(int n) => '${formatReceiptMoney(n)} đ';
      saveAfterPreview =
          await showDialog<bool>(
            context: context,
            builder: (dialogContext) => AlertDialog(
              title: const Text('Xem trước giao dịch'),
              scrollable: true,
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${isExpense ? 'Khoản chi' : 'Khoản thu'} · $label'),
                  const SizedBox(height: 8),
                  Text(
                    '${isExpense ? '−' : '+'}${money(amount)}',
                    style: TextStyle(
                      fontSize: 23,
                      fontWeight: FontWeight.bold,
                      color: isExpense ? AppColors.expense : AppColors.income,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text('Ví: ${walletData?['name'] ?? _walletName ?? 'Ví'}'),
                  Text('Ngày ghi nhận: ${formatReceiptDate(chosenDay)}'),
                  Text('Số dư hiện tại: ${money(impact.balance)}'),
                  Text(
                    'Số dư dự kiến: ${money(impact.nextBalance)}',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  if (isExpense && impact.nextBalance < 0)
                    const Text(
                      'Khoản chi vượt số dư ví. Số dư dự kiến âm.',
                      style: TextStyle(color: AppColors.expense),
                    ),
                  if (isExpense) ...[
                    const Divider(height: 24),
                    Text(
                      'Ngân sách ${chosenDay.month}/${chosenDay.year}',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    if (!budgetAvailable)
                      const Text('Chưa tải được dữ liệu ngân sách từ máy chủ.')
                    else if (budgetLimit == null)
                      const Text('Danh mục này chưa có hạn mức.')
                    else if (remaining != null) ...[
                      Text('Đã chi trước giao dịch: ${money(budgetSpent!)}'),
                      Text(
                        'Dự kiến đã chi: ${money(impact.nextSpending!)} / ${money(budgetLimit)}',
                      ),
                      Text(
                        remaining < 0
                            ? 'Dự kiến vượt ${money(-remaining)}'
                            : 'Dự kiến còn ${money(remaining)}',
                        style: TextStyle(
                          color: remaining < 0
                              ? AppColors.expense
                              : AppColors.income,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      BudgetDailyHint(
                        insights: BudgetInsights.calculate(
                          limit: budgetLimit,
                          spent: impact.nextSpending!,
                          month: chosenDay,
                          today: now,
                        ),
                        label: 'Sau khi lưu, gợi ý chi thêm',
                      ),
                    ],
                  ],
                  if (note.isNotEmpty) ...[
                    const Divider(height: 24),
                    Text('Ghi chú: $note'),
                  ],
                  const SizedBox(height: 14),
                  const Text(
                    'Chỉ là ước tính tại thời điểm đọc dữ liệu; chưa lưu giao dịch. Số dư và ngân sách có thể thay đổi trước khi lưu.',
                    style: TextStyle(color: AppColors.muted, fontSize: 12),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext, false),
                  child: const Text('Quay lại'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(dialogContext, true),
                  child: const Text('Lưu giao dịch'),
                ),
              ],
            ),
          ) ??
          false;
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Không thể xem trước số dư. Kiểm tra mạng và thử lại.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isPreviewing = false);
      }
    }
    if (saveAfterPreview &&
        mounted &&
        FirebaseAuth.instance.currentUser?.uid == uid) {
      await _saveTransaction();
    }
  }

  // Server read only, scoped to the signed-in account, across all wallets.
  // A warning is advisory: identical amounts may be legitimate purchases.
  Future<bool> _reviewDuplicate({
    required String uid,
    required int amount,
    required String? merchant,
    required DateTime? receiptDate,
  }) async {
    var high = 0;
    var possible = 0;
    var incomplete = false;
    try {
      final snapshot = await FirebaseFirestore.instance
          .collection('users')
          .doc(uid)
          .collection('transactions')
          .where('amount', isEqualTo: amount)
          .limit(201)
          .get(const GetOptions(source: Source.server))
          .timeout(const Duration(seconds: 12));
      incomplete =
          snapshot.docs.length > 200 ||
          snapshot.metadata.hasPendingWrites ||
          snapshot.metadata.isFromCache;
      final now = DateTime.now();
      for (final doc in snapshot.docs.take(200)) {
        final data = doc.data();
        final created = data['createdAt'];
        final risk = receiptDuplicateRisk(
          amount: amount,
          type: 'expense',
          merchant: merchant,
          receiptDate: receiptDate,
          existing: data,
          existingCreatedAt: created is Timestamp ? created.toDate() : null,
          now: now,
        );
        if (risk == ReceiptDuplicateRisk.high) {
          high++;
        }
        if (risk == ReceiptDuplicateRisk.possible) {
          possible++;
        }
      }
    } catch (_) {
      incomplete = true;
    }
    if (!mounted) {
      return false;
    }
    if (high == 0 && possible == 0 && !incomplete) {
      return true;
    }
    final messages = <String>[
      if (high > 0)
        'Có $high giao dịch cùng số tiền, cửa hàng và ngày hóa đơn.',
      if (possible > 0) 'Có $possible giao dịch có dấu hiệu tương tự.',
      if (incomplete) 'Chưa kiểm tra được đầy đủ dữ liệu trên máy chủ. Hãy kiểm tra lịch sử trước khi quyết định.',
      'Số tiền: ${formatReceiptMoney(amount)} đ. Đây là cảnh báo, không khẳng định hai hóa đơn giống nhau.',
    ];
    return await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (dialogContext) => AlertDialog(
            title: Text(
              high + possible > 0
                  ? 'Có thể trùng hóa đơn'
                  : 'Chưa kiểm tra được hóa đơn trùng',
            ),
            scrollable: true,
            content: Text(messages.join('\n\n')),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('Quay lại kiểm tra'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('Vẫn lưu giao dịch'),
              ),
            ],
          ),
        ) ??
        false;
  }

  // Lưu giao dịch vào Firebase
  Future<void> _saveTransaction() async {
    if (_isSaving || _isScanning || _isPreviewing) {
      return;
    }

    if (!_validateForm()) {
      return;
    }

    if (_walletId == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Vui lòng chọn ví')));
      return;
    }

    final amount = int.tryParse(
      _amountController.text.replaceAll('.', '').trim(),
    );

    if (amount == null || amount <= 0) {
      return;
    }

    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) {
      return;
    }
    final walletId = _walletId!;
    final type = _type;
    final category = _category;
    final note = _noteForSave;
    final receiptDate = _receiptDate;
    final merchant = _receiptMerchant;
    final recordedDay = _effectiveDay;
    final checkReceipt = _fromReceipt && type == 'expense';
    FocusScope.of(context).unfocus();
    setState(() {
      _isSaving = true;
    });

    try {
      if (checkReceipt) {
        final proceed = await _reviewDuplicate(
          uid: uid,
          amount: amount,
          merchant: merchant,
          receiptDate: receiptDate,
        );
        if (!mounted || !proceed) {
          return;
        }
      }
      if (!mounted) {
        return;
      }
      if (FirebaseAuth.instance.currentUser?.uid != uid) {
        throw StateError('Phiên đăng nhập đã thay đổi. Vui lòng thử lại.');
      }
      await TransactionService().addTransaction(
        walletId: walletId,
        type: type,
        amount: amount,
        category: category,
        note: note,
        occurredAt: recordedDay,
        receiptDate: receiptDate,
      );

      if (!mounted) {
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Lưu giao dịch thành công!')),
      );

      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) {
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            e is FirebaseException && e.code == 'permission-denied'
                ? 'Không được phép lưu giao dịch. Kiểm tra ví và danh mục rồi thử lại.'
                : 'Chưa xác nhận được giao dịch. Kiểm tra lịch sử và kết nối trước khi thử lại.',
          ),
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _isSaving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;

    if (user == null) {
      return const Scaffold(body: Center(child: Text('Vui lòng đăng nhập')));
    }

    final wallets = FirebaseFirestore.instance
        .collection('users')
        .doc(user.uid)
        .collection('wallets');

    final catalog = CategoryScope.of(context);
    final categories = catalog.choices(_type, selected: _category);
    final categoryAvailable = catalog.choices(_type).contains(_category);

    return DraftExitGuard(
      dirty:
          _occurredAt != null ||
          EntryInput.hasDraft(
            amount: _amountController.text,
            note: _noteController.text,
            fromReceipt: _fromReceipt,
          ),
      busy: _isSaving || _isPreviewing || _isScanning,
      child: Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(title: const Text('Thêm giao dịch')),
        body: AbsorbPointer(
          absorbing: _isSaving || _isPreviewing,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Card(
              color: Colors.white,
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Form(
                  key: _formKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text(
                        'Loại giao dịch',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),

                      const SizedBox(height: 12),

                      SegmentedButton<String>(
                        segments: const [
                          ButtonSegment(
                            value: 'expense',
                            label: Text('Khoản chi'),
                            icon: Icon(Icons.arrow_upward),
                          ),
                          ButtonSegment(
                            value: 'income',
                            label: Text('Khoản thu'),
                            icon: Icon(Icons.arrow_downward),
                          ),
                        ],
                        selected: {_type},
                        onSelectionChanged: (values) {
                          setState(() {
                            _type = values.first;
                            _category = _type == 'expense'
                                ? 'Ăn uống'
                                : 'Lương';
                            if (_type == 'income') {
                              _fromReceipt = false;
                              _receiptDate = null;
                              _receiptMerchant = null;
                              if (_noteController.text.trim() ==
                                  _lastAutoNote) {
                                _noteController.clear();
                              }
                              _lastAutoNote = null;
                            }
                          });
                        },
                      ),

                      const SizedBox(height: 20),

                      // Nhập số tiền
                      TextFormField(
                        controller: _amountController,
                        onChanged: (_) => setState(() {}),
                        keyboardType: TextInputType.number,
                        inputFormatters: [ReceiptMoneyFormatter()],
                        decoration: InputDecoration(
                          labelText: 'Số tiền (VND)',
                          prefixIcon: const Icon(Icons.payments_outlined),
                          suffixIcon: _amountController.text.isEmpty
                              ? null
                              : IconButton(
                                  tooltip: 'Xóa số tiền',
                                  onPressed: () =>
                                      setState(() => _amountController.clear()),
                                  icon: const Icon(Icons.clear),
                                ),
                        ),
                        validator: (value) {
                          final amount = int.tryParse(
                            (value ?? '').replaceAll('.', ''),
                          );

                          if (!EntryInput.validAmount(amount)) {
                            return 'Nhập từ 1 đến 999.999.999.999 đ';
                          }

                          return null;
                        },
                      ),

                      const SizedBox(height: 12),

                      if (!_fromReceipt) ...[
                        const Text(
                          'Chọn nhanh số tiền',
                          style: TextStyle(
                            fontSize: 12,
                            color: AppColors.muted,
                          ),
                        ),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            for (final amount in QuickEntry.amounts(_type))
                              ChoiceChip(
                                label: Text('${formatReceiptMoney(amount)} đ'),
                                selected:
                                    int.tryParse(
                                      _amountController.text.replaceAll(
                                        '.',
                                        '',
                                      ),
                                    ) ==
                                    amount,
                                onSelected: (_) =>
                                    setState(() => _setAmount(amount)),
                              ),
                          ],
                        ),
                        const SizedBox(height: 12),
                      ],
                      if (_type == 'expense') ...[
                        // OCR ho tro dien so tien, nguoi dung van xac nhan truoc khi luu.
                        OutlinedButton.icon(
                          onPressed: (_isSaving || _isScanning)
                              ? null
                              : _scanReceipt,
                          icon: _isScanning
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.document_scanner_outlined),
                          label: Text(
                            _isScanning
                                ? 'Đang mở quét hóa đơn...'
                                : 'Quét hóa đơn (OCR)',
                          ),
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          'Chọn/chụp ảnh hóa đơn, kiểm tra số tiền nhận dạng rồi tiếp tục.',
                          style: TextStyle(fontSize: 12, color: Colors.black54),
                        ),

                        const SizedBox(height: 20),
                      ],

                      // Chọn ví từ Firestore
                      StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                        key: const ValueKey('transaction-wallet-stream'),
                        stream: _walletStream ??= wallets.snapshots(
                          includeMetadataChanges: true,
                        ),
                        builder: (context, snapshot) {
                          _walletReady = snapshot.hasData && !snapshot.hasError;
                          if (snapshot.hasError || !snapshot.hasData) {
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (snapshot.hasError)
                                  const Text('Không thể tải ví')
                                else ...[
                                  const LinearProgressIndicator(),
                                  const SizedBox(height: 8),
                                  const Text('Đang tải danh sách ví...'),
                                ],
                                TextButton.icon(
                                  onPressed: () => setState(() {
                                    _walletReady = false;
                                    _walletStream = wallets.snapshots(
                                      includeMetadataChanges: true,
                                    );
                                  }),
                                  icon: const Icon(Icons.refresh),
                                  label: const Text('Tải lại danh sách ví'),
                                ),
                              ],
                            );
                          }

                          final docs = snapshot.data!.docs
                              .where((doc) => doc.data()['archived'] != true)
                              .toList();

                          if (docs.isEmpty) {
                            _walletReady = false;
                            return const Text(
                              'Không có ví đang sử dụng. Hãy tạo hoặc khôi phục ví.',
                            );
                          }

                          final selectedId = QuickEntry.walletSelection(
                            _walletId,
                            docs.map((doc) => doc.id).toList(),
                          );
                          return DropdownButtonFormField<String>(
                            key: ValueKey('wallet-$selectedId'),
                            initialValue: selectedId,
                            onSaved: (value) {
                              _walletId = value;
                              _walletName = value == null
                                  ? null
                                  : docs
                                            .firstWhere(
                                              (doc) => doc.id == value,
                                            )
                                            .data()['name']
                                        as String?;
                            },
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: 'Chọn ví',
                              prefixIcon: Icon(Icons.account_balance_wallet),
                            ),
                            items: docs.map((doc) {
                              return DropdownMenuItem<String>(
                                value: doc.id,
                                child: Text(
                                  '${doc.data()['name'] ?? 'Ví'} · ${doc.data()['balance'] is num ? '${formatReceiptMoney((doc.data()['balance'] as num).toInt())} đ' : 'Chưa rõ số dư'}',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              );
                            }).toList(),
                            onChanged: (value) {
                              setState(() {
                                _walletId = value;

                                if (value != null) {
                                  final selected = docs.firstWhere(
                                    (doc) => doc.id == value,
                                  );

                                  _walletName =
                                      selected.data()['name'] as String? ??
                                      'Ví';
                                }
                              });
                            },
                            validator: (value) {
                              if (value == null) {
                                return 'Vui lòng chọn ví';
                              }

                              return null;
                            },
                          );
                        },
                      ),

                      const SizedBox(height: 20),

                      if (!categoryAvailable)
                        const Text(
                          'Danh mục cũ chưa tải được hoặc đã lưu trữ. Hãy chọn danh mục đang sử dụng.',
                          style: TextStyle(color: AppColors.warning),
                        ),
                      // Chọn danh mục
                      DropdownButtonFormField<String>(
                        isExpanded: true,
                        key: ValueKey('$_type-$_category'),
                        initialValue: _category,
                        decoration: const InputDecoration(
                          labelText: 'Danh mục',
                        ),
                        items: categories.map((category) {
                          return DropdownMenuItem<String>(
                            value: category,
                            child: Row(
                              children: [
                                Icon(
                                  categoryIcon(
                                    catalog.find(category)?.icon ??
                                        QuickEntry.iconKey(category),
                                  ),
                                  size: 18,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    catalog.label(category),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                          );
                        }).toList(),
                        validator: (value) =>
                            value == null ||
                                !catalog.choices(_type).contains(value)
                            ? 'Chọn danh mục đang sử dụng'
                            : null,
                        onChanged: (value) {
                          if (value != null) {
                            setState(() => _category = value);
                          }
                        },
                      ),

                      const SizedBox(height: 20),

                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton.icon(
                          onPressed:
                              !CategoryScope.available(context) || _isSaving
                              ? null
                              : () async {
                                  final id = await createCategory(
                                    context,
                                    _type,
                                  );
                                  if (mounted && id != null) {
                                    setState(() => _category = id);
                                  }
                                },
                          icon: const Icon(Icons.add),
                          label: const Text('Tạo danh mục mới'),
                        ),
                      ),
                      if (_fromReceipt) ...[
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton.icon(
                            onPressed: () => setState(() {
                              _fromReceipt = false;
                              _receiptDate = null;
                              _receiptMerchant = null;
                              if (_noteController.text.trim() ==
                                  _lastAutoNote) {
                                _noteController.clear();
                              }
                              _lastAutoNote = null;
                            }),
                            icon: const Icon(Icons.link_off),
                            label: const Text(
                              'Bỏ thông tin hóa đơn (giữ số tiền)',
                            ),
                          ),
                        ),
                      ],
                      if (_receiptDate != null) ...[
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.calendar_today_outlined),
                          title: Text(
                            'Ngày hóa đơn: ${formatReceiptDate(_receiptDate!)}',
                          ),
                          subtitle: const Text(
                            'Ngày trên chứng từ; có thể khác ngày ghi nhận.',
                          ),
                          trailing: IconButton(
                            tooltip: 'Bỏ ngày hóa đơn',
                            onPressed: _isSaving
                                ? null
                                : () => setState(() => _receiptDate = null),
                            icon: const Icon(Icons.clear),
                          ),
                        ),
                        const SizedBox(height: 8),
                      ],
                      // Ghi chú
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.event_outlined),
                        title: Text(
                          'Ngày ghi nhận: ${formatReceiptDate(_effectiveDay)}',
                        ),
                        subtitle: const Text(
                          'Thống kê và ngân sách tính theo ngày này.',
                        ),
                        trailing: const Icon(Icons.edit_calendar_outlined),
                        onTap: _pickOccurrence,
                      ),
                      if (_receiptDate != null &&
                          !_receiptDate!.isAfter(
                            transactionDay(DateTime.now()),
                          ))
                        TextButton.icon(
                          onPressed: () => setState(
                            () => _occurredAt = transactionDay(_receiptDate!),
                          ),
                          icon: const Icon(Icons.event_available),
                          label: const Text(
                            'Dùng ngày hóa đơn làm ngày ghi nhận',
                          ),
                        ),
                      TextFormField(
                        controller: _noteController,
                        onChanged: (_) => setState(() {}),
                        maxLength: 200,
                        maxLines: 2,
                        validator: (_) => _noteForSave.length > 200
                            ? 'Ghi chú cùng ngày hóa đơn không được quá 200 ký tự'
                            : null,
                        decoration: const InputDecoration(
                          labelText: 'Ghi chú (không bắt buộc)',
                          hintText: 'Ví dụ: Ăn trưa',
                          prefixIcon: Icon(Icons.edit_note),
                        ),
                      ),

                      const SizedBox(height: 20),

                      // Nút xem trước
                      OutlinedButton.icon(
                        onPressed: (_isSaving || _isScanning || _isPreviewing)
                            ? null
                            : _previewTransaction,
                        icon: const Icon(Icons.visibility_outlined),
                        label: Text(
                          _isPreviewing
                              ? 'Đang kiểm tra dữ liệu...'
                              : 'Xem trước giao dịch',
                        ),
                      ),

                      const SizedBox(height: 12),

                      // Nút lưu giao dịch
                      FilledButton.icon(
                        onPressed: (_isSaving || _isScanning || _isPreviewing)
                            ? null
                            : _saveTransaction,
                        icon: _isSaving
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.save_outlined),
                        label: Text(
                          _isSaving ? 'Đang lưu...' : 'Lưu giao dịch',
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
