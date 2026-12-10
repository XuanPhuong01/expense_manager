import '../utils/transaction_dates.dart';

import 'dart:async';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart'
    as core
    show FirebaseException;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image_picker/image_picker.dart';

import '../services/receipt_batch_service.dart';
import '../utils/receipt_advanced_image.dart';
import '../utils/receipt_advanced_pixels.dart';
import '../utils/receipt_batch.dart';
import '../utils/receipt_batch_split.dart';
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
  DateTime? occurredAt;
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

  Future<void> _run(
    Future<void> Function() action, {
    bool saving = false,
  }) async {
    if (_busy || !mounted) {
      return;
    }
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await action();
    } catch (e, stack) {
      final code = e is core.FirebaseException
          ? e.code
          : e.runtimeType.toString();
      debugPrint('[OCR_BATCH] ${saving ? 'save' : 'action'} failed: $code');
      debugPrintStack(label: '[OCR_BATCH] stack', stackTrace: stack);
      if (mounted) {
        final String message;
        if (e is StateError) {
          message = e.message.toString();
        } else if (e is core.FirebaseException && saving) {
          message = switch (e.code) {
            'permission-denied' =>
              'Firestore từ chối thao tác. Kiểm tra quyền và quy tắc bảo mật.',
            'unavailable' || 'deadline-exceeded' => 'Không kết nối được Firestore hoặc kết nối quá hạn. Kiểm tra mạng rồi thử lại.',
            'unauthenticated' => 'Phiên đăng nhập không hợp lệ. Kiểm tra tài khoản trước khi thử lại.',
            'failed-precondition' => 'Firestore chưa đáp ứng điều kiện thao tác. Kiểm tra cấu hình và nhật ký.',
            _ => 'Chưa thể hoàn tất thao tác Firestore (${e.code}).',
          };
        } else {
          message = saving
              ? 'Không thể hoàn tất. Kiểm tra nhật ký và thử lại.'
              : 'Không thể hoàn tất. Kiểm tra kết nối hoặc ảnh và thử lại.';
        }
        setState(() => _message = message);
        if (saving) {
          await showDialog<void>(
            context: context,
            builder: (ctx) => AlertDialog(
              icon: Icon(
                Icons.error_outline,
                color: Theme.of(ctx).colorScheme.error,
              ),
              title: Text(
                _locked ? 'Chưa lưu được toàn bộ' : 'Chưa thể lưu hóa đơn',
              ),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(message),
                    const SizedBox(height: 12),
                    Text(
                      _locked
                          ? 'Một số giao dịch có thể đã lưu. Giữ nguyên danh sách và kiểm tra lại trước khi lưu tiếp.'
                          : 'Chưa thực hiện ghi giao dịch. Hãy kiểm tra số dư, ví thanh toán hoặc kết nối rồi thử lại.',
                    ),
                  ],
                ),
              ),
              actions: [
                FilledButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Đã hiểu'),
                ),
              ],
            ),
          );
        }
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

  Future<List<ReceiptRegion>?> _chooseDivider(
    _ReceiptRow row,
    ReceiptGray gray,
  ) async {
    var layout = gray.width >= gray.height
        ? BatchLayout.twoColumns
        : BatchLayout.twoRows;
    var first = suggestBatchDivider(
      gray,
      vertical: layout == BatchLayout.twoColumns,
    );
    var second = 2 / 3;
    bool three() =>
        layout == BatchLayout.threeColumns || layout == BatchLayout.threeRows;
    bool grid() => layout == BatchLayout.grid;
    bool vertical() =>
        layout == BatchLayout.twoColumns ||
        layout == BatchLayout.threeColumns ||
        grid();
    final accepted = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          title: const Text('Chia ảnh thành nhiều hóa đơn'),
          content: SizedBox(
            width: 320,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'Chọn bố cục đúng với ảnh. Điều chỉnh đường chia vào khoảng trống, không cắt ngang chữ.',
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<BatchLayout>(
                    initialValue: layout,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Bố cục hóa đơn',
                    ),
                    items: const [
                      DropdownMenuItem(
                        value: BatchLayout.twoColumns,
                        child: Text('2 tờ — trái / phải'),
                      ),
                      DropdownMenuItem(
                        value: BatchLayout.twoRows,
                        child: Text('2 tờ — trên / dưới'),
                      ),
                      DropdownMenuItem(
                        value: BatchLayout.threeColumns,
                        child: Text('3 tờ — ngang'),
                      ),
                      DropdownMenuItem(
                        value: BatchLayout.threeRows,
                        child: Text('3 tờ — dọc'),
                      ),
                      DropdownMenuItem(
                        value: BatchLayout.grid,
                        child: Text('4 tờ — lưới 2 × 2'),
                      ),
                    ],
                    onChanged: (value) {
                      if (value == null) {
                        return;
                      }
                      update(() {
                        layout = value;
                        first = three()
                            ? 1 / 3
                            : suggestBatchDivider(gray, vertical: vertical());
                        second = grid()
                            ? suggestBatchDivider(gray, vertical: false)
                            : 2 / 3;
                      });
                    },
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    height: 220,
                    child: LayoutBuilder(
                      builder: (context, bounds) {
                        final ratio = gray.width / gray.height;
                        final width = (220 * ratio)
                            .clamp(0.0, bounds.maxWidth)
                            .toDouble();
                        final height = width / ratio;
                        final regions = batchLayoutRegions(
                          layout,
                          first,
                          second,
                        );
                        return Center(
                          child: SizedBox(
                            width: width,
                            height: height,
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                Image.file(File(row.path), fit: BoxFit.fill),
                                for (var i = 0; i < regions.length; i++)
                                  Positioned(
                                    left: width * regions[i].left,
                                    top: height * regions[i].top,
                                    width:
                                        width *
                                        (regions[i].right - regions[i].left),
                                    height:
                                        height *
                                        (regions[i].bottom - regions[i].top),
                                    child: IgnorePointer(
                                      child: Container(
                                        decoration: BoxDecoration(
                                          border: Border.all(
                                            color: Colors.deepOrange,
                                            width: 1.5,
                                          ),
                                        ),
                                        alignment: Alignment.topLeft,
                                        child: Container(
                                          color: Colors.deepOrange,
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 5,
                                            vertical: 2,
                                          ),
                                          child: Text(
                                            '${i + 1}',
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  Text(grid() ? 'Đường dọc' : 'Đường chia thứ nhất'),
                  Slider(
                    value: first,
                    min: three() ? .15 : .2,
                    max: three()
                        ? (second - .15).clamp(.15, .7).toDouble()
                        : .8,
                    onChanged: (value) => update(() => first = value),
                  ),
                  if (three() || grid()) ...[
                    Text(grid() ? 'Đường ngang' : 'Đường chia thứ hai'),
                    Slider(
                      value: second,
                      min: three()
                          ? (first + .15).clamp(.3, .85).toDouble()
                          : .2,
                      max: three() ? .85 : .8,
                      onChanged: (value) => update(() => second = value),
                    ),
                  ],
                  const Text(
                    'Nếu hóa đơn chồng lên nhau hoặc không theo bố cục này, hãy dùng Cắt thêm tờ.',
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Hủy'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Xem trước các vùng'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || accepted != true) {
      return null;
    }
    return batchLayoutRegions(layout, first, second);
  }

  Future<void> _split(_ReceiptRow row, {bool forceDivider = false}) async {
    if (row.review?.isAdjustment == true || row.parentOfCrops) {
      return;
    }
    await _run(() async {
      final gray = await readReceiptGray(row.path);
      var regions = forceDivider
          ? <ReceiptRegion>[]
          : await proposeReceiptRegions(gray);
      if (!mounted) {
        return;
      }
      if (_rows.length >= batchReceiptLimit) {
        setState(
          () => _message =
              'Danh sách đã đủ $batchReceiptLimit tờ. Hãy bỏ một mục trước khi tách.',
        );
        return;
      }
      if (regions.length < 2) {
        final proposed = await _chooseDivider(row, gray);
        if (!mounted || proposed == null) {
          return;
        }
        regions = proposed;
      }
      if (_rows.length - 1 + regions.length > batchReceiptLimit) {
        setState(
          () => _message =
              'Vượt giới hạn $batchReceiptLimit tờ. Hãy bỏ bớt mục trước khi tách.',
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
          title: Text('Kiểm tra ${paths.length} vùng trước khi tách'),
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
    final occurrence = TextEditingController(
      text: formatReceiptDate(row.occurredAt ?? transactionDay(DateTime.now())),
    );
    final catalog = CategoryScope.of(context);
    final choices = catalog.choices('expense');
    var category = choices.contains(row.category) ? row.category : 'Khác';
    String? error;
    try {
      final navigator = Navigator.of(context, rootNavigator: true);
      final route = DialogRoute<bool>(
        context: context,
        themes: InheritedTheme.capture(from: context, to: navigator.context),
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
                  const SizedBox(height: 8),
                  TextField(
                    controller: occurrence,
                    decoration: const InputDecoration(
                      labelText: 'Ngày ghi nhận (dd/MM/yyyy)',
                      helperText: 'Dùng cho thống kê và ngân sách',
                    ),
                  ),
                  TextButton(
                    onPressed: () {
                      final parsed = parseManualReceiptDate(
                        date.text,
                        DateTime.now(),
                      );
                      if (parsed != null) {
                        update(
                          () => occurrence.text = formatReceiptDate(parsed),
                        );
                      }
                    },
                    child: const Text('Dùng ngày hóa đơn'),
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
                      (date.text.trim().isNotEmpty && parsed == null) ||
                      parseManualReceiptDate(occurrence.text, DateTime.now()) ==
                          null) {
                    update(
                      () => error =
                          'Kiểm tra số tiền, ngày hóa đơn và ngày ghi nhận.',
                    );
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
      final result = await navigator.push<bool>(route);
      // Wait until the dialog is removed before releasing its controllers.
      await route.completed;
      if (mounted && result == true) {
        setState(() {
          row.amount = int.parse(amount.text);
          row.merchant = merchant.text.trim();
          row.category = category;
          row.date = parseManualReceiptDate(date.text, DateTime.now());
          row.occurredAt = parseManualReceiptDate(
            occurrence.text,
            DateTime.now(),
          );
          row.confirmed = true;
        });
      }
    } finally {
      amount.dispose();
      merchant.dispose();
      date.dispose();
      occurrence.dispose();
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
                  occurredAt: r.occurredAt ?? transactionDay(DateTime.now()),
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
                    'Mỗi hóa đơn là một giao dịch riêng, tính ngân sách theo ngày ghi nhận. Số dư giảm khi lưu. Nếu gián đoạn, ứng dụng dừng và cho phép thử lại các mục chưa lưu.',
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
    }, saving: true);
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
                  // Only confirmed, unsaved receipts with a valid selected wallet count.
                  final pendingTotals = <String, int>{};
                  for (final r in _rows) {
                    final walletId = r.wallet ?? _commonWallet;
                    final amount = r.amount;
                    if (r.saved ||
                        !r.confirmed ||
                        r.blocked ||
                        amount == null ||
                        amount <= 0 ||
                        amount > batchMaxMoney ||
                        walletId == null ||
                        !ids.contains(walletId)) {
                      continue;
                    }
                    pendingTotals.update(
                      walletId,
                      (value) => value + amount,
                      ifAbsent: () => amount,
                    );
                  }
                  final balances = <String, int>{};
                  for (final d in wallets) {
                    final balance = d.data()['balance'];
                    if (balance is int) {
                      balances[d.id] = balance;
                    }
                  }
                  final shortages = batchWalletShortages(
                    pendingTotals,
                    balances,
                  );
                  final serverBalance =
                      !snapshot.hasError &&
                      snapshot.data?.metadata.isFromCache == false &&
                      snapshot.data?.metadata.hasPendingWrites == false;
                  // A locked batch must reconcile existing IDs on the server before any
                  // retry. A cache snapshot is not authoritative either.
                  final blockForFunds =
                      !_locked && serverBalance && shortages.isNotEmpty;
                  final canSave =
                      !_busy &&
                      !_allSaved &&
                      _rows.isNotEmpty &&
                      !blockForFunds &&
                      (_locked ||
                          (_rows.every(
                            (r) =>
                                r.confirmed &&
                                !r.blocked &&
                                r.amount != null &&
                                r.amount! > 0 &&
                                r.amount! <= batchMaxMoney &&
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
                  final theme = Theme.of(context);
                  final colors = theme.colorScheme;
                  final confirmedTotal = _rows
                      .where((r) => r.confirmed && !r.blocked)
                      .fold(
                        0,
                        (runningTotal, r) => runningTotal + (r.amount ?? 0),
                      );
                  final saveLabel = _locked
                      ? (_allSaved ? 'Đã lưu tất cả' : 'Kiểm tra và lưu tiếp')
                      : blockForFunds
                      ? 'Không đủ số dư'
                      : shortages.isNotEmpty
                      ? 'Kiểm tra số dư và lưu'
                      : 'Lưu ${_rows.length} giao dịch';
                  return Column(
                    children: [
                      Expanded(
                        child: ListView(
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
                                        canEdit &&
                                            _rows.length < batchReceiptLimit
                                        ? () => _pick(false)
                                        : null,
                                    icon: const Icon(
                                      Icons.photo_library_outlined,
                                    ),
                                    label: const Text('Chọn ảnh'),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: OutlinedButton.icon(
                                    onPressed:
                                        canEdit &&
                                            _rows.length < batchReceiptLimit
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
                            const SizedBox(height: 8),
                            Container(
                              padding: const EdgeInsets.all(16),
                              decoration: BoxDecoration(
                                color: colors.primaryContainer,
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'TỔNG TIỀN TẠM TÍNH',
                                    style: theme.textTheme.labelMedium
                                        ?.copyWith(
                                          color: colors.onPrimaryContainer,
                                        ),
                                  ),
                                  Text(
                                    _money(_total),
                                    style: theme.textTheme.headlineMedium
                                        ?.copyWith(
                                          color: colors.onPrimaryContainer,
                                          fontWeight: FontWeight.bold,
                                        ),
                                  ),
                                  const SizedBox(height: 8),
                                  LinearProgressIndicator(
                                    value: _rows.isEmpty
                                        ? 0
                                        : _confirmedCount / _rows.length,
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    '$_confirmedCount/${_rows.length} đã đối chiếu · ${_rows.where((r) => r.saved).length} đã lưu',
                                    style: TextStyle(
                                      color: colors.onPrimaryContainer,
                                    ),
                                  ),
                                  Text(
                                    'Đã đối chiếu: ${_money(confirmedTotal)}',
                                    style: TextStyle(
                                      color: colors.onPrimaryContainer,
                                    ),
                                  ),
                                  Text(
                                    '${_rows.length}/$batchReceiptLimit mục · Không cộng ảnh chưa xác định tiền hoặc bị cảnh báo.',
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: colors.onPrimaryContainer,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 12),
                            if (_message != null)
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 8,
                                ),
                                child: Text(_message!),
                              ),
                            if (_locked && !_allSaved)
                              const Text(
                                'Đang lưu dở hoặc chưa xác minh được. Chỉ thử lại trong phiên này; không quét lại những tờ đã lưu.',
                              ),
                            if (snapshot.hasError)
                              const Text(
                                'Không tải được ví. Kiểm tra kết nối.',
                              ),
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
                            if (!_locked && shortages.isNotEmpty) ...[
                              const SizedBox(height: 8),
                              Semantics(
                                liveRegion: true,
                                child: Container(
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: colors.errorContainer,
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(color: colors.error),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Icon(
                                            Icons.warning_amber_rounded,
                                            color: colors.onErrorContainer,
                                          ),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: Text(
                                              blockForFunds
                                                  ? 'Không đủ số dư để lưu'
                                                  : 'Số dư tạm tính chưa đủ',
                                              style: theme.textTheme.titleSmall
                                                  ?.copyWith(
                                                    color:
                                                        colors.onErrorContainer,
                                                    fontWeight: FontWeight.bold,
                                                  ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 6),
                                      for (final shortage in shortages) ...[
                                        Text(
                                          walletNames[shortage.walletId] ??
                                              'Ví',
                                          style: TextStyle(
                                            color: colors.onErrorContainer,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                        Text(
                                          'Số dư: ${_money(shortage.balance)} · Cần: ${_money(shortage.requiredAmount)}',
                                          style: TextStyle(
                                            color: colors.onErrorContainer,
                                          ),
                                        ),
                                        Text(
                                          'Còn thiếu ${_money(shortage.missing)}',
                                          style: TextStyle(
                                            color: colors.onErrorContainer,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                        const SizedBox(height: 6),
                                      ],
                                      Text(
                                        blockForFunds
                                            ? 'Đổi ví chung hoặc ví riêng, hoặc bỏ bớt hóa đơn. Nút lưu sẽ tự mở khi đủ số dư.'
                                            : 'Số dư chưa được xác minh trên máy chủ. Ứng dụng sẽ kiểm tra lại trước khi ghi.',
                                        style: TextStyle(
                                          color: colors.onErrorContainer,
                                        ),
                                      ),
                                      if (_confirmedCount < _rows.length)
                                        Text(
                                          'Tạm tính theo các hóa đơn đã đối chiếu.',
                                          style: TextStyle(
                                            color: colors.onErrorContainer,
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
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
                                label: const Text(
                                  'Đối chiếu nhanh các đề xuất',
                                ),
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
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              GestureDetector(
                                                onTap: () =>
                                                    _zoom(context, r.path),
                                                child: ClipRRect(
                                                  borderRadius:
                                                      BorderRadius.circular(8),
                                                  child: Image.file(
                                                    File(r.path),
                                                    width: 64,
                                                    height: 90,
                                                    fit: BoxFit.contain,
                                                    cacheWidth: 200,
                                                    errorBuilder: (_, _, _) =>
                                                        const Icon(
                                                          Icons
                                                              .broken_image_outlined,
                                                        ),
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(width: 12),
                                              Expanded(
                                                child: Column(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  children: [
                                                    Text(
                                                      'Hóa đơn ${i + 1}${r.region ? ' · Vùng cắt' : ''}',
                                                      style: theme
                                                          .textTheme
                                                          .labelMedium,
                                                    ),
                                                    Text(
                                                      r.merchant.isEmpty
                                                          ? 'Chưa rõ cửa hàng'
                                                          : r.merchant,
                                                      maxLines: 2,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: theme
                                                          .textTheme
                                                          .titleSmall,
                                                    ),
                                                    Text(
                                                      r.amount == null
                                                          ? 'Chưa xác định tiền'
                                                          : _money(r.amount!),
                                                      style: theme
                                                          .textTheme
                                                          .titleLarge
                                                          ?.copyWith(
                                                            fontWeight:
                                                                FontWeight.bold,
                                                          ),
                                                    ),
                                                    Text(
                                                      '${catalog.label(r.category)}${r.date == null ? '' : ' · HĐ: ${formatReceiptDate(r.date!)}'}',
                                                      style: theme
                                                          .textTheme
                                                          .bodySmall,
                                                    ),
                                                    Text(
                                                      'Ghi nhận: ${formatReceiptDate(r.occurredAt ?? transactionDay(DateTime.now()))}',
                                                      style: theme
                                                          .textTheme
                                                          .bodySmall,
                                                    ),
                                                    const SizedBox(height: 5),
                                                    Text(
                                                      r.saved
                                                          ? 'Đã lưu'
                                                          : r.parentOfCrops
                                                          ? 'Ảnh nguồn đã cắt – cần bỏ trước khi lưu'
                                                          : r.blocked
                                                          ? (r.review?.isAdjustment ==
                                                                    true
                                                                ? 'Điều chỉnh giảm – không lưu khoản chi'
                                                                : 'Nhiều hóa đơn – cần tách riêng')
                                                          : r.confirmed
                                                          ? 'Đã đối chiếu'
                                                          : 'Cần đối chiếu',
                                                      style: TextStyle(
                                                        fontWeight:
                                                            FontWeight.w600,
                                                        color: r.blocked
                                                            ? colors.error
                                                            : r.confirmed
                                                            ? colors.primary
                                                            : colors
                                                                  .onSurfaceVariant,
                                                      ),
                                                    ),
                                                    if (r.error != null)
                                                      Text(
                                                        r.error!,
                                                        style: TextStyle(
                                                          color: colors.error,
                                                        ),
                                                      ),
                                                  ],
                                                ),
                                              ),
                                              if (canEdit)
                                                PopupMenuButton<String>(
                                                  tooltip: 'Công cụ hóa đơn',
                                                  onSelected: (action) {
                                                    if (action == 'remove') {
                                                      setState(() {
                                                        _pickedPaths.remove(
                                                          r.path,
                                                        );
                                                        _rows.remove(r);
                                                      });
                                                    }
                                                    if (action == 'improve') {
                                                      unawaited(_improve(r));
                                                    }
                                                    if (action == 'split') {
                                                      unawaited(_split(r));
                                                    }
                                                    if (action == 'divider') {
                                                      unawaited(
                                                        _split(
                                                          r,
                                                          forceDivider: true,
                                                        ),
                                                      );
                                                    }
                                                    if (action == 'crop') {
                                                      unawaited(
                                                        _crop(r, add: false),
                                                      );
                                                    }
                                                    if (action == 'add') {
                                                      unawaited(
                                                        _crop(r, add: true),
                                                      );
                                                    }
                                                  },
                                                  itemBuilder: (_) => [
                                                    if (!r.blocked &&
                                                        !r.confirmed)
                                                      const PopupMenuItem(
                                                        value: 'improve',
                                                        child: Text(
                                                          'Cải thiện ảnh',
                                                        ),
                                                      ),
                                                    if (r
                                                            .review
                                                            ?.isAdjustment !=
                                                        true) ...[
                                                      if (!r.parentOfCrops) ...[
                                                        const PopupMenuItem(
                                                          value: 'split',
                                                          child: Text(
                                                            'Tách hóa đơn tự động',
                                                          ),
                                                        ),
                                                        const PopupMenuItem(
                                                          value: 'divider',
                                                          child: Text(
                                                            'Chia nhanh 2–4 tờ',
                                                          ),
                                                        ),
                                                        const PopupMenuItem(
                                                          value: 'crop',
                                                          child: Text(
                                                            'Cắt / xoay',
                                                          ),
                                                        ),
                                                      ],
                                                      if (_rows.length <
                                                          batchReceiptLimit)
                                                        const PopupMenuItem(
                                                          value: 'add',
                                                          child: Text(
                                                            'Cắt thêm tờ',
                                                          ),
                                                        ),
                                                    ],
                                                    const PopupMenuItem(
                                                      value: 'remove',
                                                      child: Text(
                                                        'Bỏ khỏi danh sách',
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                            ],
                                          ),
                                          if (canEdit) ...[
                                            const SizedBox(height: 8),
                                            if (!r.blocked)
                                              Row(
                                                children: [
                                                  Expanded(
                                                    child: r.confirmed
                                                        ? OutlinedButton.icon(
                                                            onPressed: () =>
                                                                _edit(r),
                                                            icon: const Icon(
                                                              Icons
                                                                  .edit_outlined,
                                                            ),
                                                            label: const Text(
                                                              'Sửa thông tin',
                                                            ),
                                                          )
                                                        : FilledButton.tonalIcon(
                                                            onPressed: () =>
                                                                _edit(r),
                                                            icon: const Icon(
                                                              Icons
                                                                  .fact_check_outlined,
                                                            ),
                                                            label: const Text(
                                                              'Đối chiếu',
                                                            ),
                                                          ),
                                                  ),
                                                  if (!r.confirmed &&
                                                      r.review?.suggestedAmount !=
                                                          null &&
                                                      r.error == null) ...[
                                                    const SizedBox(width: 6),
                                                    TextButton.icon(
                                                      onPressed: () => setState(
                                                        () =>
                                                            r.confirmed = true,
                                                      ),
                                                      icon: const Icon(
                                                        Icons.check,
                                                      ),
                                                      label: const Text('Đúng'),
                                                    ),
                                                  ],
                                                ],
                                              ),
                                            if (r.blocked &&
                                                !r.parentOfCrops &&
                                                r.review?.isAdjustment != true)
                                              SizedBox(
                                                width: double.infinity,
                                                child: FilledButton.tonalIcon(
                                                  onPressed: () => _split(r),
                                                  icon: const Icon(
                                                    Icons.content_cut,
                                                  ),
                                                  label: const Text(
                                                    'Tách hóa đơn',
                                                  ),
                                                ),
                                              ),
                                            if (r.parentOfCrops &&
                                                _rows.length <
                                                    batchReceiptLimit)
                                              SizedBox(
                                                width: double.infinity,
                                                child: OutlinedButton.icon(
                                                  onPressed: () =>
                                                      _crop(r, add: true),
                                                  icon: const Icon(Icons.add),
                                                  label: const Text(
                                                    'Cắt thêm tờ',
                                                  ),
                                                ),
                                              ),
                                            const SizedBox(height: 8),
                                            DropdownButtonFormField<String>(
                                              key: ValueKey(
                                                'wallet-${r.id}-${r.wallet}-${ids.contains(r.wallet)}',
                                              ),
                                              initialValue:
                                                  ids.contains(r.wallet)
                                                  ? r.wallet
                                                  : '',
                                              isExpanded: true,
                                              decoration: const InputDecoration(
                                                labelText:
                                                    'Ví riêng (tùy chọn)',
                                              ),
                                              items: [
                                                const DropdownMenuItem(
                                                  value: '',
                                                  child: Text('Dùng ví chung'),
                                                ),
                                                ...walletItems(),
                                              ],
                                              onChanged: (v) => setState(
                                                () => r.wallet = v == ''
                                                    ? null
                                                    : v,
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
                          ],
                        ),
                      ),
                      SafeArea(
                        top: false,
                        child: Container(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                          decoration: BoxDecoration(
                            color: colors.surface,
                            border: Border(
                              top: BorderSide(color: colors.outlineVariant),
                            ),
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (blockForFunds)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 8),
                                  child: Semantics(
                                    liveRegion: true,
                                    child: Row(
                                      children: [
                                        Icon(
                                          Icons.error_outline,
                                          color: colors.error,
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            shortages.length == 1
                                                ? '${walletNames[shortages.first.walletId] ?? 'Ví'} thiếu ${_money(shortages.first.missing)}. Đổi ví hoặc bỏ bớt hóa đơn.'
                                                : '${shortages.length} ví không đủ số dư. Xem chi tiết ở phần chọn ví.',
                                            maxLines: 3,
                                            overflow: TextOverflow.ellipsis,
                                            style: theme.textTheme.bodyMedium
                                                ?.copyWith(
                                                  color: colors.error,
                                                  fontWeight: FontWeight.bold,
                                                ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                )
                              else if (!_locked && _rows.isNotEmpty && !canSave)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 6),
                                  child: Text(
                                    'Đối chiếu từng tờ, chọn ví và bỏ ảnh nguồn đã tách.',
                                    style: theme.textTheme.bodySmall,
                                  ),
                                ),
                              if (_allSaved)
                                SizedBox(
                                  width: double.infinity,
                                  child: FilledButton(
                                    onPressed: _exit,
                                    child: const Text('Hoàn tất'),
                                  ),
                                )
                              else
                                SizedBox(
                                  width: double.infinity,
                                  child: FilledButton.icon(
                                    onPressed: canSave
                                        ? () => _save(walletNames)
                                        : null,
                                    icon: Icon(
                                      blockForFunds
                                          ? Icons.lock_outline
                                          : Icons.check_circle_outline,
                                    ),
                                    label: Text(saveLabel),
                                  ),
                                ),
                            ],
                          ),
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
