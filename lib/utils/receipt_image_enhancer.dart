import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

/// A bounded percentile stretch; avoids extreme amplification of flat images.
class ReceiptTone {
  const ReceiptTone(this.gain, this.offset);
  final double gain;
  final double offset;

  factory ReceiptTone.fromHistogram(List<int> histogram) {
    if (histogram.length != 256 || histogram.any((n) => n < 0)) {
      throw ArgumentError('Expected 256 nonnegative histogram bins');
    }
    final count = histogram.fold<int>(0, (a, b) => a + b);
    if (count == 0) {
      return const ReceiptTone(1, 0);
    }
    int percentile(double p) {
      final target = math.max(1, (count * p).ceil());
      var sum = 0;
      for (var i = 0; i < 256; i++) {
        sum += histogram[i];
        if (sum >= target) {
          return i;
        }
      }
      return 255;
    }

    final low = percentile(.05);
    final high = percentile(.95);
    if (high - low < 12) {
      return const ReceiptTone(1, 0);
    }
    final gain = (235 / (high - low)).clamp(1.0, 2.4).toDouble();
    if (gain == 1) {
      return const ReceiptTone(1, 0);
    }
    final offset = 128 - gain * (low + high) / 2;
    return ReceiptTone(gain, offset);
  }

  List<double> get matrix => [
    .299 * gain,
    .587 * gain,
    .114 * gain,
    0,
    offset,
    .299 * gain,
    .587 * gain,
    .114 * gain,
    0,
    offset,
    .299 * gain,
    .587 * gain,
    .114 * gain,
    0,
    offset,
    0,
    0,
    0,
    1,
    0,
  ];
}

/// On-device, optional preprocessing. Never overwrites the original image.
/// Resampling helps small printed characters, not missing detail or handwriting.
Future<String> enhanceReceiptImage(String path) async {
  final bytes = await File(path).readAsBytes();
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  try {
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    try {
      final longest = math.max(descriptor.width, descriptor.height);
      final scale = math.min(1.5, 3000 / longest);
      final width = math.max(1, (descriptor.width * scale).round());
      final height = math.max(1, (descriptor.height * scale).round());
      final codec = await descriptor.instantiateCodec(
        targetWidth: width,
        targetHeight: height,
      );
      try {
        final frame = await codec.getNextFrame();
        final image = frame.image;
        try {
          final rgba = await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          );
          if (rgba == null) {
            throw StateError('Không đọc được điểm ảnh');
          }
          final histogram = List<int>.filled(256, 0);
          final step = math.max(
            1,
            (image.width * image.height / 100000).ceil(),
          );
          for (var p = 0; p < image.width * image.height; p += step) {
            final i = p * 4;
            if (rgba.getUint8(i + 3) < 250) {
              continue;
            }
            final y =
                (.299 * rgba.getUint8(i) +
                        .587 * rgba.getUint8(i + 1) +
                        .114 * rgba.getUint8(i + 2))
                    .round();
            histogram[y]++;
          }
          final tone = ReceiptTone.fromHistogram(histogram);
          final recorder = ui.PictureRecorder();
          final canvas = ui.Canvas(recorder);
          canvas.drawColor(const ui.Color(0xFFFFFFFF), ui.BlendMode.src);
          canvas.drawImage(
            image,
            ui.Offset.zero,
            ui.Paint()..colorFilter = ui.ColorFilter.matrix(tone.matrix),
          );
          final picture = recorder.endRecording();
          try {
            final output = await picture.toImage(image.width, image.height);
            try {
              final data = await output.toByteData(
                format: ui.ImageByteFormat.png,
              );
              if (data == null) {
                throw StateError('Không mã hóa được ảnh');
              }
              final file = File(
                '${Directory.systemTemp.path}${Platform.pathSeparator}expense_receipt_enhanced_${DateTime.now().microsecondsSinceEpoch}.png',
              );
              try {
                await file.writeAsBytes(
                  data.buffer.asUint8List(
                    data.offsetInBytes,
                    data.lengthInBytes,
                  ),
                );
                return file.path;
              } catch (_) {
                try {
                  await file.delete();
                } catch (_) {
                  /* best effort */
                }
                rethrow;
              }
            } finally {
              output.dispose();
            }
          } finally {
            picture.dispose();
          }
        } finally {
          image.dispose();
        }
      } finally {
        codec.dispose();
      }
    } finally {
      descriptor.dispose();
    }
  } finally {
    buffer.dispose();
  }
}
