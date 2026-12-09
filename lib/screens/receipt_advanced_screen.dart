import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

import '../utils/receipt_advanced_image.dart';
import '../utils/receipt_advanced_pixels.dart';
import '../utils/receipt_details.dart';
import '../utils/receipt_parser.dart';
import '../utils/receipt_image_enhancer.dart';

class ReceiptAdvancedSelection {
  const ReceiptAdvancedSelection(this.path, this.recognized, this.sameReceipt);
  final String path;
  final RecognizedText recognized;
  final bool sameReceipt;
}

class _Trial {
  const _Trial(
    this.label,
    this.path,
    this.recognized,
    this.review,
    this.details,
    this.processingMs,
    this.recognitionMs,
    this.region,
  );
  final String label, path;
  final RecognizedText recognized;
  final ReceiptReview review;
  final ReceiptDetails details;
  final int processingMs, recognitionMs;
  final bool region;
  bool get usable =>
      !review.isAdjustment &&
      !review.multipleReceipts &&
      (review.suggestedAmount != null || review.options.isNotEmpty);
}

/// Independent experimental workspace. Nothing is saved to Firebase here.
class ReceiptAdvancedScreen extends StatefulWidget {
  const ReceiptAdvancedScreen({
    super.key,
    required this.path,
    required this.sourceIsMultiple,
    required this.toLines,
  });
  final String path;
  final bool sourceIsMultiple;
  final List<ReceiptLine> Function(RecognizedText) toLines;

  @override
  State<ReceiptAdvancedScreen> createState() => _ReceiptAdvancedScreenState();
}

class _ReceiptAdvancedScreenState extends State<ReceiptAdvancedScreen> {
  final _recognizer = TextRecognizer(script: TextRecognitionScript.latin);
  final _truth = TextEditingController();
  final _trials = <_Trial>[];
  final _regions = <List<ReceiptPoint>>[];
  ReceiptGray? _source;
  Directory? _temp;
  bool _busy = false;
  bool _picking = false;
  bool _disposed = false;
  bool _cleaned = false;
  String? _error;
  ReceiptFilter _mode = ReceiptFilter.clahe;
  int _serial = 0;
  int _selected = 0;
  final _points = <ReceiptPoint>[];

  static String _label(ReceiptFilter mode) => switch (mode) {
    ReceiptFilter.original => 'Mức xám (không lọc thêm)',
    ReceiptFilter.median => 'Khử nhiễu Median 3×3',
    ReceiptFilter.sharpen => 'Làm sắc nét nhẹ',
    ReceiptFilter.clahe => 'Tương phản cục bộ CLAHE',
    ReceiptFilter.combined => 'Median + CLAHE + sắc nét',
  };
  static String _money(int? value) =>
      value == null ? 'Chưa đề xuất' : '${formatReceiptMoney(value)} đ';

  @override
  void initState() {
    super.initState();
    unawaited(
      _run(() async {
        _temp = await Directory.systemTemp.createTemp('expense_ocr_lab_');
        if (!mounted) {
          return;
        }
        // Baseline reads exactly the input file, not a grayscale conversion.
        await _scan('Ảnh đầu vào', widget.path, 0, false);
      }),
    );
  }

  Future<void> _cleanup() async {
    if (_cleaned) {
      return;
    }
    _cleaned = true;
    try {
      await _recognizer.close();
    } catch (_) {
      /* best effort */
    }
    try {
      await _temp?.delete(recursive: true);
    } catch (_) {
      /* best effort */
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _truth.dispose();
    if (!_busy) {
      unawaited(_cleanup());
    }
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy || !mounted) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'Không thể hoàn tất. Kiểm tra ảnh hoặc thứ tự bốn góc và thử lại. Kết quả trước vẫn được giữ.',
        );
      }
    } finally {
      _busy = false;
      if (mounted) {
        setState(() {});
      }
      if (_disposed) {
        await _cleanup();
      }
    }
  }

  Future<void> _scan(
    String label,
    String path,
    int processingMs,
    bool region,
  ) async {
    if (!mounted) {
      return;
    }
    final timer = Stopwatch()..start();
    final recognized = await _recognizer.processImage(
      InputImage.fromFilePath(path),
    );
    timer.stop();
    if (!mounted) {
      return;
    }
    final lines = widget.toLines(recognized);
    final review = const ReceiptReviewParser().analyze(lines);
    final details = const ReceiptDetailsParser().parse(lines);
    setState(() {
      _trials.add(
        _Trial(
          label,
          path,
          recognized,
          review,
          details,
          processingMs,
          timer.elapsedMilliseconds,
          region,
        ),
      );
      _selected = _trials.length - 1;
    });
  }

  Future<ReceiptGray> _gray() async {
    final existing = _source;
    if (existing != null) {
      return existing;
    }
    final image = await readReceiptGray(widget.path);
    _source = image;
    return image;
  }

  Future<void> _filter(
    ReceiptFilter mode, {
    List<ReceiptPoint>? corners,
    String? regionName,
  }) async {
    if (!mounted) {
      return;
    }
    final timer = Stopwatch()..start();
    final source = await _gray();
    if (!mounted) {
      return;
    }
    final output = await processReceiptGray(source, mode, corners);
    if (!mounted) {
      return;
    }
    final path =
        '${_temp!.path}${Platform.pathSeparator}result_${_serial++}.png';
    await writeReceiptGray(output, path);
    timer.stop();
    await _scan(
      '${regionName == null ? '' : '$regionName · '}${_label(mode)}',
      path,
      timer.elapsedMilliseconds,
      corners != null,
    );
  }

  Future<void> _global() async {
    final timer = Stopwatch()..start();
    // Existing enhancement implementation remains unchanged.
    final path = await enhanceReceiptImage(widget.path);
    try {
      if (!mounted) {
        return;
      }
      final target =
          '${_temp!.path}${Platform.pathSeparator}global_${_serial++}.png';
      await File(path).copy(target);
      timer.stop();
      await _scan(
        'Tăng tương phản cũ',
        target,
        timer.elapsedMilliseconds,
        false,
      );
    } finally {
      try {
        await File(path).delete();
      } catch (_) {
        /* best effort */
      }
    }
  }

  Future<void> _detect() async {
    final source = await _gray();
    final regions = await proposeReceiptRegions(source);
    if (!mounted) {
      return;
    }
    setState(() {
      _regions.clear();
      _regions.addAll(regions.map((r) => r.corners));
      _points.clear();
      _picking = false;
      if (regions.isEmpty) {
        _error = 'Chưa tìm được vùng giấy đủ rõ. Chọn bốn góc thủ công.';
      }
    });
  }

  bool get _adjustment =>
      _trials.isNotEmpty && _trials.first.review.isAdjustment;

  Future<void> _scanRegions() async {
    final regions = _regions.map((r) => List<ReceiptPoint>.of(r)).toList();
    for (var i = 0; i < regions.length; i++) {
      if (!mounted) {
        return;
      }
      await _filter(_mode, corners: regions[i], regionName: 'Vùng ${i + 1}');
    }
  }

  String _outcome(_Trial trial) {
    if (trial.review.isAdjustment) {
      return 'Chặn điều chỉnh giảm';
    }
    if (trial.review.multipleReceipts) {
      return 'Cảnh báo nhiều hóa đơn';
    }
    final truth = int.tryParse(_truth.text);
    if (truth == null || truth <= 0 || trial.region) {
      return trial.review.suggestedAmount == null
          ? 'Cần xác nhận'
          : 'Có đề xuất';
    }
    if (trial.review.suggestedAmount == truth) {
      return 'Đề xuất đúng';
    }
    if (trial.review.options.any((v) => v.amount == truth)) {
      return trial.review.suggestedAmount == null
          ? 'Có ứng viên đúng'
          : 'Đề xuất sai, có ứng viên đúng';
    }
    return trial.review.suggestedAmount == null
        ? 'Không tìm được số đúng'
        : 'Đề xuất sai, không có ứng viên đúng';
  }

  Future<void> _copy() async {
    final rows = [
      'Phuong phap\tDap an\tDe xuat\tSo ung vien\tXu ly ms\tOCR ms\tKet qua',
      for (final t in _trials)
        '${t.label}\t${t.region ? '' : _truth.text}\t${t.review.suggestedAmount ?? ''}\t${t.review.options.length}\t${t.processingMs}\t${t.recognitionMs}\t${_outcome(t)}',
    ];
    await Clipboard.setData(ClipboardData(text: rows.join('\n')));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Đã sao chép số liệu thử nghiệm, không kèm ảnh hoặc văn bản OCR.',
          ),
        ),
      );
    }
  }

  Future<void> _use(_Trial trial) async {
    if (_busy ||
        _adjustment ||
        !trial.usable ||
        (widget.sourceIsMultiple && !trial.region)) {
      return;
    }
    final multiple =
        widget.sourceIsMultiple || _trials.first.review.multipleReceipts;
    final choice = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Dùng kết quả thử nghiệm?'),
        content: Text(
          trial.region
              ? 'Chọn Cùng hóa đơn nếu chỉ chỉnh phối cảnh/cắt vùng của hóa đơn hiện tại. Chọn Hóa đơn riêng khi tách một tờ khác. Không tự lưu giao dịch.'
              : 'Đưa kết quả của cùng ảnh về màn hình OCR. Quy tắc đối chiếu cũ vẫn áp dụng. Chưa lưu giao dịch.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Hủy'),
          ),
          if (trial.region)
            OutlinedButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Hóa đơn riêng'),
            ),
          if (!multiple)
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(trial.region ? 'Cùng hóa đơn' : 'Dùng kết quả'),
            ),
        ],
      ),
    );
    if (!mounted || choice == null) {
      return;
    }
    await _run(() async {
      final target =
          '${Directory.systemTemp.path}${Platform.pathSeparator}expense_ocr_selected_${DateTime.now().microsecondsSinceEpoch}.png';
      // Preserve original format for input file (ML Kit consumed it already).
      final ext = trial.path.split('.').last.toLowerCase();
      final destination =
          '${target.substring(0, target.length - 3)}${RegExp(r'^[a-z0-9]{1,5}$').hasMatch(ext) ? ext : 'png'}';
      try {
        await File(trial.path).copy(destination);
        if (!mounted) {
          await File(destination).delete();
          return;
        }
        Navigator.pop(
          context,
          ReceiptAdvancedSelection(
            destination,
            trial.recognized,
            choice && !multiple,
          ),
        );
      } catch (_) {
        try {
          await File(destination).delete();
        } catch (_) {
          /* best effort */
        }
        rethrow;
      }
    });
  }

  Widget _sourcePreview() {
    final source = _source;
    if (source == null) {
      return Image.file(File(widget.path), height: 190, fit: BoxFit.contain);
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final aspect = source.width / source.height;
        final w = constraints.maxWidth < 360 * aspect
            ? constraints.maxWidth
            : 360 * aspect;
        final h = w / aspect;
        return Center(
          child: SizedBox(
            width: w,
            height: h,
            child: GestureDetector(
              onTapUp: !_picking || _busy
                  ? null
                  : (d) {
                      setState(() {
                        if (_points.length == 4) {
                          _points.clear();
                        }
                        _points.add(
                          ReceiptPoint(
                            (d.localPosition.dx / w).clamp(0.0, 1.0).toDouble(),
                            (d.localPosition.dy / h).clamp(0.0, 1.0).toDouble(),
                          ),
                        );
                      });
                    },
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Image.file(File(widget.path), fit: BoxFit.fill),
                  IgnorePointer(
                    child: CustomPaint(
                      painter: _RegionsPainter(_regions, _points),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final current = _trials.isEmpty ? null : _trials[_selected];
    final theme = Theme.of(context);
    final fullBlocked =
        widget.sourceIsMultiple ||
        (_trials.isNotEmpty &&
            (_trials.first.review.isAdjustment ||
                _trials.first.review.multipleReceipts));
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(title: const Text('Xử lý ảnh nâng cao')),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const Text(
                'Chế độ thử nghiệm. Ảnh và thông tin đang quét không đổi nếu quay lại. Chỉ dùng kết quả sau khi đối chiếu.',
              ),
              if (_busy) ...[
                const SizedBox(height: 8),
                const LinearProgressIndicator(),
                const Text('Đang xử lý ảnh và nhận diện…'),
              ],
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    _error!,
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ),
              if (!_busy && _trials.isEmpty && _temp != null)
                OutlinedButton(
                  onPressed: () =>
                      _run(() => _scan('Ảnh đầu vào', widget.path, 0, false)),
                  child: const Text('Thử quét lại ảnh đầu vào'),
                ),
              if (_adjustment)
                const Text(
                  'Hóa đơn điều chỉnh giảm: không áp dụng xử lý vùng hoặc ghi khoản chi.',
                ),
              const SizedBox(height: 12),
              _sourcePreview(),
              const SizedBox(height: 8),
              const Text(
                'Chữ nhạt hoặc bóng đổ: CLAHE. Nhiễu hạt: Median. Chữ hơi nhòe: sắc nét nhẹ. Nhòe nặng: chụp lại.',
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<ReceiptFilter>(
                initialValue: _mode,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Phương pháp xử lý',
                  border: OutlineInputBorder(),
                ),
                items: ReceiptFilter.values
                    .map(
                      (m) => DropdownMenuItem(value: m, child: Text(_label(m))),
                    )
                    .toList(),
                onChanged: _busy
                    ? null
                    : (m) {
                        if (m != null) {
                          setState(() => _mode = m);
                        }
                      },
              ),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  FilledButton(
                    onPressed:
                        _busy ||
                            _temp == null ||
                            _trials.isEmpty ||
                            fullBlocked ||
                            _trials.length >= 12
                        ? null
                        : () => _run(() => _filter(_mode)),
                    child: const Text('Thử phương pháp'),
                  ),
                  OutlinedButton(
                    onPressed:
                        _busy ||
                            _temp == null ||
                            _trials.isEmpty ||
                            fullBlocked ||
                            _trials.length >= 12
                        ? null
                        : () => _run(_global),
                    child: const Text('So với tương phản cũ'),
                  ),
                  OutlinedButton(
                    onPressed:
                        _busy || _temp == null || _trials.isEmpty || _adjustment
                        ? null
                        : () => _run(_detect),
                    child: const Text('Gợi ý vùng hóa đơn'),
                  ),
                  OutlinedButton(
                    onPressed:
                        _busy || _temp == null || _trials.isEmpty || _adjustment
                        ? null
                        : () => _run(() async {
                            await _gray();
                            if (mounted) {
                              setState(() {
                                _picking = true;
                                _points.clear();
                              });
                            }
                          }),
                    child: const Text('Chọn 4 góc thủ công'),
                  ),
                ],
              ),
              if (_picking) ...[
                Text(
                  'Chạm lần lượt: trên trái → trên phải → dưới phải → dưới trái (${_points.length}/4).',
                ),
                Wrap(
                  spacing: 8,
                  children: [
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () => setState(() => _points.clear()),
                      child: const Text('Chọn lại'),
                    ),
                    FilledButton(
                      onPressed:
                          _busy || _points.length != 4 || _regions.length >= 4
                          ? null
                          : () => setState(() {
                              _regions.add(List.of(_points));
                              _points.clear();
                              _picking = false;
                            }),
                      child: const Text('Thêm vùng'),
                    ),
                  ],
                ),
              ],
              if (_regions.isNotEmpty) ...[
                Text(
                  '${_regions.length} vùng gợi ý/chọn. Kiểm tra đường viền, không mặc định là hóa đơn.',
                ),
                Wrap(
                  spacing: 8,
                  children: [
                    for (var i = 0; i < _regions.length; i++)
                      InputChip(
                        label: Text('Vùng ${i + 1}'),
                        onDeleted: _busy
                            ? null
                            : () => setState(() => _regions.removeAt(i)),
                      ),
                  ],
                ),
                FilledButton.icon(
                  onPressed: _busy || _trials.length + _regions.length > 12
                      ? null
                      : () => _run(_scanRegions),
                  icon: const Icon(Icons.document_scanner_outlined),
                  label: const Text('Quét riêng từng vùng'),
                ),
              ],
              if (_trials.length >= 12)
                const Text(
                  'Đã đạt 12 lượt thử. Quay lại và mở lại để thử tiếp.',
                ),
              const Divider(height: 28),
              Text('So sánh kết quả', style: theme.textTheme.titleMedium),
              const Text(
                'Nhập tổng tiền đúng trên ảnh đầu vào để đánh giá các lượt quét toàn ảnh. Không dùng một đáp án chung cho nhiều vùng.',
              ),
              TextField(
                controller: _truth,
                enabled: !_busy && !fullBlocked,
                keyboardType: TextInputType.number,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(12),
                ],
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: 'Tổng tiền đối chiếu (không bắt buộc)',
                ),
              ),
              for (var i = 0; i < _trials.length; i++)
                Card(
                  child: ListTile(
                    selected: i == _selected,
                    onTap: _busy ? null : () => setState(() => _selected = i),
                    title: Text(_trials[i].label),
                    subtitle: Text(
                      '${_money(_trials[i].review.suggestedAmount)} · ${_outcome(_trials[i])}\n${_trials[i].review.options.length} ứng viên · xử lý ${_trials[i].processingMs} ms · OCR ${_trials[i].recognitionMs} ms',
                    ),
                    trailing: Icon(
                      i == _selected ? Icons.check_circle : Icons.chevron_right,
                    ),
                  ),
                ),
              if (current != null) ...[
                const SizedBox(height: 8),
                Text(
                  'Đang xem: ${current.label}',
                  style: theme.textTheme.titleMedium,
                ),
                SizedBox(
                  height: 230,
                  child: InteractiveViewer(
                    maxScale: 5,
                    child: Center(
                      child: Image.file(
                        File(current.path),
                        fit: BoxFit.contain,
                      ),
                    ),
                  ),
                ),
                Text('Tổng tiền: ${_money(current.review.suggestedAmount)}'),
                Text('Cửa hàng: ${current.details.merchant ?? 'Chưa rõ'}'),
                Text(
                  'Ngày: ${current.details.date == null ? 'Chưa rõ' : formatReceiptDate(current.details.date!)} · ${current.details.category}',
                ),
                const Text('Ứng viên (không phải tất cả đều là tổng tiền):'),
                for (final option in current.review.options.take(5))
                  Text('${_money(option.amount)} — ${option.reason}'),
                FilledButton(
                  onPressed:
                      _busy ||
                          _adjustment ||
                          !current.usable ||
                          (fullBlocked && !current.region)
                      ? null
                      : () => _use(current),
                  child: const Text('Dùng kết quả đang xem'),
                ),
                OutlinedButton.icon(
                  onPressed: _busy ? null : _copy,
                  icon: const Icon(Icons.copy),
                  label: const Text('Sao chép bảng thử nghiệm'),
                ),
                const Text(
                  'Thời gian xử lý gồm đọc/giải mã nếu chưa có bộ nhớ đệm, lọc và ghi ảnh. OCR chỉ đo gọi ML Kit. Không phải độ chính xác hay benchmark chuẩn thiết bị.',
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _RegionsPainter extends CustomPainter {
  const _RegionsPainter(this.regions, this.points);
  final List<List<ReceiptPoint>> regions;
  final List<ReceiptPoint> points;
  @override
  void paint(Canvas canvas, Size size) {
    Offset offset(ReceiptPoint p) =>
        Offset(p.x * size.width, p.y * size.height);
    for (final group in [...regions, if (points.isNotEmpty) points]) {
      if (group.isEmpty) {
        continue;
      }
      final path = Path()
        ..moveTo(offset(group.first).dx, offset(group.first).dy);
      for (final p in group.skip(1)) {
        path.lineTo(offset(p).dx, offset(p).dy);
      }
      if (group.length == 4) {
        path.close();
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = Colors.lightBlueAccent
          ..strokeWidth = 3
          ..style = PaintingStyle.stroke,
      );
      for (final p in group) {
        canvas.drawCircle(offset(p), 5, Paint()..color = Colors.orange);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _RegionsPainter oldDelegate) => true;
}
