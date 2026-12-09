import 'dart:async';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image_picker/image_picker.dart';

import '../services/receipt_batch_service.dart';
import '../utils/receipt_advanced_image.dart';
import '../utils/receipt_advanced_pixels.dart';
import '../utils/receipt_batch.dart';
import '../utils/receipt_details.dart';
import '../utils/receipt_parser.dart';
import '../widgets/category_scope.dart';
import 'receipt_crop_screen.dart';

class _ReceiptRow {
  _ReceiptRow(this.id, this.path, {this.region = false});
  final String id;
  String path;
  final bool region;
  ReceiptReview? review;
  String merchant = '', category = 'Khác';
  DateTime? date;
  int? amount;
  String? wallet;
  bool confirmed = false, saved = false, parentOfCrops = false;
  String? error;
  bool get blocked =>
      parentOfCrops ||
      review?.isAdjustment == true ||
      review?.multipleReceipts == true;
}

/// Independent route; does not mutate the caller's one-receipt draft.
class ReceiptBatchScreen extends StatefulWidget {
  const ReceiptBatchScreen({super.key, required this.toLines});
  final List<ReceiptLine> Function(RecognizedText) toLines;
  @override
  State<ReceiptBatchScreen> createState() => _ReceiptBatchScreenState();
}

class _ReceiptBatchScreenState extends State<ReceiptBatchScreen> {
  final _picker = ImagePicker();
  final _recognizer = TextRecognizer(script: TextRecognitionScript.latin);
  final _rows = <_ReceiptRow>[];
  final _pickedPaths = <String>{};
  final _ownedFiles = <String>{};
  ReceiptBatchService? _service;
  Stream<QuerySnapshot<Map<String, dynamic>>>? _walletStream;
  Directory? _temp;
  String? _commonWallet, _message, _progress;
  bool _busy = false, _locked = false, _allowExit = false;
  int _serial = 0;
  List<BatchReceiptDraft>? _frozen;
  bool get _allSaved => _rows.isNotEmpty && _rows.every((r) => r.saved);
  int get _confirmedCount => _rows.where((r) => r.confirmed).length;
  int get _total => _rows.fold(
    0,
    (runningTotal, r) => runningTotal + (r.blocked ? 0 : r.amount ?? 0),
  );
  static String _money(int n) => '${formatReceiptMoney(n)} đ';

  @override
  void initState() {
    super.initState();
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid != null) {
      _service = ReceiptBatchService(uid);
      _walletStream = _service!.wallets.snapshots(includeMetadataChanges: true);
    }
  }

  @override
  void dispose() {
    unawaited(_recognizer.close());
    for (final path in _ownedFiles) {
      unawaited(File(path).delete().then<void>((_) {}, onError: (Object _) {}));
    }
    final dir = _temp;
    if (dir != null) {
      unawaited(
        dir.delete(recursive: true).then<void>((_) {}, onError: (Object _) {}),
      );
    }
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy || !mounted) {
      return;
    }
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await action();
    } catch (e) {
      if (mounted) {
        setState(
          () => _message = e is StateError
              ? e.message.toString()
              : 'Không thể hoàn tất. Kiểm tra kết nối hoặc ảnh và thử lại.',
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _progress = null;
        });
      }
    }
  }

  Future<void> _scan(_ReceiptRow row, {String? alternative}) async {
    final path = alternative ?? row.path;
    try {
      if (await File(path).length() > 25 * 1024 * 1024) {
        throw StateError('Ảnh quá lớn.');
      }
      final recognized = await _recognizer.processImage(
        InputImage.fromFilePath(path),
      );
      final lines = widget.toLines(recognized);
      var review = const ReceiptReviewParser().analyze(lines);
      final details = const ReceiptDetailsParser().parse(lines);
      if (!mounted) {
        return;
      }
      // Preserve the previous result if an optional image retry gives no useful
      // improvement, unless it reveals a safety warning. Never inherit metadata
      // across a crop that may be a different receipt.
      if (alternative != null &&
          !review.isAdjustment &&
          !review.multipleReceipts &&
          row.review?.suggestedAmount != null &&
          review.suggestedAmount == null) {
        setState(
          () => _message = 'Lần quét mới chưa tốt hơn. Đã giữ kết quả trước.',
        );
        return;
      }
      final oldAmount = row.review?.suggestedAmount;
      final newAmount = review.suggestedAmount;
      if (alternative != null &&
          oldAmount != null &&
          newAmount != null &&
          oldAmount != newAmount &&
          !review.isAdjustment &&
          !review.multipleReceipts) {
        final choices = <ReceiptReviewOption>[
          ReceiptReviewOption(oldAmount, 'Lần quét trước', 0),
          ReceiptReviewOption(newAmount, 'Lần quét mới', 0),
          ...review.options.where(
            (o) => o.amount != oldAmount && o.amount != newAmount,
          ),
        ];
        review = ReceiptReview(
          suggestedAmount: null,
          options: choices,
          isAdjustment: false,
          multipleReceipts: false,
        );
        setState(
          () => _message = 'Hai lần quét cho số tiền khác nhau. Hãy đối chiếu và chọn số đúng.',
        );
      }
      setState(() {
        row.path = path;
        row.review = review;
        row.error = null;
        row.confirmed = false;
        row.amount = row.blocked ? null : review.suggestedAmount;
        row.merchant = row.blocked ? '' : details.merchant ?? '';
        row.category = row.blocked ? 'Khác' : details.category;
        row.date = row.blocked ? null : details.date;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          if (alternative == null) {
            row.error = 'Không đọc được ảnh. Có thể quét lại hoặc nhập tay sau đối chiếu.';
            row.confirmed = false;
          } else {
            _message = 'Không cải thiện được ảnh. Kết quả cũ được giữ.';
          }
        });
      }
    }
  }

  Future<void> _pick(bool camera) async {
    if (_locked || _service == null) {
      return;
    }
    await _run(() async {
      final List<XFile> images;
      if (camera) {
        final file = await _picker.pickImage(
          source: ImageSource.camera,
          maxWidth: 3000,
          maxHeight: 3000,
        );
        images = file == null ? [] : [file];
      } else {
        images = await _picker.pickMultiImage(maxWidth: 3000, maxHeight: 3000);
      }
      var skipped = 0;
      for (var i = 0; i < images.length; i++) {
        final image = images[i];
        if (!mounted) {
          return;
        }
        if (_rows.length >= batchReceiptLimit ||
            !_pickedPaths.add(image.path)) {
          skipped++;
          continue;
        }
        final row = _ReceiptRow(_service!.newId(), image.path);
        setState(() {
          _rows.add(row);
          _progress = 'Đang quét ảnh ${i + 1}/${images.length}…';
        });
        await _scan(row);
      }
      if (skipped > 0 && mounted) {
        setState(
          () => _message =
              'Bỏ qua $skipped ảnh trùng đường dẫn hoặc vượt giới hạn $batchReceiptLimit hóa đơn.',
        );
      }
    });
  }

  Future<String> _output(ReceiptGray gray) async {
    _temp ??= await Directory.systemTemp.createTemp('expense_batch_');
    final path = '${_temp!.path}${Platform.pathSeparator}${++_serial}.png';
    await writeReceiptGray(gray, path);
    return path;
  }

  Future<void> _improve(_ReceiptRow row) async {
    await _run(() async {
      final gray = await readReceiptGray(row.path);
      final result = await processReceiptGray(gray, ReceiptFilter.clahe, null);
      await _scan(row, alternative: await _output(result));
    });
  }

  Future<void> _crop(_ReceiptRow row, {required bool add}) async {
    if (_busy || _locked || (add && _rows.length >= batchReceiptLimit)) {
      return;
    }
    // A manual crop is a NEW independent review; never inherit old metadata.
    await _run(() async {
      final path = await Navigator.of(context).push<String>(
        MaterialPageRoute(builder: (_) => ReceiptCropScreen(path: row.path)),
      );
      if (!mounted || path == null || path == row.path) {
        return;
      }
      _ownedFiles.add(path);
      final next = _ReceiptRow(_service!.newId(), path, region: true)
        ..wallet = row.wallet;
      setState(() {
        if (add) {
          row.parentOfCrops = true;
          row.confirmed = false;
          _rows.add(next);
        } else {
          _rows[_rows.indexOf(row)] = next;
        }
      });
      await _scan(next);
      if (add && mounted) {
        setState(
          () => _message = 'Đã thêm vùng riêng. Hãy cắt các tờ còn lại rồi bỏ ảnh chứa nhiều tờ để tránh tính trùng.',
        );
      }
    });
  }

  Future<void> _split(_ReceiptRow row) async {
    if (row.review?.isAdjustment == true || row.parentOfCrops) {
      return;
    }
    await _run(() async {
      final gray = await readReceiptGray(row.path);
      final regions = await proposeReceiptRegions(gray);
      if (!mounted) {
        return;
      }
      if (regions.length < 2 ||
          _rows.length - 1 + regions.length > batchReceiptLimit) {
        setState(
          () => _message = 'Chưa tìm được ít nhất hai vùng rõ hoặc vượt giới hạn. Hãy dùng Cắt thêm tờ hoặc chụp từng hóa đơn.',
        );
        return;
      }
      final paths = <String>[];
      for (final region in regions) {
        paths.add(
          await _output(
            await processReceiptGray(
              gray,
              ReceiptFilter.original,
              region.corners,
            ),
          ),
        );
      }
      if (!mounted) {
        return;
      }
      final accept = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Tìm thấy ${paths.length} vùng gợi ý'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Đối chiếu: mỗi vùng phải chứa đúng một hóa đơn đầy đủ. Nếu thiếu tờ hoặc cắt sai, hủy và cắt thủ công.',
                ),
                for (var i = 0; i < paths.length; i++) ...[
                  const SizedBox(height: 8),
                  Text('Vùng ${i + 1}'),
                  Image.file(File(paths[i]), height: 130, fit: BoxFit.contain),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Hủy'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Tách và quét'),
            ),
          ],
        ),
      );
      if (!mounted || accept != true) {
        return;
      }
      final index = _rows.indexOf(row);
      final next = paths
          .map(
            (p) =>
                _ReceiptRow(_service!.newId(), p, region: true)
                  ..wallet = row.wallet,
          )
          .toList();
      setState(() {
        _rows.removeAt(index);
        _rows.insertAll(index, next);
      });
      for (var i = 0; i < next.length; i++) {
        if (!mounted) {
          return;
        }
        setState(() => _progress = 'Đang quét vùng ${i + 1}/${next.length}…');
        await _scan(next[i]);
      }
    });
  }

  Future<void> _edit(_ReceiptRow row) async {
    if (row.blocked) {
      return;
    }
    final amount = TextEditingController(text: row.amount?.toString() ?? '');
    final merchant = TextEditingController(text: row.merchant);
    final date = TextEditingController(
      text: row.date == null ? '' : formatReceiptDate(row.date!),
    );
    final catalog = CategoryScope.of(context);
    final choices = catalog.choices('expense');
    var category = choices.contains(row.category) ? row.category : 'Khác';
    String? error;
    try {
      final result = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, update) => AlertDialog(
            title: const Text('Kiểm tra hóa đơn'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  GestureDetector(
                    onTap: () => _zoom(ctx, row.path),
                    child: Image.file(
                      File(row.path),
                      height: 145,
                      fit: BoxFit.contain,
                    ),
                  ),
                  const Text(
                    'Chạm ảnh để phóng to. Đối chiếu trước khi xác nhận.',
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: amount,
                    keyboardType: TextInputType.number,
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(12),
                    ],
                    decoration: const InputDecoration(
                      labelText: 'Tổng thanh toán (đ)',
                    ),
                  ),
                  if (row.review?.options.isNotEmpty == true)
                    Wrap(
                      spacing: 5,
                      children: [
                        for (final option in row.review!.options.take(8))
                          ActionChip(
                            label: Text(_money(option.amount)),
                            onPressed: () => update(
                              () => amount.text = option.amount.toString(),
                            ),
                          ),
                      ],
                    ),
                  TextField(
                    controller: merchant,
                    maxLength: 120,
                    decoration: const InputDecoration(
                      labelText: 'Cửa hàng / chứng từ',
                    ),
                  ),
                  DropdownButtonFormField<String>(
                    initialValue: category,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Danh mục'),
                    items: choices
                        .map(
                          (c) => DropdownMenuItem(
                            value: c,
                            child: Text(
                              catalog.label(c),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (v) {
                      if (v != null) {
                        update(() => category = v);
                      }
                    },
                  ),
                  TextField(
                    controller: date,
                    decoration: const InputDecoration(
                      labelText: 'Ngày hóa đơn (dd/MM/yyyy)',
                      hintText: 'Có thể để trống',
                    ),
                  ),
                  if (error != null)
                    Text(
                      error!,
                      style: TextStyle(color: Theme.of(ctx).colorScheme.error),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Hủy'),
              ),
              FilledButton(
                onPressed: () {
                  final value = int.tryParse(amount.text);
                  final parsed = date.text.trim().isEmpty
                      ? null
                      : parseManualReceiptDate(date.text, DateTime.now());
                  if (value == null ||
                      value <= 0 ||
                      value > batchMaxMoney ||
                      (date.text.trim().isNotEmpty && parsed == null)) {
                    update(() => error = 'Kiểm tra số tiền và ngày hóa đơn.');
                    return;
                  }
                  Navigator.pop(ctx, true);
                },
                child: const Text('Đã đối chiếu'),
              ),
            ],
          ),
        ),
      );
      if (mounted && result == true) {
        setState(() {
          row.amount = int.parse(amount.text);
          row.merchant = merchant.text.trim();
          row.category = category;
          row.date = parseManualReceiptDate(date.text, DateTime.now());
          row.confirmed = true;
        });
      }
    } finally {
      amount.dispose();
      merchant.dispose();
      date.dispose();
    }
  }

  void _zoom(BuildContext ctx, String path) {
    showDialog<void>(
      context: ctx,
      builder: (d) => Dialog(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                IconButton(
                  onPressed: () => Navigator.pop(d),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            Flexible(
              child: InteractiveViewer(
                maxScale: 5,
                child: Image.file(File(path), fit: BoxFit.contain),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmSuggestions() async {
    final candidates = _rows
        .where(
          (r) =>
              !r.confirmed &&
              !r.blocked &&
              r.error == null &&
              r.review?.suggestedAmount != null,
        )
        .toList();
    if (candidates.isEmpty) {
      return;
    }
    final catalog = CategoryScope.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Đối chiếu các đề xuất'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Kiểm tra từng ảnh, số tiền, cửa hàng, ngày và danh mục. Chỉ xác nhận nếu tất cả đúng.',
              ),
              for (final row in candidates)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: GestureDetector(
                    onTap: () => _zoom(ctx, row.path),
                    child: Image.file(
                      File(row.path),
                      width: 44,
                      height: 56,
                      fit: BoxFit.contain,
                      cacheWidth: 160,
                    ),
                  ),
                  title: Text(
                    '${row.merchant.isEmpty ? 'Hóa đơn ${_rows.indexOf(row) + 1}' : row.merchant} · ${_money(row.amount!)}',
                  ),
                  subtitle: Text(
                    '${catalog.label(row.category)} · ${row.date == null ? 'Chưa có ngày' : formatReceiptDate(row.date!)}',
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Sửa riêng'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Đã kiểm tra, tất cả đúng'),
          ),
        ],
      ),
    );
    if (mounted && ok == true) {
      setState(() {
        for (final row in candidates) {
          row.confirmed = true;
        }
      });
    }
  }

  Future<void> _save(Map<String, String> walletNames) async {
    if (_service == null || _allSaved) {
      return;
    }
    await _run(() async {
      final service = _service!;
      final rows =
          _frozen ??
          _rows
              .map(
                (r) => BatchReceiptDraft(
                  id: r.id,
                  walletId: r.wallet ?? _commonWallet ?? '',
                  amount: r.amount ?? 0,
                  category: r.category,
                  merchant: r.merchant,
                  date: r.date,
                ),
              )
              .toList();
      if (!_locked && _rows.any((r) => !r.confirmed || r.blocked)) {
        throw StateError('Hãy đối chiếu từng hóa đơn trước khi lưu.');
      }
      final done = await service.preflight(
        rows,
        knownSaved: _rows.where((r) => r.saved).map((r) => r.id).toSet(),
      );
      if (!mounted) {
        return;
      }
      if (_locked) {
        setState(() {
          for (final r in _rows) {
            r.saved = done.contains(r.id);
          }
        });
      }
      if (!_locked) {
        final warnings = await service.duplicateWarnings(rows);
        if (!mounted) {
          return;
        }
        final approved = await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (ctx) => AlertDialog(
            title: Text('Lưu ${rows.length} khoản chi?'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Tổng: ${_money(rows.fold(0, (runningTotal, r) => runningTotal + r.amount))}',
                    style: Theme.of(ctx).textTheme.titleLarge,
                  ),
                  for (final entry in batchTotalsByWallet(rows).entries)
                    Text(
                      '${walletNames[entry.key] ?? 'Ví'}: ${_money(entry.value)}',
                    ),
                  const Text(
                    'Mỗi hóa đơn là một giao dịch riêng, tính ngân sách theo ngày lưu. Nếu gián đoạn, ứng dụng dừng và cho phép thử lại các mục chưa lưu.',
                  ),
                  if (warnings.isNotEmpty) ...[
                    const Divider(),
                    const Text(
                      'Có thể trùng hóa đơn. Kiểm tra lại trước khi tiếp tục.',
                    ),
                    for (final w in warnings) Text('• $w'),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Kiểm tra lại'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(
                  warnings.isEmpty ? 'Lưu tất cả' : 'Vẫn lưu sau đối chiếu',
                ),
              ),
            ],
          ),
        );
        if (!mounted || approved != true) {
          return;
        }
        setState(() {
          _frozen = rows;
          _locked = true;
        });
      }
      for (var i = 0; i < rows.length; i++) {
        final row = rows[i];
        if (mounted) {
          setState(() => _progress = 'Đang lưu ${i + 1}/${rows.length}…');
        }
        if (!done.contains(row.id)) {
          await service.saveOne(row);
        }
        if (!mounted) {
          return;
        }
        setState(() => _rows.firstWhere((r) => r.id == row.id).saved = true);
      }
      if (mounted) {
        setState(() => _message = 'Đã lưu đủ ${rows.length} giao dịch.');
      }
    });
  }

  Future<void> _exit() async {
    if (_busy) {
      return;
    }
    if (_rows.isEmpty || _allSaved) {
      Navigator.of(context).pop();
      return;
    }
    final answer = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Rời danh sách hóa đơn?'),
        content: Text(
          _locked
              ? 'Một số mục có thể đã được lưu. Kiểm tra lịch sử trước khi quét lại. Mã thử lại chỉ giữ trong phiên này.'
              : 'Danh sách chưa lưu sẽ bị bỏ.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Ở lại'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Rời đi'),
          ),
        ],
      ),
    );
    if (mounted && answer == true) {
      setState(() => _allowExit = true);
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final service = _service;
    return PopScope(
      canPop: !_busy && (_allowExit || _rows.isEmpty || _allSaved),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_busy) {
          unawaited(_exit());
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Quét nhiều hóa đơn'),
          leading: BackButton(onPressed: _busy ? () {} : _exit),
        ),
        body: service == null
            ? const Center(child: Text('Vui lòng đăng nhập.'))
            : StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                stream: _walletStream,
                builder: (context, snapshot) {
                  final wallets = (snapshot.data?.docs ?? [])
                      .where((d) => d.data()['archived'] != true)
                      .toList();
                  final ids = wallets.map((d) => d.id).toSet();
                  final walletNames = {
                    for (final d in wallets)
                      d.id: (d.data()['name'] ?? 'Ví').toString(),
                  };
                  final catalog = CategoryScope.of(context);
                  final canEdit = !_busy && !_locked;
                  final canSave =
                      !_busy &&
                      !_allSaved &&
                      _rows.isNotEmpty &&
                      (_locked ||
                          (_rows.every(
                            (r) =>
                                r.confirmed &&
                                !r.blocked &&
                                r.amount != null &&
                                catalog
                                    .choices('expense')
                                    .contains(r.category) &&
                                ids.contains(r.wallet ?? _commonWallet),
                          )));
                  List<DropdownMenuItem<String>> walletItems() => wallets
                      .map(
                        (d) => DropdownMenuItem(
                          value: d.id,
                          child: Text(
                            '${d.data()['name'] ?? 'Ví'} · ${_money(d.data()['balance'] is num ? (d.data()['balance'] as num).toInt() : 0)}',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      )
                      .toList();
                  return ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      const Text(
                        'Chọn nhiều ảnh hoặc chụp thêm từng tờ. Kiểm tra số tiền trước khi lưu.',
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: FilledButton.icon(
                              onPressed:
                                  canEdit && _rows.length < batchReceiptLimit
                                  ? () => _pick(false)
                                  : null,
                              icon: const Icon(Icons.photo_library_outlined),
                              label: const Text('Chọn ảnh'),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed:
                                  canEdit && _rows.length < batchReceiptLimit
                                  ? () => _pick(true)
                                  : null,
                              icon: const Icon(Icons.camera_alt_outlined),
                              label: const Text('Chụp thêm'),
                            ),
                          ),
                        ],
                      ),
                      if (_busy) ...[
                        const LinearProgressIndicator(),
                        Text(_progress ?? 'Đang xử lý…'),
                      ],
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Tổng tiền tạm tính · ${_rows.length}/$batchReceiptLimit tờ',
                              ),
                              Text(
                                _money(_total),
                                style: Theme.of(context)
                                    .textTheme
                                    .headlineMedium,
                              ),
                              Text(
                                'Đã đối chiếu $_confirmedCount/${_rows.length} · Đã lưu ${_rows.where((r) => r.saved).length}/${_rows.length}',
                              ),
                              Text(
                                'Đã đối chiếu: ${_money(_rows.where((r) => r.confirmed && !r.blocked).fold(0, (runningTotal, r) => runningTotal + (r.amount ?? 0)))}',
                              ),
                              const Text(
                                'Không cộng tờ chưa có số tiền hoặc có cảnh báo nhiều hóa đơn/điều chỉnh giảm.',
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (_message != null)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Text(_message!),
                        ),
                      if (_locked && !_allSaved)
                        const Text(
                          'Đang lưu dở hoặc chưa xác minh được. Chỉ thử lại trong phiên này; không quét lại những tờ đã lưu.',
                        ),
                      if (snapshot.hasError)
                        const Text('Không tải được ví. Kiểm tra kết nối.'),
                      DropdownButtonFormField<String>(
                        key: ValueKey(
                          'common-${ids.contains(_commonWallet) ? _commonWallet : ''}',
                        ),
                        initialValue: ids.contains(_commonWallet)
                            ? _commonWallet
                            : null,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Ví thanh toán chung',
                        ),
                        items: walletItems(),
                        onChanged: canEdit
                            ? (v) => setState(() => _commonWallet = v)
                            : null,
                      ),
                      if (canEdit &&
                          _rows.any(
                            (r) =>
                                !r.confirmed &&
                                !r.blocked &&
                                r.error == null &&
                                r.review?.suggestedAmount != null,
                          ))
                        OutlinedButton.icon(
                          onPressed: _confirmSuggestions,
                          icon: const Icon(Icons.fact_check_outlined),
                          label: const Text('Đối chiếu nhanh các đề xuất'),
                        ),
                      const SizedBox(height: 10),
                      for (var i = 0; i < _rows.length; i++)
                        Builder(
                          builder: (context) {
                            final r = _rows[i];
                            return Card(
                              child: Padding(
                                padding: const EdgeInsets.all(12),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        GestureDetector(
                                          onTap: () => _zoom(context, r.path),
                                          child: Image.file(
                                            File(r.path),
                                            width: 64,
                                            height: 90,
                                            fit: BoxFit.contain,
                                            cacheWidth: 200,
                                            errorBuilder: (_, _, _) =>
                                                const Icon(
                                                  Icons.broken_image_outlined,
                                                ),
                                          ),
                                        ),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                'Hóa đơn ${i + 1}${r.region ? ' · Vùng cắt' : ''}',
                                                style: Theme.of(context)
                                                    .textTheme
                                                    .labelMedium,
                                              ),
                                              Text(
                                                r.merchant.isEmpty
                                                    ? 'Chưa rõ cửa hàng'
                                                    : r.merchant,
                                                maxLines: 2,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                              Text(
                                                r.amount == null
                                                    ? 'Chưa xác định số tiền'
                                                    : _money(r.amount!),
                                                style: Theme.of(context)
                                                    .textTheme
                                                    .titleLarge,
                                              ),
                                              Text(
                                                '${catalog.label(r.category)}${r.date == null ? '' : ' · ${formatReceiptDate(r.date!)}'}',
                                              ),
                                              Text(
                                                r.saved
                                                    ? 'Đã lưu'
                                                    : r.parentOfCrops
                                                    ? 'Ảnh nguồn đã cắt: bỏ khỏi danh sách trước khi lưu'
                                                    : r.blocked
                                                    ? (r.review?.isAdjustment ==
                                                              true
                                                          ? 'Hóa đơn điều chỉnh giảm – không lưu khoản chi'
                                                          : 'Nhiều hóa đơn – cần tách riêng')
                                                    : r.confirmed
                                                    ? 'Đã đối chiếu'
                                                    : 'Cần đối chiếu',
                                              ),
                                              if (r.error != null)
                                                Text(r.error!),
                                            ],
                                          ),
                                        ),
                                        if (canEdit)
                                          IconButton(
                                            tooltip: 'Bỏ khỏi danh sách',
                                            icon: const Icon(Icons.close),
                                            onPressed: () => setState(() {
                                              _pickedPaths.remove(r.path);
                                              _rows.remove(r);
                                            }),
                                          ),
                                      ],
                                    ),
                                    if (canEdit) ...[
                                      Wrap(
                                        spacing: 4,
                                        children: [
                                          if (!r.blocked &&
                                              !r.confirmed &&
                                              r.review?.suggestedAmount !=
                                                  null &&
                                              r.error == null)
                                            TextButton.icon(
                                              onPressed: () => setState(
                                                () => r.confirmed = true,
                                              ),
                                              icon: const Icon(Icons.check),
                                              label: const Text(
                                                'Thông tin đúng',
                                              ),
                                            ),
                                          if (!r.blocked)
                                            TextButton.icon(
                                              onPressed: () => _edit(r),
                                              icon: const Icon(
                                                Icons.edit_outlined,
                                              ),
                                              label: Text(
                                                r.confirmed
                                                    ? 'Sửa'
                                                    : 'Đối chiếu',
                                              ),
                                            ),
                                          if (!r.blocked && !r.confirmed)
                                            TextButton(
                                              onPressed: () => _improve(r),
                                              child: const Text(
                                                'Cải thiện ảnh',
                                              ),
                                            ),
                                          if (r.review?.isAdjustment !=
                                              true) ...[
                                            if (!r.parentOfCrops) ...[
                                              TextButton(
                                                onPressed: () => _split(r),
                                                child: const Text(
                                                  'Tách tự động',
                                                ),
                                              ),
                                              TextButton(
                                                onPressed: () =>
                                                    _crop(r, add: false),
                                                child: const Text('Cắt / xoay'),
                                              ),
                                            ],
                                            if (_rows.length <
                                                batchReceiptLimit)
                                              TextButton(
                                                onPressed: () =>
                                                    _crop(r, add: true),
                                                child: const Text(
                                                  'Cắt thêm tờ',
                                                ),
                                              ),
                                          ],
                                        ],
                                      ),
                                      DropdownButtonFormField<String>(
                                        key: ValueKey(
                                          'wallet-${r.id}-${r.wallet}-${ids.contains(r.wallet)}',
                                        ),
                                        initialValue: ids.contains(r.wallet)
                                            ? r.wallet
                                            : '',
                                        isExpanded: true,
                                        decoration: const InputDecoration(
                                          labelText: 'Ví riêng (tùy chọn)',
                                        ),
                                        items: [
                                          const DropdownMenuItem(
                                            value: '',
                                            child: Text('Dùng ví chung'),
                                          ),
                                          ...walletItems(),
                                        ],
                                        onChanged: (v) => setState(
                                          () => r.wallet = v == '' ? null : v,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        onPressed: canSave ? () => _save(walletNames) : null,
                        icon: const Icon(Icons.check_circle_outline),
                        label: Text(
                          _locked
                              ? (_allSaved
                                    ? 'Đã lưu tất cả'
                                    : 'Kiểm tra và lưu tiếp')
                              : 'Xác nhận lưu ${_rows.length} giao dịch',
                        ),
                      ),
                      if (_allSaved)
                        OutlinedButton(
                          onPressed: _exit,
                          child: const Text('Hoàn tất'),
                        ),
                      if (!_locked && _rows.isNotEmpty && !canSave)
                        const Text(
                          'Đối chiếu từng tờ, chọn ví đang dùng và bỏ ảnh nguồn đã tách trước khi lưu.',
                        ),
                      const SizedBox(height: 16),
                    ],
                  );
                },
              ),
      ),
    );
  }
}
