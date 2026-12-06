import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../services/wallet_operation_service.dart';
import '../theme/app_theme.dart';
import '../utils/receipt_details.dart' show formatReceiptMoney;
import '../utils/wallet_operation_math.dart';
import '../utils/wallet_overview.dart';
import 'transaction_history_screen.dart';
import 'transaction_screen.dart';
import 'receipt_scan_screen.dart' show ReceiptMoneyFormatter;

typedef _WalletDoc = QueryDocumentSnapshot<Map<String, dynamic>>;
typedef WalletEditCallback = Future<void> Function(
  BuildContext,
  DocumentReference<Map<String, dynamic>>,
  String,
  String,
);

String _name(_WalletDoc doc) => doc.data()['name'] as String? ?? 'Ví';
int _balance(_WalletDoc doc) => doc.data()['balance'] as int;
bool _archived(_WalletDoc doc) => doc.data()['archived'] == true;
String _money(int n) => '${formatReceiptMoney(n)} đ';
String _signedMoney(int n) => '${n < 0 ? '−' : '+'}${_money(n.abs())}';
Color _deltaColor(int n) => n < 0 ? AppColors.expense : AppColors.income;
IconData _walletIcon(_WalletDoc doc) => switch (doc.data()['type']) {
  'bank' => Icons.account_balance_outlined,
  'savings' => Icons.savings_outlined,
  'ewallet' => Icons.phone_android_outlined,
  _ => Icons.wallet_outlined,
};

class WalletManagementScreen extends StatefulWidget {
  const WalletManagementScreen({
    super.key,
    this.initialWalletId,
    required this.onCreate,
    required this.onEdit,
  });
  final String? initialWalletId;
  final Future<void> Function(BuildContext) onCreate;
  final WalletEditCallback onEdit;

  @override
  State<WalletManagementScreen> createState() => _WalletManagementScreenState();
}

class _WalletManagementScreenState extends State<WalletManagementScreen> {
  final _service = WalletOperationService();
  Stream<QuerySnapshot<Map<String, dynamic>>>? _stream;
  String? _uid;
  String? _selected;
  bool _showArchived = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _selected = widget.initialWalletId;
  }

  Future<void> _run(Future<void> Function() action, String success) async {
    if (_busy) {
      return;
    }
    setState(() => _busy = true);
    try {
      await action();
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(success)));
      }
    } catch (e) {
      if (!mounted) {
        return;
      }
      final message = e is StateError
          ? e.message.toString()
          : e is ArgumentError
          ? e.message.toString()
          : 'Chưa xác nhận được thao tác. Kiểm tra kết nối và lịch sử ví trước khi thử lại.';
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _archive(_WalletDoc doc, bool archive) async {
    if (!WalletOperationMath.canArchive(_balance(doc))) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Ví còn số dư. Chuyển tiền hoặc đối chiếu số dư thực tế trước.',
          ),
        ),
      );
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(archive ? 'Lưu trữ ví?' : 'Khôi phục ví?'),
        content: Text(
          archive
              ? 'Ẩn ${_name(doc)} khỏi danh sách ví đang dùng. Lịch sử vẫn được giữ; cần khôi phục trước khi sửa hoặc xóa giao dịch cũ.'
              : 'Đưa ${_name(doc)} trở lại danh sách ví đang dùng.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Hủy'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(archive ? 'Lưu trữ' : 'Khôi phục'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) {
      return;
    }
    await _run(
      () => _service.setArchived(walletId: doc.id, archived: archive),
      archive ? 'Đã lưu trữ ví.' : 'Đã khôi phục ví.',
    );
  }

  Future<void> _operation(
    _WalletDoc doc,
    List<_WalletDoc> active,
    bool transfer,
  ) async {
    if (_busy) {
      return;
    }
    final targets = active.where((w) => w.id != doc.id).toList();
    if (transfer && targets.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Cần có ít nhất hai ví đang sử dụng.')),
      );
      return;
    }
    final request = await showDialog<_OperationInput>(
      context: context,
      builder: (_) =>
          _OperationDialog(source: doc, wallets: active, transfer: transfer),
    );
    if (request == null || !mounted) {
      return;
    }
    await _run(() async {
      if (transfer) {
        final target = request.target!;
        await _service.transfer(
          fromId: request.source.id,
          toId: target.id,
          amount: request.amount,
          expectedFrom: _balance(request.source),
          expectedTo: _balance(target),
          note: request.note,
        );
      } else {
        await _service.adjust(
          walletId: doc.id,
          actual: request.amount,
          expectedBalance: _balance(doc),
          reason: request.note,
        );
      }
    }, transfer ? 'Đã ghi nhận chuyển tiền nội bộ.' : 'Đã điều chỉnh số dư.');
  }

  void _history(_WalletDoc doc) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TransactionHistoryScreen(initialWalletId: doc.id),
      ),
    );
  }

  void _operationsHistory(_WalletDoc? doc, List<_WalletDoc> all) {
    final names = {for (final w in all) w.id: _name(w)};
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _OperationHistoryScreen(
          uid: _uid!,
          walletId: doc?.id,
          names: names,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) {
      return const Scaffold(body: Center(child: Text('Vui lòng đăng nhập.')));
    }
    if (_uid != uid) {
      _uid = uid;
      _stream = FirebaseFirestore.instance
          .collection('users')
          .doc(uid)
          .collection('wallets')
          .snapshots(includeMetadataChanges: true);
    }
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(title: const Text('Quản lý ví')),
        body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: _stream,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return const Center(child: Text('Không thể tải danh sách ví.'));
            }
            if (!snapshot.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            final all = snapshot.data!.docs;
            if (all.any((w) => w.data()['balance'] is! int)) {
              return const Center(
                child: Text(
                  'Có ví với số dư không hợp lệ. Không thể thực hiện điều chỉnh.',
                ),
              );
            }
            final active = all.where((w) => !_archived(w)).toList();
            final archived = all.where(_archived).toList();
            final shown = _showArchived ? archived : active;
            final confirmed =
                !snapshot.data!.metadata.isFromCache &&
                !snapshot.data!.metadata.hasPendingWrites;
            final enabled = confirmed && !_busy;
            final total = active.fold<int>(
              0,
              (total, w) => total + _balance(w),
            );
            final savings = active
                .where((w) => w.data()['type'] == 'savings')
                .fold<int>(0, (total, w) => total + _balance(w));
            return ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [AppColors.deepBlue, AppColors.primary],
                    ),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'TỔNG SỐ DƯ VÍ ĐANG DÙNG',
                        style: TextStyle(
                          color: Colors.white70,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _money(total),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 26,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const Divider(color: Colors.white38),
                      Text(
                        'Ví thường: ${_money(total - savings)}',
                        style: const TextStyle(color: Colors.white),
                      ),
                      Text(
                        'Tiết kiệm: ${_money(savings)}',
                        style: const TextStyle(color: Colors.white),
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Số dư ghi nhận, không kết nối ngân hàng.',
                        style: TextStyle(color: Colors.white70),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: enabled && active.length >= 2
                            ? () => _operation(active.first, active, true)
                            : null,
                        icon: const Icon(Icons.swap_horiz),
                        label: const Text('Chuyển tiền'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: enabled
                            ? () => widget.onCreate(context)
                            : null,
                        icon: const Icon(Icons.add),
                        label: const Text('Thêm ví'),
                      ),
                    ),
                  ],
                ),
                Card(
                  child: ListTile(
                    leading: const Icon(
                      Icons.history,
                      color: AppColors.primary,
                    ),
                    title: const Text('Lịch sử biến động ví'),
                    subtitle: const Text('Tất cả chuyển tiền và điều chỉnh'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: _busy ? null : () => _operationsHistory(null, all),
                  ),
                ),
                if (_busy) const LinearProgressIndicator(),
                if (!confirmed)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      'Chưa xác nhận được số dư từ máy chủ. Tạm khóa thao tác thay đổi.',
                    ),
                  ),
                const SizedBox(height: 12),
                SegmentedButton<bool>(
                  segments: [
                    ButtonSegment(
                      value: false,
                      label: Text('Đang dùng (${active.length})'),
                    ),
                    ButtonSegment(
                      value: true,
                      label: Text('Lưu trữ (${archived.length})'),
                    ),
                  ],
                  selected: {_showArchived},
                  onSelectionChanged: _busy
                      ? null
                      : (v) => setState(() {
                          _showArchived = v.first;
                          _selected = null;
                        }),
                ),
                const SizedBox(height: 12),
                if (shown.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      _showArchived
                          ? 'Chưa có ví lưu trữ.'
                          : 'Chưa có ví đang dùng. Nhấn Thêm ví để tạo ví.',
                    ),
                  ),
                for (final doc in shown) ...[
                  Card(
                    child: Column(
                      children: [
                        ListTile(
                          leading: CircleAvatar(
                            backgroundColor: AppColors.primarySoft,
                            foregroundColor: AppColors.primary,
                            child: Icon(
                              _archived(doc)
                                  ? Icons.archive_outlined
                                  : _walletIcon(doc),
                            ),
                          ),
                          title: Text(_name(doc)),
                          subtitle: Text(
                            '${WalletOverview.label(doc.data()['type'] as String? ?? 'cash')} · ${_money(_balance(doc))}',
                          ),
                          trailing: Icon(
                            _selected == doc.id
                                ? Icons.expand_less
                                : Icons.expand_more,
                          ),
                          onTap: _busy
                              ? null
                              : () => setState(
                                  () => _selected = _selected == doc.id
                                      ? null
                                      : doc.id,
                                ),
                        ),
                        if (_selected == doc.id) ...[
                          const Divider(height: 1),
                          ListTile(
                            leading: const Icon(Icons.receipt_long_outlined),
                            title: const Text('Lịch sử thu chi'),
                            onTap: _busy ? null : () => _history(doc),
                          ),
                          ListTile(
                            leading: const Icon(Icons.history),
                            title: const Text('Lịch sử biến động ví'),
                            onTap: _busy
                                ? null
                                : () => _operationsHistory(doc, all),
                          ),
                          if (!_archived(doc)) ...[
                            ListTile(
                              leading: const Icon(Icons.add),
                              title: const Text('Thêm giao dịch'),
                              onTap: enabled
                                  ? () => Navigator.of(context).push(
                                      MaterialPageRoute<bool>(
                                        builder: (_) => TransactionScreen(
                                          initialWalletId: doc.id,
                                        ),
                                      ),
                                    )
                                  : null,
                            ),
                            ListTile(
                              leading: const Icon(Icons.swap_horiz),
                              title: const Text('Chuyển tiền nội bộ'),
                              subtitle: const Text('Không tính vào thu chi'),
                              onTap: enabled
                                  ? () => _operation(doc, active, true)
                                  : null,
                            ),
                            ListTile(
                              leading: const Icon(Icons.tune),
                              title: const Text('Điều chỉnh số dư'),
                              subtitle: const Text('Đối chiếu tiền thực tế'),
                              onTap: enabled
                                  ? () => _operation(doc, active, false)
                                  : null,
                            ),
                            ListTile(
                              leading: const Icon(Icons.edit_outlined),
                              title: const Text('Chỉnh sửa tên và loại ví'),
                              onTap: enabled
                                  ? () => widget.onEdit(
                                      context,
                                      doc.reference,
                                      _name(doc),
                                      doc.data()['type'] as String? ?? 'cash',
                                    )
                                  : null,
                            ),
                          ],
                          ListTile(
                            leading: Icon(
                              _archived(doc)
                                  ? Icons.unarchive_outlined
                                  : Icons.archive_outlined,
                            ),
                            title: Text(
                              _archived(doc) ? 'Khôi phục ví' : 'Lưu trữ ví',
                            ),
                            subtitle: Text(
                              _archived(doc)
                                  ? 'Đưa trở lại danh sách sử dụng'
                                  : 'Chỉ áp dụng khi số dư bằng 0',
                            ),
                            onTap: enabled
                                ? () => _archive(doc, !_archived(doc))
                                : null,
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 6),
                ],
                const Padding(
                  padding: EdgeInsets.all(8),
                  child: Text(
                    'Lưu trữ giữ nguyên lịch sử và báo cáo. Không xóa vĩnh viễn ví trong phiên bản này.',
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _OperationInput {
  const _OperationInput(this.amount, this.note, this.source, this.target);
  final int amount;
  final String note;
  final _WalletDoc source;
  final _WalletDoc? target;
}

class _OperationDialog extends StatefulWidget {
  const _OperationDialog({
    required this.source,
    required this.wallets,
    required this.transfer,
  });
  final _WalletDoc source;
  final List<_WalletDoc> wallets;
  final bool transfer;
  @override
  State<_OperationDialog> createState() => _OperationDialogState();
}

class _OperationDialogState extends State<_OperationDialog> {
  final _amount = TextEditingController();
  final _note = TextEditingController();
  late _WalletDoc _source;
  _WalletDoc? _target;
  @override
  void initState() {
    super.initState();
    _source = widget.source;
    final targets = widget.wallets.where((w) => w.id != _source.id).toList();
    if (widget.transfer && targets.length == 1) {
      _target = targets.first;
    }
  }

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  DropdownMenuItem<_WalletDoc> _item(_WalletDoc w) => DropdownMenuItem(
    value: w,
    child: Text(
      '${_name(w)} · ${_money(_balance(w))}',
      overflow: TextOverflow.ellipsis,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final old = _balance(_source);
    final value = int.tryParse(_amount.text.replaceAll('.', ''));
    String? error;
    int? sourceAfter;
    int? targetAfter;
    if (value != null) {
      try {
        if (widget.transfer && _target != null) {
          final result = WalletOperationMath.transfer(
            source: old,
            destination: _balance(_target!),
            amount: value,
          );
          sourceAfter = result.source;
          targetAfter = result.destination;
        } else if (!widget.transfer) {
          WalletOperationMath.adjustment(current: old, actual: value);
          sourceAfter = value;
        }
      } on ArgumentError catch (e) {
        error = e.message.toString();
      } on StateError catch (e) {
        error = e.message.toString();
      }
    }
    final valid =
        sourceAfter != null &&
        error == null &&
        _note.text.trim().length <= 200 &&
        (widget.transfer || _note.text.trim().isNotEmpty);
    final targets = widget.wallets.where((w) => w.id != _source.id).toList();
    return AlertDialog(
      scrollable: true,
      title: Text(widget.transfer ? 'Chuyển tiền nội bộ' : 'Điều chỉnh số dư'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.transfer) ...[
            DropdownButtonFormField<_WalletDoc>(
              key: ValueKey('source-${_source.id}'),
              initialValue: _source,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Ví nguồn'),
              items: widget.wallets.map(_item).toList(),
              onChanged: (w) {
                if (w == null) {
                  return;
                }
                setState(() {
                  _source = w;
                  if (_target?.id == w.id) {
                    _target = null;
                  }
                  final available = widget.wallets
                      .where((x) => x.id != w.id)
                      .toList();
                  if (available.length == 1) {
                    _target = available.first;
                  }
                });
              },
            ),
            Align(
              alignment: Alignment.center,
              child: IconButton(
                tooltip: 'Đổi chiều chuyển tiền',
                onPressed: _target == null
                    ? null
                    : () => setState(() {
                        final oldSource = _source;
                        _source = _target!;
                        _target = oldSource;
                      }),
                icon: const Icon(Icons.swap_vert, color: AppColors.primary),
              ),
            ),
            DropdownButtonFormField<_WalletDoc>(
              key: ValueKey('target-${_source.id}-${_target?.id}'),
              initialValue: _target,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Ví nhận'),
              items: targets.map(_item).toList(),
              onChanged: (w) => setState(() => _target = w),
            ),
          ] else ...[
            Text(
              _name(_source),
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            Text('Số dư đang ghi nhận: ${_money(old)}'),
          ],
          const SizedBox(height: 12),
          TextField(
            controller: _amount,
            keyboardType: TextInputType.number,
            inputFormatters: [ReceiptMoneyFormatter()],
            decoration: InputDecoration(
              labelText: widget.transfer
                  ? 'Số tiền chuyển (VND)'
                  : 'Số dư thực tế (VND)',
              errorText: error,
              suffixIcon: _amount.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Xóa số tiền',
                      onPressed: () => setState(_amount.clear),
                      icon: const Icon(Icons.close),
                    ),
            ),
            onChanged: (_) => setState(() {}),
          ),
          if (widget.transfer)
            Wrap(
              spacing: 6,
              children: [
                for (final n in [100000, 500000, 1000000])
                  ActionChip(
                    label: Text(_money(n)),
                    onPressed: n > old
                        ? null
                        : () => setState(
                            () => _amount.text = formatReceiptMoney(n),
                          ),
                  ),
                ActionChip(
                  label: const Text('Toàn bộ'),
                  onPressed: old <= 0
                      ? null
                      : () => setState(
                          () => _amount.text = formatReceiptMoney(old),
                        ),
                ),
              ],
            )
          else
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () =>
                    setState(() => _amount.text = formatReceiptMoney(old)),
                child: const Text('Dùng số dư hiện tại'),
              ),
            ),
          const SizedBox(height: 8),
          TextField(
            controller: _note,
            maxLength: 200,
            decoration: InputDecoration(
              labelText: widget.transfer
                  ? 'Ghi chú (không bắt buộc)'
                  : 'Lý do điều chỉnh (bắt buộc)',
            ),
            onChanged: (_) => setState(() {}),
          ),
          if (!widget.transfer)
            Wrap(
              spacing: 6,
              children: [
                for (final reason in [
                  'Đối chiếu số dư',
                  'Nhập nhầm',
                  'Kiểm đếm lại',
                ])
                  ActionChip(
                    label: Text(reason),
                    onPressed: () => setState(() => _note.text = reason),
                  ),
              ],
            ),
          if (sourceAfter != null) ...[
            const Divider(),
            Text(
              '${_name(_source)} sau thao tác: ${_money(sourceAfter)}',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            if (targetAfter != null)
              Text('${_name(_target!)} sau chuyển: ${_money(targetAfter)}'),
            if (!widget.transfer)
              Text(
                'Chênh lệch: ${_signedMoney(sourceAfter - old)}',
                style: TextStyle(
                  color: _deltaColor(sourceAfter - old),
                  fontWeight: FontWeight.w600,
                ),
              ),
          ],
          const SizedBox(height: 8),
          Text(
            widget.transfer
                ? 'Chỉ ghi nhận luân chuyển giữa các ví, không chuyển tiền thật và không làm thay đổi tổng thu chi.'
                : 'Chỉ điều chỉnh theo số tiền thực tế. Chênh lệch được lưu riêng, không tính vào thu chi.',
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Hủy'),
        ),
        FilledButton(
          onPressed: value != null && valid
              ? () => Navigator.pop(
                  context,
                  _OperationInput(value, _note.text.trim(), _source, _target),
                )
              : null,
          child: const Text('Xác nhận'),
        ),
      ],
    );
  }
}

class _OperationHistoryScreen extends StatefulWidget {
  const _OperationHistoryScreen({
    required this.uid,
    required this.walletId,
    required this.names,
  });
  final String uid;
  final String? walletId;
  final Map<String, String> names;
  @override
  State<_OperationHistoryScreen> createState() =>
      _OperationHistoryScreenState();
}

class _OperationHistoryScreenState extends State<_OperationHistoryScreen> {
  late final _user = FirebaseFirestore.instance
      .collection('users')
      .doc(widget.uid);
  late final _stream =
      (widget.walletId == null
              ? _user.collection('walletOperations')
              : _user
                    .collection('walletOperations')
                    .where('walletIds', arrayContains: widget.walletId))
          .snapshots(includeMetadataChanges: true);
  late final _walletStream = _user
      .collection('wallets')
      .snapshots(includeMetadataChanges: true);
  final _service = WalletOperationService();
  String _filter = 'all';
  bool _busy = false;
  String _walletName(dynamic id) => widget.names[id] ?? 'Ví';

  bool _eligible(
    String id,
    Map<String, dynamic> data,
    Map<String, _WalletDoc> wallets,
  ) {
    bool latest(dynamic walletId, dynamic expected) {
      final w = wallets[walletId];
      return w != null &&
          !_archived(w) &&
          w.data()['lastOperationId'] == id &&
          w.data()['balance'] == expected;
    }

    if (id.isEmpty ||
        id.length > 123 ||
        id.startsWith('undo_') ||
        !latest(data['fromId'], data['afterFrom'])) {
      return false;
    }
    if (data['kind'] == 'transfer') {
      return latest(data['toId'], data['afterTo']);
    }
    return data['kind'] == 'adjustment' && (data['beforeFrom'] as int) >= 0;
  }

  Future<void> _reverse(String id, Map<String, dynamic> data) async {
    if (_busy) {
      return;
    }
    final transfer = data['kind'] == 'transfer';
    final from = _walletName(data['fromId']);
    final to = _walletName(data['toId']);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          transfer ? 'Hoàn tác chuyển tiền?' : 'Hoàn tác điều chỉnh?',
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (transfer)
              Text('$to → $from · ${_money(data['amount'] as int)}'),
            const SizedBox(height: 8),
            Text(
              '$from: ${_money(data['afterFrom'] as int)} → ${_money(data['beforeFrom'] as int)}',
            ),
            if (transfer)
              Text(
                '$to: ${_money(data['afterTo'] as int)} → ${_money(data['beforeTo'] as int)}',
              ),
            const SizedBox(height: 12),
            const Text(
              'Ứng dụng tạo một bản ghi đối ứng, giữ nguyên lịch sử cũ. Chỉ thực hiện nếu số dư và bản ghi gần nhất vẫn khớp.',
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Hủy'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Hoàn tác'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || _busy) {
      return;
    }
    setState(() => _busy = true);
    try {
      await _service.reverse(operationId: id, expectedUid: widget.uid);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Đã ghi nhận hoàn tác. Lịch sử gốc vẫn được giữ.'),
          ),
        );
      }
    } catch (e) {
      if (!mounted) {
        return;
      }
      final message = e is StateError
          ? e.message.toString()
          : e is ArgumentError
          ? e.message.toString()
          : 'Chưa xác nhận được thao tác. Kiểm tra lịch sử trước khi thử lại.';
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: Scaffold(
      appBar: AppBar(title: const Text('Lịch sử biến động ví')),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: _stream,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return const Center(child: Text('Không thể tải lịch sử.'));
          }
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final docs = snapshot.data!.docs.toList()
            ..sort(
              (a, b) =>
                  ((b.data()['createdAt'] as Timestamp?)
                              ?.millisecondsSinceEpoch ??
                          0)
                      .compareTo(
                        (a.data()['createdAt'] as Timestamp?)
                                ?.millisecondsSinceEpoch ??
                            0,
                      ),
            );
          final ids = docs.map((d) => d.id).toSet();
          final shown = docs
              .where((d) => _filter == 'all' || d.data()['kind'] == _filter)
              .toList();
          return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: _walletStream,
            builder: (context, walletSnapshot) {
              final wallets = <String, _WalletDoc>{
                for (final w in walletSnapshot.data?.docs ?? <_WalletDoc>[])
                  w.id: w,
              };
              final confirmed =
                  !snapshot.data!.metadata.isFromCache &&
                  !snapshot.data!.metadata.hasPendingWrites &&
                  walletSnapshot.hasData &&
                  !walletSnapshot.hasError &&
                  !walletSnapshot.data!.metadata.isFromCache &&
                  !walletSnapshot.data!.metadata.hasPendingWrites;
              return ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Text(
                    widget.walletId == null
                        ? 'Tất cả ví'
                        : _walletName(widget.walletId),
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const Text(
                    'Chuyển tiền và điều chỉnh không tính vào báo cáo thu chi.',
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final item in const [
                        ('all', 'Tất cả'),
                        ('transfer', 'Chuyển tiền'),
                        ('adjustment', 'Điều chỉnh'),
                      ])
                        ChoiceChip(
                          label: Text(item.$2),
                          selected: _filter == item.$1,
                          onSelected: _busy
                              ? null
                              : (_) => setState(() => _filter = item.$1),
                        ),
                    ],
                  ),
                  if (_busy) const LinearProgressIndicator(),
                  if (!confirmed)
                    const Text(
                      'Dữ liệu chưa được máy chủ xác nhận. Tạm khóa hoàn tác.',
                    ),
                  if (shown.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(20),
                      child: Text('Chưa có biến động phù hợp.'),
                    ),
                  for (final doc in shown) ...[
                    _historyCard(
                      doc.id,
                      doc.data(),
                      wallets,
                      confirmed && !_busy,
                      ids.contains('undo_${doc.id}'),
                    ),
                    const SizedBox(height: 8),
                  ],
                ],
              );
            },
          );
        },
      ),
    ),
  );

  Widget _historyCard(
    String id,
    Map<String, dynamic> data,
    Map<String, _WalletDoc> wallets,
    bool enabled,
    bool reversed,
  ) {
    final transfer = data['kind'] == 'transfer';
    final incoming = transfer && data['toId'] == widget.walletId;
    final global = widget.walletId == null;
    final delta = transfer && !incoming && !global
        ? -(data['amount'] as int)
        : data['amount'] as int;
    final before = (incoming ? data['beforeTo'] : data['beforeFrom']) as int;
    final after = (incoming ? data['afterTo'] : data['afterFrom']) as int;
    final date = (data['createdAt'] as Timestamp?)?.toDate().toLocal();
    final note = data['note'] as String? ?? '';
    final isReversal = id.startsWith('undo_');
    final color = transfer && global ? AppColors.primary : _deltaColor(delta);
    final eligible = !reversed && _eligible(id, data, wallets);
    final title = transfer
        ? '${_walletName(data['fromId'])} → ${_walletName(data['toId'])}'
        : 'Điều chỉnh ${_walletName(data['fromId'])}';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CircleAvatar(
                  backgroundColor: AppColors.primarySoft,
                  foregroundColor: color,
                  child: Icon(transfer ? Icons.swap_horiz : Icons.tune),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      Text(
                        transfer && global
                            ? _money(delta)
                            : _signedMoney(delta),
                        style: TextStyle(
                          color: color,
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      if (date != null)
                        Text(
                          '${date.day}/${date.month}/${date.year} ${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}',
                          style: const TextStyle(color: AppColors.muted),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            const Divider(),
            if (transfer && global) ...[
              Text(
                '${_walletName(data['fromId'])}: ${_money(data['beforeFrom'] as int)} → ${_money(data['afterFrom'] as int)}',
              ),
              Text(
                '${_walletName(data['toId'])}: ${_money(data['beforeTo'] as int)} → ${_money(data['afterTo'] as int)}',
              ),
            ] else ...[
              Text('Số dư trước: ${_money(before)}'),
              Text(
                'Số dư sau: ${_money(after)}',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ],
            if (note.isNotEmpty && !isReversal)
              Text(
                'Ghi chú: $note',
                style: const TextStyle(color: AppColors.muted),
              ),
            if (isReversal)
              const Text(
                'Bản ghi hoàn tác',
                style: TextStyle(color: AppColors.primary),
              ),
            if (reversed)
              const Text(
                'Đã hoàn tác',
                style: TextStyle(color: AppColors.income),
              ),
            if (!isReversal && !reversed && eligible)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: enabled ? () => _reverse(id, data) : null,
                  icon: const Icon(Icons.undo),
                  label: const Text('Hoàn tác'),
                ),
              ),
            if (!isReversal && !reversed && !eligible && enabled)
              const Padding(
                padding: EdgeInsets.only(top: 4),
                child: Text(
                  'Ví đã thay đổi; nếu nhập nhầm, hãy đối chiếu thủ công.',
                  style: TextStyle(color: AppColors.muted, fontSize: 12),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
