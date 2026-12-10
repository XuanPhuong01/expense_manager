import '../utils/transaction_dates.dart';
import '../widgets/draft_exit_guard.dart';
import 'category_management_screen.dart';
import '../widgets/category_scope.dart';
import '../theme/app_theme.dart';

import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';

import '../utils/receipt_details.dart';
import 'receipt_scan_screen.dart' show ReceiptMoneyFormatter;

import '../services/transaction_maintenance_service.dart';

class EditTransactionScreen extends StatefulWidget {
  const EditTransactionScreen({
    super.key,
    required this.transactionId,
    required this.initialData,
  });

  final String transactionId;
  final Map<String, dynamic> initialData;

  @override
  State<EditTransactionScreen> createState() => _EditTransactionScreenState();
}

class _EditTransactionScreenState extends State<EditTransactionScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _amountController;
  late final TextEditingController _noteController;
  late String _type;
  late String _category;
  bool _saving = false;
  DateTime? _changedDay;
  DateTime get _effectiveDay =>
      _changedDay ??
      transactionEffectiveDate(widget.initialData) ??
      DateTime.now();
  Future<void> _pickOccurrence() async {
    final today = transactionDay(DateTime.now());
    final current = transactionDay(_effectiveDay);
    final created = widget.initialData['createdAt'];
    final latest = created is Timestamp
        ? transactionDay(created.toDate())
        : today;
    final last = latest.isAfter(today) || latest.year < 1900 ? today : latest;
    final selected = await showDatePicker(
      context: context,
      initialDate: current.isAfter(last) || current.year < 1900
          ? last
          : current,
      firstDate: DateTime(1900),
      lastDate: last,
    );
    if (mounted && selected != null) {
      setState(() => _changedDay = selected);
    }
  }

  @override
  void initState() {
    super.initState();
    final data = widget.initialData;
    _type = data['type'] == 'income' ? 'income' : 'expense';
    _category =
        (data['category'] as String?) ??
        (_type == 'expense' ? 'Khác' : 'Thu nhập khác');
    _amountController = TextEditingController(
      text: formatReceiptMoney(((data['amount'] as num?) ?? 0).toInt()),
    );
    _noteController = TextEditingController(
      text: (data['note'] as String?) ?? '',
    );
  }

  @override
  void dispose() {
    _amountController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || _formKey.currentState?.validate() != true) return;
    final amount = int.tryParse(
      _amountController.text.replaceAll('.', '').trim(),
    );
    if (amount == null) return;
    setState(() => _saving = true);
    try {
      await TransactionMaintenanceService().updateTransaction(
        transactionId: widget.transactionId,
        type: _type,
        amount: amount,
        category: _category,
        note: _noteController.text,
        occurredAt: _changedDay,
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Không thể sửa giao dịch: $error. Nếu ví đã lưu trữ, hãy khôi phục ví trước.',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final catalog = CategoryScope.of(context);
    final categories = catalog.choices(_type, selected: _category);

    final original = widget.initialData;
    final dirty =
        _changedDay != null ||
        _type != (original['type'] == 'income' ? 'income' : 'expense') ||
        _category !=
            ((original['category'] as String?) ??
                (_type == 'expense' ? 'Khác' : 'Thu nhập khác')) ||
        _amountController.text !=
            formatReceiptMoney(((original['amount'] as num?) ?? 0).toInt()) ||
        _noteController.text != ((original['note'] as String?) ?? '');
    return DraftExitGuard(
      dirty: dirty,
      busy: _saving,
      child: Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(title: const Text('Sửa giao dịch')),
        body: SingleChildScrollView(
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
                      onSelectionChanged: _saving
                          ? null
                          : (value) => setState(() {
                              _type = value.first;
                              _category = _type == 'expense'
                                  ? 'Ăn uống'
                                  : 'Lương';
                            }),
                    ),
                    const SizedBox(height: 20),
                    TextFormField(
                      controller: _amountController,
                      onChanged: (_) => setState(() {}),
                      enabled: !_saving,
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
                        if (amount == null ||
                            amount <= 0 ||
                            amount > 999999999999) {
                          return 'Hãy nhập số tiền hợp lệ';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 16),
                    DropdownButtonFormField<String>(
                      key: ValueKey((_type, _category)),
                      initialValue: _category,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Danh mục',
                        prefixIcon: Icon(Icons.category_outlined),
                      ),
                      items: categories
                          .map(
                            (category) => DropdownMenuItem(
                              value: category,
                              child: Text(
                                catalog.label(category),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          )
                          .toList(),
                      onChanged: _saving
                          ? null
                          : (value) => setState(() => _category = value!),
                    ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton.icon(
                        onPressed: _saving || !CategoryScope.available(context)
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
                    const SizedBox(height: 16),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.event_outlined),
                      title: Text(
                        'Ngày ghi nhận: ${formatReceiptDate(_effectiveDay)}',
                      ),
                      subtitle: const Text(
                        'Thay đổi ngày sẽ chuyển khoản thu/chi sang kỳ tương ứng.',
                      ),
                      trailing: const Icon(Icons.edit_calendar_outlined),
                      onTap: _saving ? null : _pickOccurrence,
                    ),
                    TextFormField(
                      controller: _noteController,
                      onChanged: (_) => setState(() {}),
                      enabled: !_saving,
                      maxLength: 200,
                      maxLines: 3,
                      decoration: const InputDecoration(
                        labelText: 'Ghi chú',
                        prefixIcon: Icon(Icons.notes_outlined),
                      ),
                    ),
                    const SizedBox(height: 10),
                    const Text(
                      'Giữ nguyên ví và ngày tạo giao dịch. Khi sửa số tiền, '
                      'ứng dụng tự tính lại số dư ví.',
                    ),
                    const SizedBox(height: 18),
                    FilledButton.icon(
                      onPressed: _saving ? null : _save,
                      icon: _saving
                          ? const SizedBox(
                              height: 16,
                              width: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.save_outlined),
                      label: const Text('Lưu thay đổi'),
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
