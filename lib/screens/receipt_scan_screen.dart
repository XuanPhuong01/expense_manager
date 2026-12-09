import '../widgets/category_scope.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image_picker/image_picker.dart';

import '../utils/receipt_parser.dart';
import '../utils/receipt_details.dart';
import '../utils/receipt_image_enhancer.dart';
import 'receipt_crop_screen.dart';
import 'receipt_batch_screen.dart';
import 'receipt_advanced_screen.dart';
import '../utils/receipt_advanced_image.dart';
import '../utils/receipt_advanced_pixels.dart';

/// Du lieu OCR tra ve cho man hinh them giao dich (chua tu luu Firebase).
class ReceiptScanResult {
  const ReceiptScanResult({
    required this.amount,
    required this.recognizedText,
    this.merchant,
    this.receiptDate,
    this.category = 'Khác',
  });

  final int amount;
  final String recognizedText;
  final String? merchant;
  final DateTime? receiptDate;
  final String category;
}

class ReceiptScanScreen extends StatefulWidget {
  const ReceiptScanScreen({super.key});

  @override
  State<ReceiptScanScreen> createState() => _ReceiptScanScreenState();
}

class _ReceiptScanScreenState extends State<ReceiptScanScreen> {
  final ImagePicker _picker = ImagePicker();
  final TextRecognizer _recognizer = TextRecognizer(
    script: TextRecognitionScript.latin,
  );
  final TextEditingController _amountController = TextEditingController();

  final _merchantController = TextEditingController();
  final _temporaryFiles = <String>[];
  DateTime? _receiptDate;
  String _category = 'Khác';
  bool _optionsExpanded = false;
  bool _dateEdited = false;
  bool _merchantEdited = false;
  bool _categoryEdited = false;
  bool _keptMetadata = false;
  bool _amountEdited = false;
  int? _previousAmountCandidate;
  String? _originalPath;
  String? _imagePath;
  String _recognizedText = '';
  bool _isProcessing = false;
  ReceiptReview? _review;
  bool _showAllOptions = false;
  String _scanMessage = 'Hãy chọn một ảnh hóa đơn để nhận dạng.';

  @override
  void dispose() {
    _amountController.dispose();
    _merchantController.dispose();
    for (final path in _temporaryFiles) {
      try {
        File(path).deleteSync();
      } catch (_) {
        /* best effort cleanup */
      }
    }
    unawaited(_recognizer.close());
    super.dispose();
  }

  // Chuyển văn bản và tọa độ từ ML Kit sang bộ phân tích hóa đơn.
  // Giữ nguyên nội dung từng dòng (kể cả khoảng trắng phân cách hàng nghìn).
  // Estimate local skew from the first and last meaningful word centers.
  // Ignore punctuation and very short spans to avoid noisy estimates.
  double? _lineSlope(TextLine line) {
    final words = line.elements
        .where((element) => RegExp(r'[A-Za-zÀ-ỹ0-9]').hasMatch(element.text))
        .toList();
    if (words.length < 2) {
      return null;
    }
    words.sort(
      (a, b) => a.boundingBox.center.dx.compareTo(b.boundingBox.center.dx),
    );
    final first = words.first.boundingBox;
    final last = words.last.boundingBox;
    final dx = last.center.dx - first.center.dx;
    if (dx < (first.height + last.height) * 0.65) {
      return null;
    }
    final slope = (last.center.dy - first.center.dy) / dx;
    if (slope.abs() < 0.06 || slope.abs() > 0.25) {
      return null;
    }
    return slope;
  }

  List<ReceiptLine> _receiptLines(RecognizedText recognized) {
    final lines = <ReceiptLine>[
      for (final block in recognized.blocks)
        for (final line in block.lines)
          ReceiptLine(
            line.text,
            left: line.boundingBox.left,
            top: line.boundingBox.top,
            right: line.boundingBox.right,
            bottom: line.boundingBox.bottom,
            slope: _lineSlope(line),
          ),
    ];

    return lines;
  }

  // Chỉ bật khi chạy debug với --dart-define=OCR_DEBUG=true.
  // Không lưu log vào Firestore và không dùng với hóa đơn cá nhân chưa che.
  static const _ocrDebug = bool.fromEnvironment('OCR_DEBUG');

  void _logOcrLayout(RecognizedText recognized, int? suggestedAmount) {
    if (!kDebugMode || !_ocrDebug) {
      return;
    }

    List<double> bounds(Rect rect) => [
      rect.left,
      rect.top,
      rect.right,
      rect.bottom,
    ];

    debugPrint('OCR_DEBUG BEGIN');
    for (var b = 0; b < recognized.blocks.length; b++) {
      final block = recognized.blocks[b];
      for (var l = 0; l < block.lines.length; l++) {
        final line = block.lines[l];
        debugPrint(
          'OCR_DEBUG ${jsonEncode({
            'block': b,
            'line': l,
            'text': line.text,
            'box': bounds(line.boundingBox),
            'elements': [
              for (final element in line.elements) {'text': element.text, 'box': bounds(element.boundingBox)},
            ],
          })}',
        );
      }
    }
    debugPrint('OCR_DEBUG END suggestedAmount=$suggestedAmount');
  }

  bool get _canConfirm {
    final amount = _amountValue;
    return !_isProcessing &&
        _imagePath != null &&
        !(_review?.isAdjustment ?? false) &&
        amount != null &&
        amount > 0 &&
        amount <= ReceiptParser.maxAmount;
  }

  Future<void> _pickAndRecognize(ImageSource source) async {
    if (_isProcessing) {
      return;
    }
    setState(() => _isProcessing = true);

    try {
      final XFile? image = await _picker.pickImage(source: source);
      if (!mounted || image == null) {
        return;
      }

      _originalPath = image.path;
      await _recognizePath(image.path);
    } catch (error) {
      if (!mounted) {
        return;
      }
      if (_recognizedText.isEmpty && _imagePath != null) {
        setState(() {
          _scanMessage =
              'Không thể nhận diện hóa đơn. Hãy thử lại hoặc nhập tay.';
        });
      }
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Không thể quét hóa đơn: $error')));
    } finally {
      if (mounted) {
        setState(() => _isProcessing = false);
      }
    }
  }

  int? get _amountValue =>
      int.tryParse(_amountController.text.replaceAll('.', '').trim());

  void _setAmount(int amount) {
    _amountController.text = formatReceiptMoney(amount);
    _amountController.selection = TextSelection.collapsed(
      offset: _amountController.text.length,
    );
  }

  Future<void> _recognizePath(
    String path, {
    bool sameReceipt = false,
    RecognizedText? preRecognized,
  }) async {
    final previous = ReceiptDetails(
      merchant: _merchantController.text.trim().isEmpty
          ? null
          : _merchantController.text.trim(),
      date: _receiptDate,
      category: _category,
    );
    final priorReview = _review;
    final priorAmountEdited = _amountEdited;
    final currentAmount = _amountValue;
    final previousAmount = currentAmount ?? _previousAmountCandidate;
    // Only a user selection or a plausible prior automatic total can be
    // offered again. Do not recycle arbitrary OCR quantities.
    final reusableAmount =
        previousAmount != null && (priorAmountEdited || previousAmount >= 1000);
    final previousMerchantEdited = _merchantEdited;
    final previousDateEdited = _dateEdited;
    final previousCategoryEdited = _categoryEdited;
    final allowMerge =
        sameReceipt &&
        _review != null &&
        !_review!.multipleReceipts &&
        !_review!.isAdjustment;
    setState(() {
      _imagePath = path;
      _recognizedText = '';
      _review = null;
      _showAllOptions = false;
      _optionsExpanded = false;
      _scanMessage = 'Đang phân tích hóa đơn…';
      _amountController.clear();
      _merchantController.clear();
      _receiptDate = null;
      _dateEdited = false;
      _merchantEdited = false;
      _categoryEdited = false;
      _keptMetadata = false;
      _amountEdited = false;
      _previousAmountCandidate = null;
      _category = 'Khác';
    });
    final recognized =
        preRecognized ??
        await _recognizer.processImage(InputImage.fromFilePath(path));
    if (!mounted) {
      return;
    }
    final lines = _receiptLines(recognized);
    final review = const ReceiptReviewParser().analyze(lines);
    final details = const ReceiptDetailsParser().parse(lines);
    final retainedSuggestion = allowMerge && !priorAmountEdited
        ? retainReceiptSuggestion(
            previous: priorReview,
            next: review,
            amount: previousAmount,
          )
        : null;
    final suggested = review.suggestedAmount ?? retainedSuggestion;
    final conflict =
        allowMerge &&
        reusableAmount &&
        suggested != null &&
        previousAmount != suggested;
    final manualAmount =
        allowMerge &&
            priorAmountEdited &&
            !review.isAdjustment &&
            !review.multipleReceipts &&
            currentAmount != null &&
            currentAmount > 0 &&
            currentAmount <= ReceiptParser.maxAmount
        ? currentAmount
        : null;
    final effectiveSuggestion = conflict ? null : (manualAmount ?? suggested);
    _logOcrLayout(recognized, suggested);
    setState(() {
      _recognizedText = recognized.text.trim();
      _review = review;
      // A multi-document image has no unique merchant/date. Never merge metadata.
      if (!review.multipleReceipts && !review.isAdjustment) {
        // An old amount is only an alternative, never an automatic total.
        if (allowMerge &&
            reusableAmount &&
            previousAmount > 0 &&
            previousAmount <= ReceiptParser.maxAmount &&
            previousAmount != suggested) {
          _previousAmountCandidate = previousAmount;
        }
        final merged = mergeReceiptDetails(
          previous,
          details,
          sameReceipt: allowMerge,
          merchantEdited: previousMerchantEdited,
          dateEdited: previousDateEdited,
          categoryEdited: previousCategoryEdited,
        );
        _merchantController.text = merged.merchant ?? '';
        _receiptDate = merged.date;
        _category = merged.category;
        _dateEdited = allowMerge && previousDateEdited;
        _merchantEdited = allowMerge && previousMerchantEdited;
        _categoryEdited = allowMerge && previousCategoryEdited;
        _keptMetadata =
            allowMerge &&
            (previous.merchant != null ||
                previous.date != null ||
                previous.category != 'Khác');
      }
      if (review.isAdjustment) {
        _scanMessage = 'Hóa đơn điều chỉnh giảm. Không tự ghi khoản chi. Quay lại màn hình giao dịch để xử lý thủ công.';
      } else if (review.multipleReceipts) {
        _scanMessage = 'Có dấu hiệu nhiều hóa đơn. Nên cắt riêng một hóa đơn, hoặc chỉ chọn số tiền của một tờ và tự điền thông tin.';
      } else if (conflict) {
        _scanMessage = 'Hai lần quét cho số tiền khác nhau. Hãy đối chiếu và chọn số đúng.';
      } else if (effectiveSuggestion != null) {
        _setAmount(effectiveSuggestion);
        _amountEdited =
            allowMerge &&
            priorAmountEdited &&
            previousAmount == effectiveSuggestion;
        _scanMessage = retainedSuggestion != null
            ? 'Hai lần quét cùng đọc được số tiền này. Hãy đối chiếu với ảnh.'
            : manualAmount != null
            ? 'Giữ số tiền bạn đã chọn. Hãy đối chiếu với ảnh.'
            : 'Đã gợi ý tổng tiền. Hãy đối chiếu với ảnh.';
      } else if (review.options.isNotEmpty) {
        _scanMessage = 'Chưa chắc chắn tổng tiền. Chọn một ứng viên hoặc nhập tay sau khi đối chiếu.';
      } else {
        _scanMessage =
            'Không có số tiền đủ rõ. Cắt ảnh, chọn ảnh rõ hơn hoặc nhập tay.';
      }
      _optionsExpanded =
          (effectiveSuggestion == null || review.multipleReceipts) &&
          !review.isAdjustment;
    });
  }

  // Optional retry on the current single receipt, without losing the old result
  // on a decoding/OCR failure. Never reuse data from a known multi-document image.
  // One optional retry in the existing OCR flow. The original image is kept.
  Future<String> _prepareReceiptRetry(
    String path,
    ReceiptFilter? filter,
  ) async {
    if (filter == null) {
      return enhanceReceiptImage(path);
    }
    final source = await readReceiptGray(path);
    final processed = await processReceiptGray(source, filter, null);
    final output =
        '${Directory.systemTemp.path}${Platform.pathSeparator}expense_receipt_retry_${DateTime.now().microsecondsSinceEpoch}.png';
    try {
      await writeReceiptGray(processed, output);
      return output;
    } catch (_) {
      try {
        await File(output).delete();
      } catch (_) {
        // Best effort cleanup.
      }
      rethrow;
    }
  }

  Future<void> _showReceiptImageTools() async {
    if (_isProcessing || (_review?.isAdjustment ?? false)) {
      return;
    }
    final multi = _review?.multipleReceipts ?? false;
    final choice = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text(
                  'Công cụ ảnh hóa đơn',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                ),
              ),
              ListTile(
                leading: const Icon(Icons.crop_rotate),
                title: Text(
                  multi ? 'Cắt riêng một hóa đơn' : 'Cắt hoặc xoay ảnh',
                ),
                onTap: () => Navigator.pop(sheetContext, 'crop'),
              ),
              if (!multi) ...[
                ListTile(
                  leading: const Icon(Icons.blur_off),
                  title: const Text('Giảm nhiễu hạt'),
                  subtitle: const Text('Ảnh có nhiều chấm nhiễu'),
                  onTap: () => Navigator.pop(sheetContext, 'median'),
                ),
                ListTile(
                  leading: const Icon(Icons.edit_outlined),
                  title: const Text('Làm rõ chữ hơi mờ'),
                  subtitle: const Text('Không phục hồi được chữ nhòe nặng'),
                  onTap: () => Navigator.pop(sheetContext, 'sharpen'),
                ),
                ListTile(
                  leading: const Icon(Icons.auto_fix_high),
                  title: const Text('Kết hợp làm rõ và giảm nhiễu'),
                  onTap: () => Navigator.pop(sheetContext, 'combined'),
                ),
                ListTile(
                  leading: const Icon(Icons.tonality),
                  title: const Text('Tăng tương phản toàn ảnh'),
                  subtitle: const Text('Cách xử lý của phiên bản trước'),
                  onTap: () => Navigator.pop(sheetContext, 'global'),
                ),
              ],
              const Divider(),
              ListTile(
                leading: const Icon(Icons.tune),
                title: const Text('Chỉnh phối cảnh / tìm vùng / thử nghiệm'),
                subtitle: const Text(
                  'Chọn bốn góc, tách vùng và so sánh kỹ thuật',
                ),
                onTap: () => Navigator.pop(sheetContext, 'advanced'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || choice == null || _isProcessing) {
      return;
    }
    switch (choice) {
      case 'crop':
        await _cropReceipt();
        break;
      case 'median':
        await _enhanceAndRecognize(filter: ReceiptFilter.median);
        break;
      case 'sharpen':
        await _enhanceAndRecognize(filter: ReceiptFilter.sharpen);
        break;
      case 'combined':
        await _enhanceAndRecognize(filter: ReceiptFilter.combined);
        break;
      case 'global':
        await _enhanceAndRecognize();
        break;
      case 'advanced':
        await _openAdvancedReceipt();
        break;
    }
  }

  Future<void> _enhanceAndRecognize({ReceiptFilter? filter}) async {
    final path = _imagePath;
    final prior = _review;
    if (path == null ||
        _isProcessing ||
        (prior?.isAdjustment ?? false) ||
        (prior?.multipleReceipts ?? false)) {
      return;
    }
    setState(() => _isProcessing = true);
    String? enhancedPath;
    var retained = false;
    try {
      enhancedPath = await _prepareReceiptRetry(path, filter);
      if (!mounted) {
        return;
      }
      final recognized = await _recognizer.processImage(
        InputImage.fromFilePath(enhancedPath),
      );
      if (!mounted) {
        return;
      }
      final next = const ReceiptReviewParser().analyze(
        _receiptLines(recognized),
      );
      // Do not replace a usable old total with a weaker advanced retry.
      // Adjustment/multiple-receipt warnings still flow through the old safety path.
      if (filter != null && !next.isAdjustment && !next.multipleReceipts) {
        final oldAmount = _amountValue;
        final newAmount = next.suggestedAmount;
        if (oldAmount != null &&
            newAmount == null &&
            !next.options.any((option) => option.amount == oldAmount)) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Lần quét mới chưa đọc lại được số tiền cũ. Đã giữ kết quả trước; hãy đối chiếu hóa đơn.',
              ),
            ),
          );
          return;
        }
        if (oldAmount != null && newAmount != null && oldAmount != newAmount) {
          final useNew = await showDialog<bool>(
            context: context,
            builder: (dialogContext) => AlertDialog(
              title: const Text('Hai lần quét khác nhau'),
              content: Text(
                'Kết quả đang dùng: ${formatReceiptMoney(oldAmount)} đ\nĐề xuất mới: ${formatReceiptMoney(newAmount)} đ\nHãy đối chiếu hóa đơn. Không tự lưu giao dịch.',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext, false),
                  child: const Text('Giữ kết quả cũ'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(dialogContext, true),
                  child: const Text('Xem kết quả mới'),
                ),
              ],
            ),
          );
          if (!mounted || useNew != true) {
            return;
          }
        }
      }
      if (!next.isAdjustment &&
          !next.multipleReceipts &&
          next.suggestedAmount == null &&
          next.options.isEmpty &&
          _amountValue != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Lần quét mới chưa cho kết quả tốt hơn. Giữ kết quả trước đó.',
            ),
          ),
        );
        return;
      }
      _temporaryFiles.add(enhancedPath);
      retained = true;
      await _recognizePath(
        enhancedPath,
        sameReceipt: true,
        preRecognized: recognized,
      );
      if (!mounted) {
        return;
      }
      setState(
        () => _scanMessage = 'Đã cải thiện ảnh và quét lại. $_scanMessage',
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Không thể cải thiện ảnh hoặc quét lại. Hãy thử cắt vùng chữ hoặc chọn ảnh rõ hơn.',
            ),
          ),
        );
      }
    } finally {
      if (!retained && enhancedPath != null) {
        try {
          await File(enhancedPath).delete();
        } catch (_) {
          /* best effort */
        }
      }
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  Future<void> _openAdvancedReceipt() async {
    final path = _imagePath;
    if (path == null || _isProcessing || (_review?.isAdjustment ?? false)) {
      return;
    }
    final selection = await Navigator.of(context)
        .push<ReceiptAdvancedSelection>(
          MaterialPageRoute(
            builder: (_) => ReceiptAdvancedScreen(
              path: path,
              sourceIsMultiple: _review?.multipleReceipts ?? false,
              toLines: _receiptLines,
            ),
          ),
        );
    if (selection == null) {
      return;
    }
    if (!mounted) {
      try {
        await File(selection.path).delete();
      } catch (_) {
        // Best effort cleanup.
      }
      return;
    }
    // Validate the selected result before the old screen state is touched.
    final lines = _receiptLines(selection.recognized);
    final review = const ReceiptReviewParser().analyze(lines);
    if (review.isAdjustment || review.multipleReceipts) {
      try {
        await File(selection.path).delete();
      } catch (_) {
        // Best effort cleanup.
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Kết quả cần xử lý riêng. Giữ nguyên hóa đơn hiện tại.',
            ),
          ),
        );
      }
      return;
    }
    if (!mounted) {
      return;
    }
    _temporaryFiles.add(selection.path);
    setState(() => _isProcessing = true);
    try {
      await _recognizePath(
        selection.path,
        sameReceipt: selection.sameReceipt,
        preRecognized: selection.recognized,
      );
    } finally {
      if (mounted) {
        setState(() => _isProcessing = false);
      }
    }
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final date = await showDialog<DateTime>(
      context: context,
      builder: (_) => _ReceiptDateDialog(initial: _receiptDate, today: now),
    );
    if (!mounted || date == null) {
      return;
    }
    setState(() {
      _receiptDate = date;
      _dateEdited = true;
    });
  }

  Future<void> _restoreOriginal() async {
    final path = _originalPath;
    if (path == null || path == _imagePath || _isProcessing) {
      return;
    }
    setState(() => _isProcessing = true);
    try {
      await _recognizePath(path);
    } catch (_) {
      if (mounted) {
        setState(
          () => _scanMessage = 'Không đọc được ảnh gốc. Hãy chọn lại ảnh.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isProcessing = false);
      }
    }
  }

  Future<void> _cropReceipt() async {
    final path = _imagePath;
    if (path == null || _isProcessing || (_review?.isAdjustment ?? false)) {
      return;
    }
    var sameReceipt = false;
    if (_review != null &&
        !_review!.multipleReceipts &&
        (_merchantController.text.trim().isNotEmpty ||
            _receiptDate != null ||
            _category != 'Khác' ||
            _merchantEdited ||
            _dateEdited ||
            _categoryEdited ||
            _amountValue != null ||
            _previousAmountCandidate != null)) {
      final choice = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Mục đích cắt ảnh'),
          content: const Text(
            'Nếu chỉ cắt vùng tiền hoặc xoay cùng một hóa đơn, chọn Cùng hóa đơn để giữ thông tin. Nếu tách hóa đơn khác, chọn Tách hóa đơn / đọc lại để không dùng nhầm dữ liệu.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Hủy'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Tách hóa đơn / đọc lại'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Cùng hóa đơn'),
            ),
          ],
        ),
      );
      if (!mounted || choice == null) {
        return;
      }
      sameReceipt = choice;
    }
    final result = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => ReceiptCropScreen(path: path)),
    );
    if (!mounted || result == null) {
      return;
    }
    _temporaryFiles.add(result);
    setState(() => _isProcessing = true);
    try {
      final recognized = await _recognizer.processImage(
        InputImage.fromFilePath(result),
      );
      if (!mounted) return;
      await _recognizePath(
        result,
        sameReceipt: sameReceipt,
        preRecognized: recognized,
      );
    } catch (_) {
      if (mounted) {
        setState(
          () => _scanMessage = 'Không thể đọc ảnh đã chỉnh. Đang giữ kết quả trước; hãy thử lại.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isProcessing = false);
      }
    }
  }

  void _confirm() {
    final amount = _amountValue;
    if (!_canConfirm || amount == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Vui lòng kiểm tra ảnh và nhập số tiền hợp lệ.'),
        ),
      );
      return;
    }
    Navigator.of(context).pop(
      ReceiptScanResult(
        amount: amount,
        recognizedText: _recognizedText,
        merchant: _merchantController.text.trim().isEmpty
            ? null
            : _merchantController.text.trim(),
        receiptDate: _receiptDate,
        category: _category,
      ),
    );
  }

  void _zoomReceipt() {
    final path = _imagePath;
    if (path == null) {
      return;
    }
    showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: const Text('Đối chiếu hóa đơn'),
              trailing: IconButton(
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ),
            SizedBox(
              height: MediaQuery.sizeOf(context).height * 0.62,
              child: InteractiveViewer(
                maxScale: 5,
                child: Center(
                  child: Image.file(File(path), fit: BoxFit.contain),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildOptions() {
    final review = _review;
    if (review == null || review.isAdjustment || review.options.isEmpty) {
      return const SizedBox.shrink();
    }
    final options = _showAllOptions ? review.options : review.options.take(3);
    final current = _amountValue;
    return Card(
      margin: const EdgeInsets.only(top: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                current != null
                    ? 'Chọn số tiền khác'
                    : 'Chọn số tiền từ hóa đơn',
              ),
              trailing: Icon(
                _optionsExpanded ? Icons.expand_less : Icons.expand_more,
              ),
              onTap: () => setState(() => _optionsExpanded = !_optionsExpanded),
            ),
            if (_optionsExpanded) ...[
              const SizedBox(height: 4),
              const Text(
                'Các số dưới đây chỉ là ứng viên OCR; có thể gồm đơn giá, thuế hoặc mã số. Không phải tất cả đều là tổng tiền.',
              ),
              const SizedBox(height: 8),
              for (final option in options)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  enabled: !_isProcessing,
                  leading: Icon(
                    current == option.amount
                        ? Icons.check_circle
                        : Icons.radio_button_unchecked,
                  ),
                  title: Text('${formatReceiptMoney(option.amount)} đ'),
                  subtitle: Text(option.reason),
                  onTap: _isProcessing
                      ? null
                      : () => setState(() {
                          _setAmount(option.amount);
                          _amountEdited = true;
                          _scanMessage = review.multipleReceipts
                              ? 'Có dấu hiệu nhiều hóa đơn. Chỉ xác nhận số tiền của một tờ.'
                              : 'Đã chọn số tiền. Hãy kiểm tra ảnh trước khi xác nhận.';
                        }),
                ),
              if (review.options.length > 3)
                TextButton(
                  onPressed: () =>
                      setState(() => _showAllOptions = !_showAllOptions),
                  child: Text(
                    _showAllOptions
                        ? 'Thu gọn danh sách'
                        : 'Xem tất cả (${review.options.length})',
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final hasImage = _imagePath != null;
    final blocked = _review?.isAdjustment ?? false;
    final multi = _review?.multipleReceipts ?? false;
    final ready = hasImage && !_isProcessing && !blocked;
    final amount = _amountValue;
    final statusColor = blocked || multi
        ? colors.error
        : amount != null && amount > 0
        ? colors.primary
        : colors.onSurfaceVariant;
    return Scaffold(
      appBar: AppBar(title: const Text('Quét hóa đơn thông minh')),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _canConfirm ? _confirm : null,
                  icon: const Icon(Icons.check_circle_outline),
                  label: const Text('Xác nhận thông tin hóa đơn'),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Chưa lưu giao dịch. Bạn sẽ kiểm tra và chọn ví ở bước sau.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          children: [
            const Text(
              'Chụp hoặc chọn một hóa đơn rõ nét. Kiểm tra các thông tin gợi ý trước khi xác nhận.',
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _isProcessing
                        ? null
                        : () => _pickAndRecognize(ImageSource.camera),
                    icon: const Icon(Icons.camera_alt_outlined),
                    label: const Text('Chụp ảnh'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _isProcessing
                        ? null
                        : () => _pickAndRecognize(ImageSource.gallery),
                    icon: const Icon(Icons.photo_library_outlined),
                    label: const Text('Chọn ảnh'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _isProcessing
                  ? null
                  : () async {
                      await Navigator.of(context).push<void>(
                        MaterialPageRoute<void>(
                          builder: (_) =>
                              ReceiptBatchScreen(toLines: _receiptLines),
                        ),
                      );
                    },
              icon: const Icon(Icons.collections_outlined),
              label: const Text('Quét nhiều hóa đơn'),
            ),
            if (_isProcessing) ...[
              const SizedBox(height: 16),
              const LinearProgressIndicator(),
            ],
            if (hasImage) ...[
              const SizedBox(height: 12),
              Card(
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    InkWell(
                      onTap: _zoomReceipt,
                      child: Image.file(
                        File(_imagePath!),
                        height: 190,
                        fit: BoxFit.contain,
                        width: double.infinity,
                      ),
                    ),
                    Wrap(
                      alignment: WrapAlignment.center,
                      children: [
                        TextButton.icon(
                          onPressed: _zoomReceipt,
                          icon: const Icon(Icons.zoom_in),
                          label: const Text('Phóng to'),
                        ),
                        TextButton.icon(
                          onPressed: _isProcessing || blocked
                              ? null
                              : _cropReceipt,
                          icon: const Icon(Icons.crop_rotate),
                          label: const Text('Cắt / xoay ảnh'),
                        ),
                        TextButton.icon(
                          onPressed: _isProcessing || blocked || multi
                              ? null
                              : () => _enhanceAndRecognize(
                                  filter: ReceiptFilter.clahe,
                                ),
                          icon: const Icon(Icons.auto_fix_high),
                          label: const Text('Cải thiện ảnh / quét lại'),
                        ),
                        TextButton.icon(
                          onPressed: _isProcessing || blocked
                              ? null
                              : _showReceiptImageTools,
                          icon: const Icon(Icons.tune),
                          label: const Text('Công cụ ảnh'),
                        ),
                        if (_originalPath != null &&
                            _originalPath != _imagePath)
                          TextButton.icon(
                            onPressed: _isProcessing ? null : _restoreOriginal,
                            icon: const Icon(Icons.restore),
                            label: const Text('Quét lại ảnh gốc'),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            blocked || multi
                                ? Icons.warning_amber_rounded
                                : amount != null && amount > 0
                                ? Icons.check_circle_outline
                                : Icons.info_outline,
                            color: statusColor,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _scanMessage,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: statusColor,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _amountController,
                        enabled: ready,
                        keyboardType: TextInputType.number,
                        inputFormatters: [ReceiptMoneyFormatter()],
                        onChanged: (_) => setState(() {
                          _amountEdited = true;
                          _scanMessage = multi
                              ? 'Có dấu hiệu nhiều hóa đơn. Chỉ nhập số tiền của một tờ.'
                              : 'Số tiền do bạn nhập. Hãy đối chiếu với hóa đơn.';
                        }),
                        style: theme.textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'Tổng thanh toán',
                          suffixText: '₫',
                          hintText: '0',
                          prefixIcon: Icon(Icons.payments_outlined),
                        ),
                      ),
                      if (ready &&
                          !multi &&
                          _previousAmountCandidate != null &&
                          amount != _previousAmountCandidate) ...[
                        const SizedBox(height: 8),
                        Text(
                          'Số tiền từ lần quét trước của cùng hóa đơn (chưa được xác minh). Chỉ dùng lại sau khi đối chiếu ảnh.',
                          style: theme.textTheme.bodySmall,
                        ),
                        OutlinedButton.icon(
                          onPressed: () => setState(() {
                            _setAmount(_previousAmountCandidate!);
                            _amountEdited = true;
                            _scanMessage = 'Đã chọn số tiền từ lần quét trước. Hãy đối chiếu trước khi xác nhận.';
                          }),
                          icon: const Icon(Icons.history),
                          label: Text(
                            'Dùng lại ${formatReceiptMoney(_previousAmountCandidate!)} đ',
                          ),
                        ),
                      ],
                      if (ready && !multi && amount == null)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(
                            'Nếu chữ đang nằm ngang hoặc lộn ngược, hãy xoay ảnh về chiều đọc bình thường rồi quét lại.',
                            style: theme.textTheme.bodySmall,
                          ),
                        ),
                      if (multi && !_isProcessing)
                        OutlinedButton.icon(
                          onPressed: _cropReceipt,
                          icon: const Icon(Icons.crop_rotate),
                          label: const Text('Cắt riêng một hóa đơn'),
                        ),
                      _buildOptions(),
                    ],
                  ),
                ),
              ),
              if (!blocked) ...[
                const SizedBox(height: 12),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          'Thông tin hóa đơn',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (_keptMetadata)
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Text(
                              'Đã giữ thông tin từ lần quét trước của cùng hóa đơn. Hãy đối chiếu lại.',
                              style: theme.textTheme.bodySmall,
                            ),
                          ),
                        if (_merchantController.text.trim().isEmpty ||
                            _receiptDate == null)
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Text(
                              'Còn thông tin chưa xác định. Bạn có thể bổ sung hoặc để trống.',
                              style: theme.textTheme.bodySmall,
                            ),
                          ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _merchantController,
                          enabled: ready,
                          maxLength: 100,
                          minLines: 1,
                          maxLines: 3,
                          decoration: const InputDecoration(
                            labelText: 'Cửa hàng / chứng từ',
                            hintText: 'Chưa xác định',
                            prefixIcon: Icon(Icons.storefront_outlined),

                            counterText: '',
                          ),
                          onChanged: (_) =>
                              setState(() => _merchantEdited = true),
                        ),
                        const SizedBox(height: 12),
                        DropdownButtonFormField<String>(
                          key: ValueKey(_category),
                          initialValue: _category,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Danh mục gợi ý',
                            prefixIcon: Icon(Icons.category_outlined),
                          ),
                          items: CategoryScope.of(context)
                              .choices('expense', selected: _category)
                              .map(
                                (c) => DropdownMenuItem(
                                  value: c,
                                  child: Text(
                                    CategoryScope.of(context).label(c),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              )
                              .toList(),
                          onChanged: ready
                              ? (value) {
                                  if (value != null) {
                                    setState(() {
                                      _category = value;
                                      _categoryEdited = true;
                                    });
                                  }
                                }
                              : null,
                        ),
                        const SizedBox(height: 12),
                        OutlinedButton.icon(
                          onPressed: ready ? _pickDate : null,
                          icon: const Icon(Icons.calendar_month_outlined),
                          label: Text(
                            _receiptDate == null
                                ? 'Ngày hóa đơn · Nhập / chọn ngày'
                                : 'Ngày hóa đơn: ${formatReceiptDate(_receiptDate!)}',
                          ),
                        ),
                        if (_receiptDate != null)
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  _dateEdited ? 'Ngày do bạn chọn' : 'Ngày gợi ý từ OCR, hãy kiểm tra cả năm',
                                  style: theme.textTheme.bodySmall,
                                ),
                              ),
                              TextButton(
                                onPressed: ready
                                    ? () => setState(() {
                                        _receiptDate = null;
                                        _dateEdited = true;
                                      })
                                    : null,
                                child: const Text('Bỏ ngày'),
                              ),
                            ],
                          ),
                        if (_receiptDate == null)
                          Text(
                            'Chưa đọc được ngày. Nhập dd/MM/yyyy hoặc chọn lịch.',
                            style: theme.textTheme.bodySmall,
                          ),
                        const SizedBox(height: 8),
                        Text(
                          'Ghi chú gợi ý: ${_merchantController.text.trim().isEmpty ? 'Hóa đơn' : 'Hóa đơn: ${_merchantController.text.trim()}'}${_receiptDate == null ? '' : ' | ${formatReceiptDate(_receiptDate!)}'}',
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              ExpansionTile(
                title: const Text('Chi tiết văn bản OCR'),
                children: [
                  if (_recognizedText.isNotEmpty)
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton.icon(
                        onPressed: () async {
                          await Clipboard.setData(
                            ClipboardData(text: _recognizedText),
                          );
                          if (!context.mounted) {
                            return;
                          }
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Đã sao chép văn bản OCR'),
                            ),
                          );
                        },
                        icon: const Icon(Icons.copy_outlined),
                        label: const Text('Sao chép'),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: SizedBox(
                      width: double.infinity,
                      child: SelectableText(
                        _recognizedText.isEmpty
                            ? 'Chưa có văn bản nhận diện.'
                            : _recognizedText,
                        textAlign: TextAlign.left,
                      ),
                    ),
                  ),
                ],
              ),
            ] else ...[
              const SizedBox(height: 28),
              Icon(
                Icons.receipt_long_outlined,
                size: 64,
                color: colors.outline,
              ),
              const SizedBox(height: 8),
              const Text('Chưa chọn hóa đơn', textAlign: TextAlign.center),
            ],
          ],
        ),
      ),
    );
  }
}

class _ReceiptDateDialog extends StatefulWidget {
  const _ReceiptDateDialog({required this.initial, required this.today});
  final DateTime? initial;
  final DateTime today;
  @override
  State<_ReceiptDateDialog> createState() => _ReceiptDateDialogState();
}

class _ReceiptDateDialogState extends State<_ReceiptDateDialog> {
  late final TextEditingController _controller;
  String? _error;
  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(
      text: widget.initial == null ? '' : formatReceiptDate(widget.initial!),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final date = parseManualReceiptDate(_controller.text, widget.today);
    if (date == null) {
      setState(() => _error = 'Nhập ngày hợp lệ, không ở tương lai.');
      return;
    }
    Navigator.pop(context, date);
  }

  Future<void> _calendar() async {
    final date = await showDatePicker(
      context: context,
      initialDate:
          parseManualReceiptDate(_controller.text, widget.today) ??
          widget.today,
      firstDate: DateTime(1900),
      lastDate: widget.today,
      initialEntryMode: DatePickerEntryMode.calendarOnly,
      helpText: 'Chọn ngày hóa đơn',
      cancelText: 'Hủy',
      confirmText: 'Chọn',
    );
    if (!mounted || date == null) {
      return;
    }
    setState(() {
      _controller.text = formatReceiptDate(date);
      _error = null;
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Ngày hóa đơn'),
    scrollable: true,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          controller: _controller,
          keyboardType: TextInputType.datetime,
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'[0-9/]')),
            LengthLimitingTextInputFormatter(10),
          ],
          decoration: InputDecoration(
            labelText: 'Ngày/tháng/năm',
            hintText: '19/10/2023',
            errorText: _error,
          ),
          onSubmitted: (_) => _submit(),
        ),
        const SizedBox(height: 8),
        TextButton.icon(
          onPressed: _calendar,
          icon: const Icon(Icons.calendar_month),
          label: const Text('Mở lịch'),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Hủy'),
      ),
      FilledButton(onPressed: _submit, child: const Text('Xác nhận')),
    ],
  );
}

class ReceiptMoneyFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final digits = newValue.text.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.length > 12) {
      return oldValue;
    }
    if (digits.isEmpty) {
      return const TextEditingValue();
    }
    final value = int.tryParse(digits);
    if (value == null) {
      return oldValue;
    }
    final formatted = formatReceiptMoney(value);
    // Keep cursor near the edited digits, including deletion around separators.
    final caret = newValue.selection.extentOffset
        .clamp(0, newValue.text.length)
        .toInt();
    final rightDigits = newValue.text
        .substring(caret)
        .replaceAll(RegExp(r'[^0-9]'), '')
        .length;
    var offset = formatted.length;
    var remaining = rightDigits;
    while (offset > 0 && remaining > 0) {
      offset--;
      if (formatted[offset] != '.') {
        remaining--;
      }
    }
    return TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: offset),
    );
  }
}
