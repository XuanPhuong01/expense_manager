import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show compute;

import 'receipt_advanced_pixels.dart';

/// Decode on the UI isolate, bound pixel count, run CPU filters on a worker.
Future<ReceiptGray> readReceiptGray(String path) async {
  final file = File(path);
  if (await file.length() > 25 * 1024 * 1024) {
    throw StateError('Ảnh quá lớn (trên 25 MB).');
  }
  final buffer = await ui.ImmutableBuffer.fromUint8List(
    await file.readAsBytes(),
  );
  try {
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    try {
      final scale = math.min(
        1.0,
        math.min(
          2200 / math.max(descriptor.width, descriptor.height),
          math.sqrt(3000000 / (descriptor.width * descriptor.height)),
        ),
      );
      final codec = await descriptor.instantiateCodec(
        targetWidth: math.max(1, (descriptor.width * scale).round()),
        targetHeight: math.max(1, (descriptor.height * scale).round()),
      );
      try {
        final frame = await codec.getNextFrame();
        final image = frame.image;
        try {
          final data = await image.toByteData(
            format: ui.ImageByteFormat.rawStraightRgba,
          );
          if (data == null) {
            throw StateError('Không đọc được ảnh');
          }
          final w = image.width, h = image.height;
          final rgba = data.buffer.asUint8List(
            data.offsetInBytes,
            data.lengthInBytes,
          );
          return await compute(_grayWorker, (w, h, rgba));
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

ReceiptGray _grayWorker((int, int, Uint8List) input) =>
    ReceiptGray.fromRgba(input.$1, input.$2, input.$3);

ReceiptGray _filterWorker(
  (ReceiptGray, ReceiptFilter, List<ReceiptPoint>?) input,
) {
  final corners = input.$3;
  final region = corners == null ? input.$1 : rectifyReceipt(input.$1, corners);
  return applyReceiptFilter(region, input.$2);
}

Future<ReceiptGray> processReceiptGray(
  ReceiptGray source,
  ReceiptFilter mode,
  List<ReceiptPoint>? corners,
) => compute(_filterWorker, (source, mode, corners));

Future<List<ReceiptRegion>> proposeReceiptRegions(ReceiptGray source) =>
    compute(detectReceiptRegions, source);

Uint8List _rgbaWorker(Uint8List pixels) {
  final bytes = Uint8List(pixels.length * 4);
  for (var i = 0; i < pixels.length; i++) {
    final j = i * 4;
    bytes[j] = pixels[i];
    bytes[j + 1] = pixels[i];
    bytes[j + 2] = pixels[i];
    bytes[j + 3] = 255;
  }
  return bytes;
}

Future<void> writeReceiptGray(ReceiptGray image, String path) async {
  final rgba = await compute(_rgbaWorker, image.pixels);
  final buffer = await ui.ImmutableBuffer.fromUint8List(rgba);
  try {
    final descriptor = ui.ImageDescriptor.raw(
      buffer,
      width: image.width,
      height: image.height,
      pixelFormat: ui.PixelFormat.rgba8888,
    );
    try {
      final codec = await descriptor.instantiateCodec();
      try {
        final frame = await codec.getNextFrame();
        try {
          final data = await frame.image.toByteData(
            format: ui.ImageByteFormat.png,
          );
          if (data == null) {
            throw StateError('Không mã hóa được ảnh');
          }
          await File(path).writeAsBytes(
            data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
          );
        } finally {
          frame.image.dispose();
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
