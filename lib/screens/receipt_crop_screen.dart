import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// Manual crop/90-degree rotation. Never overwrites the original photo.
class ReceiptCropScreen extends StatefulWidget {
  const ReceiptCropScreen({super.key, required this.path});
  final String path;

  @override
  State<ReceiptCropScreen> createState() => _ReceiptCropScreenState();
}

class _ReceiptCropScreenState extends State<ReceiptCropScreen> {
  ui.Image? _image;
  final _images = <ui.Image>[];
  Rect _region = const Rect.fromLTWH(0, 0, 1, 1);
  Offset? _anchor;
  bool _busy = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final bytes = await File(widget.path).readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes);
      try {
        final frame = await codec.getNextFrame();
        if (!mounted) {
          frame.image.dispose();
          return;
        }
        _images.add(frame.image);
        setState(() => _image = frame.image);
      } finally {
        codec.dispose();
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Không thể mở ảnh. Hãy chọn ảnh khác.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    for (final image in _images) {
      image.dispose();
    }
    super.dispose();
  }

  Future<void> _rotate({required bool clockwise}) async {
    final image = _image;
    if (image == null || _busy) return;
    setState(() => _busy = true);
    try {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      if (clockwise) {
        canvas.translate(image.height.toDouble(), 0);
        canvas.rotate(math.pi / 2);
      } else {
        canvas.translate(0, image.width.toDouble());
        canvas.rotate(-math.pi / 2);
      }
      canvas.drawImage(image, Offset.zero, Paint());
      final picture = recorder.endRecording();
      try {
        final next = await picture.toImage(image.height, image.width);
        if (!mounted) {
          next.dispose();
          return;
        }
        _images.add(next);
        setState(() {
          _image = next;
          _region = const Rect.fromLTWH(0, 0, 1, 1);
        });
      } finally {
        picture.dispose();
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Không thể xoay ảnh. Hãy thử ảnh nhỏ hơn.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _apply() async {
    final image = _image;
    if (image == null || _busy || _region.width < .04 || _region.height < .04) {
      return;
    }
    setState(() => _busy = true);
    String? path;
    try {
      final src = Rect.fromLTRB(
        _region.left * image.width,
        _region.top * image.height,
        _region.right * image.width,
        _region.bottom * image.height,
      );
      final scale = math.min(1.0, 4096 / math.max(src.width, src.height));
      final w = math.max(1, (src.width * scale).round());
      final h = math.max(1, (src.height * scale).round());
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawImageRect(
        image,
        src,
        Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
        Paint()..filterQuality = FilterQuality.high,
      );
      final picture = recorder.endRecording();
      try {
        final cropped = await picture.toImage(w, h);
        try {
          final data = await cropped.toByteData(format: ui.ImageByteFormat.png);
          if (data == null) throw StateError('Không thể mã hóa ảnh');
          path =
              '${Directory.systemTemp.path}${Platform.pathSeparator}expense_receipt_${DateTime.now().microsecondsSinceEpoch}.png';
          await File(path).writeAsBytes(
            data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
          );
          if (!mounted) {
            await File(path).delete();
            return;
          }
          Navigator.of(context).pop(path);
        } finally {
          cropped.dispose();
        }
      } finally {
        picture.dispose();
      }
    } catch (_) {
      if (path != null) {
        try {
          await File(path).delete();
        } catch (_) {
          /* best effort */
        }
      }
      if (mounted) {
        setState(() => _error = 'Không thể lưu vùng ảnh. Hãy thử lại.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Offset _normalized(Offset p, Size size) => Offset(
    (p.dx / size.width).clamp(0.0, 1.0).toDouble(),
    (p.dy / size.height).clamp(0.0, 1.0).toDouble(),
  );

  @override
  Widget build(BuildContext context) {
    final image = _image;
    return Scaffold(
      appBar: AppBar(title: const Text('Cắt và xoay hóa đơn')),
      body: SafeArea(
        child: Column(
          children: [
            const Padding(
              padding: EdgeInsets.all(12),
              child: Text(
                'Xoay ảnh để chữ đứng đúng chiều đọc, rồi kéo từ một góc đến góc đối diện nếu cần cắt. Xoay ảnh sẽ đặt lại vùng chọn.',
              ),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.all(8),
                child: Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            if (_busy) const LinearProgressIndicator(),
            Expanded(
              child: image == null
                  ? const Center(child: Text('Chưa có ảnh'))
                  : LayoutBuilder(
                      builder: (context, constraints) {
                        final scale = math.min(
                          constraints.maxWidth / image.width,
                          constraints.maxHeight / image.height,
                        );
                        final size = Size(
                          image.width * scale,
                          image.height * scale,
                        );
                        return Center(
                          child: SizedBox.fromSize(
                            size: size,
                            child: GestureDetector(
                              onPanStart: _busy
                                  ? null
                                  : (d) {
                                      _anchor = _normalized(
                                        d.localPosition,
                                        size,
                                      );
                                    },
                              onPanUpdate: _busy
                                  ? null
                                  : (d) {
                                      final a = _anchor;
                                      if (a != null) {
                                        setState(
                                          () => _region = Rect.fromPoints(
                                            a,
                                            _normalized(d.localPosition, size),
                                          ),
                                        );
                                      }
                                    },
                              onPanEnd: (_) => _anchor = null,
                              onPanCancel: () => _anchor = null,
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  RawImage(image: image, fit: BoxFit.fill),
                                  IgnorePointer(
                                    child: CustomPaint(
                                      painter: _CropOverlay(_region),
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
            Padding(
              padding: const EdgeInsets.all(12),
              child: Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: _busy || image == null
                        ? null
                        : () => _rotate(clockwise: false),
                    icon: const Icon(Icons.rotate_left),
                    label: const Text('Xoay trái'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _busy || image == null
                        ? null
                        : () => _rotate(clockwise: true),
                    icon: const Icon(Icons.rotate_right),
                    label: const Text('Xoay phải'),
                  ),
                  OutlinedButton(
                    onPressed: _busy
                        ? null
                        : () => setState(
                            () => _region = const Rect.fromLTWH(0, 0, 1, 1),
                          ),
                    child: const Text('Chọn toàn ảnh'),
                  ),
                  FilledButton.icon(
                    onPressed:
                        _busy ||
                            image == null ||
                            _region.width < .04 ||
                            _region.height < .04
                        ? null
                        : _apply,
                    icon: const Icon(Icons.check),
                    label: const Text('Quét vùng đã chọn'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CropOverlay extends CustomPainter {
  const _CropOverlay(this.region);
  final Rect region;
  @override
  void paint(Canvas canvas, Size size) {
    final selected = Rect.fromLTRB(
      region.left * size.width,
      region.top * size.height,
      region.right * size.width,
      region.bottom * size.height,
    );
    final outside = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addRect(selected);
    canvas.drawPath(outside, Paint()..color = Colors.black54);
    canvas.drawRect(
      selected,
      Paint()
        ..color = Colors.lightBlueAccent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(covariant _CropOverlay oldDelegate) =>
      oldDelegate.region != region;
}
