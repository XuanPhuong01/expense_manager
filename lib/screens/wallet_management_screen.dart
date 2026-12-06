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
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(success)));
      }
    } catch (e) {
      if (!mounted) return;
      final message = e is StateError
          ? e.message.toString()
          : e is ArgumentError
          ? e.message.toString()
          : 'Chưa xác nhận được thao tác. Kiểm tra kết nối và lịch sử ví trước khi thử lại.';
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    } finally {
      if (mounted) setState(() => _busy = false);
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
    if (confirmed != true || !mounted) return;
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
    if (_busy) return;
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
          _OperationDialog(source: doc, targets: targets, transfer: transfer),
    );
    if (request == null || !mounted) return;
    await _run(() async {
      if (transfer) {
        final target = request.target!;
        await _service.transfer(
          fromId: doc.id,
          toId: target.id,
          amount: request.amount,
          expectedFrom: _balance(doc),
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

  void _operationsHistory(_WalletDoc doc, List<_WalletDoc> all) {
    final names = {for (final w in all) w.id: _name(w)};
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            _OperationHistoryScreen(uid: _uid!, walletId: doc.id, names: names),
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
        appBar: AppBar(
          title: const Text('Quản lý ví'),
          actions: [
            IconButton(
              tooltip: 'Thêm ví',
              onPressed: _busy ? null : () => widget.onCreate(context),
              icon: const Icon(Icons.add_circle_outline),
            ),
          ],
        ),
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
            return ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Tổng số dư ví đang dùng'),
                        Text(
                          _money(total),
                          style: Theme.of(context).textTheme.headlineSmall,
                        ),
                        const Text(
                          'Số dư ghi nhận trong ứng dụng, không kết nối ngân hàng.',
                        ),
                      ],
                    ),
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
                          : 'Chưa có ví đang dùng. Nhấn nút + để tạo ví.',
                    ),
                  ),
                for (final doc in shown) ...[
                  Card(
                    child: Column(
                      children: [
                        ListTile(
                          leading: Icon(
                            _archived(doc)
                                ? Icons.archive_outlined
                                : Icons.account_balance_wallet_outlined,
                            color: AppColors.primary,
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
                            title: const Text(
                              'Lịch sử chuyển tiền / điều chỉnh',
                            ),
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
  const _OperationInput(this.amount, this.note, this.target);
  final int amount;
  final String note;
  final _WalletDoc? target;
}

class _OperationDialog extends StatefulWidget {
  const _OperationDialog({
    required this.source,
    required this.targets,
    required this.transfer,
  });
  final _WalletDoc source;
  final List<_WalletDoc> targets;
  final bool transfer;
  @override
  State<_OperationDialog> createState() => _OperationDialogState();
}

class _OperationDialogState extends State<_OperationDialog> {
  final _amount = TextEditingController();
  final _note = TextEditingController();
  _WalletDoc? _target;
  @override
  void initState() {
    super.initState();
    if (widget.targets.length == 1 && widget.transfer) {
      _target = widget.targets.first;
    }
  }

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final old = _balance(widget.source);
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
        (widget.transfer || _note.text.trim().isNotEmpty);
    return AlertDialog(
      scrollable: true,
      title: Text(widget.transfer ? 'Chuyển tiền nội bộ' : 'Điều chỉnh số dư'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('${_name(widget.source)}: ${_money(old)}'),
          const SizedBox(height: 12),
          if (widget.transfer) ...[
            DropdownButtonFormField<_WalletDoc>(
              initialValue: _target,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Ví nhận'),
              items: widget.targets
                  .map(
                    (w) => DropdownMenuItem(
                      value: w,
                      child: Text(
                        '${_name(w)} · ${_money(_balance(w))}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  )
                  .toList(),
              onChanged: (v) => setState(() => _target = v),
            ),
            const SizedBox(height: 12),
          ],
          TextField(
            controller: _amount,
            keyboardType: TextInputType.number,
            inputFormatters: [ReceiptMoneyFormatter()],
            decoration: InputDecoration(
              labelText: widget.transfer
                  ? 'Số tiền chuyển (VND)'
                  : 'Số dư thực tế (VND)',
              errorText: error,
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
                    onPressed: () =>
                        setState(() => _amount.text = formatReceiptMoney(n)),
                  ),
              ],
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
          if (sourceAfter != null) ...[
            const Divider(),
            Text(
              'Số dư dự kiến: ${_money(sourceAfter)}',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            if (targetAfter != null)
              Text('Ví nhận dự kiến: ${_money(targetAfter)}'),
            if (!widget.transfer)
              Text('Chênh lệch: ${_money(sourceAfter - old)}'),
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
                  _OperationInput(value, _note.text.trim(), _target),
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
  final String walletId;
  final Map<String, String> names;
  @override
  State<_OperationHistoryScreen> createState() =>
      _OperationHistoryScreenState();
}

class _OperationHistoryScreenState extends State<_OperationHistoryScreen> {
  late final _stream = FirebaseFirestore.instance
      .collection('users')
      .doc(widget.uid)
      .collection('walletOperations')
      .where('walletIds', arrayContains: widget.walletId)
      .snapshots(includeMetadataChanges: true);
  String _walletName(dynamic id) => widget.names[id] ?? 'Ví';
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Lịch sử điều chỉnh ví')),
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
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              _walletName(widget.walletId),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const Text(
              'Chuyển tiền và điều chỉnh không tính vào báo cáo thu chi.',
            ),
            if (snapshot.data!.metadata.isFromCache ||
                snapshot.data!.metadata.hasPendingWrites)
              const Text('Dữ liệu chưa được máy chủ xác nhận.'),
            if (docs.isEmpty)
              const Padding(
                padding: EdgeInsets.all(20),
                child: Text('Chưa có chuyển tiền hoặc điều chỉnh số dư.'),
              ),
            for (final doc in docs) ...[
              _historyCard(doc.data()),
              const SizedBox(height: 8),
            ],
          ],
        );
      },
    ),
  );
  Widget _historyCard(Map<String, dynamic> data) {
    final transfer = data['kind'] == 'transfer';
    final incoming = transfer && data['toId'] == widget.walletId;
    final delta = transfer && !incoming
        ? -(data['amount'] as int)
        : data['amount'] as int;
    final before = (incoming ? data['beforeTo'] : data['beforeFrom']) as int;
    final after = (incoming ? data['afterTo'] : data['afterFrom']) as int;
    final date = (data['createdAt'] as Timestamp?)?.toDate().toLocal();
    final note = data['note'] as String? ?? '';
    return Card(
      child: ListTile(
        isThreeLine: true,
        leading: Icon(transfer ? Icons.swap_horiz : Icons.tune),
        title: Text(
          transfer
              ? '${_walletName(data['fromId'])} → ${_walletName(data['toId'])}'
              : 'Điều chỉnh số dư',
        ),
        subtitle: Text(
          '${delta >= 0 ? '+' : '-'}${_money(delta.abs())}\n${_money(before)} → ${_money(after)}${date == null ? '' : '\n${date.day}/${date.month}/${date.year} ${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}'}${note.isEmpty ? '' : '\n$note'}',
        ),
      ),
    );
  }
}
