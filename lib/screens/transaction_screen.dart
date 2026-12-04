import 'category_management_screen.dart';
import '../widgets/category_scope.dart';
import '../theme/app_theme.dart';

import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../services/transaction_service.dart';
import 'receipt_scan_screen.dart';
import '../utils/receipt_details.dart';
import '../utils/receipt_duplicate.dart';

class TransactionScreen extends StatefulWidget {
  const TransactionScreen({super.key, this.openScanner = false});

  final bool openScanner;

  @override
  State<TransactionScreen> createState() => _TransactionScreenState();
}

class _TransactionScreenState extends State<TransactionScreen> {
  final _formKey = GlobalKey<FormState>();

  final _amountController = TextEditingController();
  final _noteController = TextEditingController();

  bool _isSaving = false;
  bool _isScanning = false;

  String _type = 'expense';
  String _category = 'Ăn uống';
  String? _walletId;
  String? _walletName;
  DateTime? _receiptDate;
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

  // Xem trước thông tin giao dịch
  void _previewTransaction() {
    if (_formKey.currentState?.validate() != true) {
      return;
    }

    if (_walletId == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Vui lòng chọn ví')));
      return;
    }

    final amount = int.tryParse(_amountController.text.replaceAll('.', ''));

    if (amount == null || amount <= 0) {
      return;
    }

    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Xem trước giao dịch'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Loại: ${_type == 'expense' ? 'Khoản chi' : 'Khoản thu'}'),
            const SizedBox(height: 8),
            Text('Số tiền: ${formatReceiptMoney(amount)} ₫'),
            const SizedBox(height: 8),
            Text('Ví: ${_walletName ?? 'Chưa chọn'}'),
            const SizedBox(height: 8),
            Text('Danh mục: ${CategoryScope.of(context).label(_category)}'),
            const SizedBox(height: 8),
            Text('Ghi chú: $_noteForSave'),
            const SizedBox(height: 16),
            const Text(
              'Đây chỉ là bản xem trước. '
              'Giao dịch chưa được lưu vào Firebase.',
            ),
          ],
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Đóng'),
          ),
        ],
      ),
    );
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
    if (_isSaving || _isScanning) {
      return;
    }

    if (_formKey.currentState?.validate() != true) {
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

      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Lưu giao dịch thất bại: $e')));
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

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: const Text('Thêm giao dịch')),
      body: AbsorbPointer(
        absorbing: _isSaving,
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
                          _category = _type == 'expense' ? 'Ăn uống' : 'Lương';
                        });
                      },
                    ),

                    const SizedBox(height: 20),

                    // Nhập số tiền
                    TextFormField(
                      controller: _amountController,
                      keyboardType: TextInputType.number,
                      inputFormatters: [ReceiptMoneyFormatter()],
                      decoration: const InputDecoration(
                        labelText: 'Số tiền (VND)',
                        prefixIcon: Icon(Icons.payments_outlined),
                      ),
                      validator: (value) {
                        final amount = int.tryParse(
                          (value ?? '').replaceAll('.', ''),
                        );

                        if (amount == null || amount <= 0) {
                          return 'Nhập số tiền lớn hơn 0';
                        }

                        return null;
                      },
                    ),

                    const SizedBox(height: 12),

                    // OCR ho tro dien so tien, nguoi dung van xac nhan truoc khi luu.
                    OutlinedButton.icon(
                      onPressed: (_isSaving || _isScanning)
                          ? null
                          : _scanReceipt,
                      icon: _isScanning
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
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

                    // Chọn ví từ Firestore
                    StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                      stream: wallets.snapshots(),
                      builder: (context, snapshot) {
                        if (snapshot.hasError) {
                          return const Text('Không thể tải ví');
                        }

                        if (!snapshot.hasData) {
                          return const LinearProgressIndicator();
                        }

                        final docs = snapshot.data!.docs;

                        if (docs.isEmpty) {
                          return const Text(
                            'Bạn cần tạo ví trước khi thêm giao dịch.',
                          );
                        }

                        return DropdownButtonFormField<String>(
                          initialValue: _walletId,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Chọn ví',
                            prefixIcon: Icon(Icons.account_balance_wallet),
                          ),
                          items: docs.map((doc) {
                            return DropdownMenuItem<String>(
                              value: doc.id,
                              child: Text(
                                doc.data()['name'] as String? ?? 'Ví',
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
                                    selected.data()['name'] as String? ?? 'Ví';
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

                    // Chọn danh mục
                    DropdownButtonFormField<String>(
                      isExpanded: true,
                      key: ValueKey('$_type-$_category'),
                      initialValue: _category,
                      decoration: const InputDecoration(
                        labelText: 'Danh mục',
                        prefixIcon: Icon(Icons.category_outlined),
                      ),
                      items: categories.map((category) {
                        return DropdownMenuItem<String>(
                          value: category,
                          child: Text(
                            catalog.label(category),
                            overflow: TextOverflow.ellipsis,
                          ),
                        );
                      }).toList(),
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
                                final id = await createCategory(context, _type);
                                if (mounted && id != null) {
                                  setState(() => _category = id);
                                }
                              },
                        icon: const Icon(Icons.add),
                        label: const Text('Tạo danh mục mới'),
                      ),
                    ),
                    if (_receiptDate != null) ...[
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.calendar_today_outlined),
                        title: Text(
                          'Ngày hóa đơn: ${formatReceiptDate(_receiptDate!)}',
                        ),
                        subtitle: const Text(
                          'Lưu trong ghi chú; không đổi ngày tạo giao dịch.',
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
                    TextFormField(
                      controller: _noteController,
                      maxLength: 200,
                      maxLines: 2,
                      validator: (_) => _noteForSave.length > 200
                          ? 'Ghi chú cùng ngày hóa đơn không được quá 200 ký tự'
                          : null,
                      decoration: const InputDecoration(
                        labelText: 'Ghi chú',
                        hintText: 'Ví dụ: Ăn trưa',
                        prefixIcon: Icon(Icons.edit_note),
                      ),
                    ),

                    const SizedBox(height: 20),

                    // Nút xem trước
                    FilledButton.icon(
                      onPressed: _previewTransaction,
                      icon: const Icon(Icons.visibility_outlined),
                      label: const Text('Xem trước giao dịch'),
                    ),

                    const SizedBox(height: 12),

                    // Nút lưu giao dịch
                    FilledButton.icon(
                      onPressed: (_isSaving || _isScanning)
                          ? null
                          : _saveTransaction,
                      icon: _isSaving
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.save_outlined),
                      label: Text(_isSaving ? 'Đang lưu...' : 'Lưu giao dịch'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
