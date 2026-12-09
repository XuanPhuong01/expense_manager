import 'dart:math' as math;
import 'dart:typed_data';

/// Pure Dart, no dependency on ML Kit or Flutter rendering.
class ReceiptGray {
  ReceiptGray(this.width, this.height, this.pixels) {
    if (width < 1 || height < 1 || pixels.length != width * height) {
      throw ArgumentError('Invalid image dimensions');
    }
  }
  final int width, height;
  final Uint8List pixels;
  int at(int x, int y) =>
      pixels[y.clamp(0, height - 1).toInt() * width +
          x.clamp(0, width - 1).toInt()];
  factory ReceiptGray.fromRgba(int w, int h, Uint8List rgba) {
    if (rgba.length != w * h * 4) {
      throw ArgumentError('Invalid RGBA');
    }
    final out = Uint8List(w * h);
    for (var i = 0; i < out.length; i++) {
      final j = i * 4;
      // rawStraightRgba is unpremultiplied: composite transparent pixels on white.
      final a = rgba[j + 3] / 255;
      out[i] =
          ((.299 * rgba[j] + .587 * rgba[j + 1] + .114 * rgba[j + 2]) * a +
                  255 * (1 - a))
              .round();
    }
    return ReceiptGray(w, h, out);
  }
}

enum ReceiptFilter { original, median, sharpen, clahe, combined }

ReceiptGray medianReceipt(ReceiptGray image) {
  final out = Uint8List(image.pixels.length);
  final values = List<int>.filled(9, 0);
  for (var y = 0; y < image.height; y++) {
    for (var x = 0; x < image.width; x++) {
      var i = 0;
      for (var dy = -1; dy <= 1; dy++) {
        for (var dx = -1; dx <= 1; dx++) {
          values[i++] = image.at(x + dx, y + dy);
        }
      }
      // Insertion sort of nine samples (bounded work).
      for (var k = 1; k < 9; k++) {
        final value = values[k];
        var j = k - 1;
        while (j >= 0 && values[j] > value) {
          values[j + 1] = values[j];
          j--;
        }
        values[j + 1] = value;
      }
      out[y * image.width + x] = values[4];
    }
  }
  return ReceiptGray(image.width, image.height, out);
}

ReceiptGray sharpenReceipt(ReceiptGray image) {
  final out = Uint8List(image.pixels.length);
  for (var y = 0; y < image.height; y++) {
    for (var x = 0; x < image.width; x++) {
      final p = image.at(x, y);
      final blur =
          (image.at(x - 1, y) +
              image.at(x + 1, y) +
              image.at(x, y - 1) +
              image.at(x, y + 1) +
              4 * p) /
          8;
      out[y * image.width + x] = (p + .8 * (p - blur))
          .round()
          .clamp(0, 255)
          .toInt();
    }
  }
  return ReceiptGray(image.width, image.height, out);
}

/// Contrast-limited adaptive histogram equalization with tile interpolation.
ReceiptGray claheReceipt(ReceiptGray image) {
  final w = image.width, h = image.height;
  final nx = math.max(1, math.min(8, w ~/ 32));
  final ny = math.max(1, math.min(8, h ~/ 32));
  final maps = <Uint8List>[];
  for (var ty = 0; ty < ny; ty++) {
    for (var tx = 0; tx < nx; tx++) {
      final x0 = tx * w ~/ nx, x1 = (tx + 1) * w ~/ nx;
      final y0 = ty * h ~/ ny, y1 = (ty + 1) * h ~/ ny;
      final hist = List<int>.filled(256, 0);
      for (var y = y0; y < y1; y++) {
        for (var x = x0; x < x1; x++) {
          hist[image.pixels[y * w + x]]++;
        }
      }
      final map = Uint8List(256);
      final n = (x1 - x0) * (y1 - y0);
      final occupied = hist.where((v) => v > 0).length;
      if (occupied < 2) {
        for (var i = 0; i < 256; i++) {
          map[i] = i;
        }
      } else {
        final limit = math.max(1, (2.0 * n / 256).ceil());
        var excess = 0;
        for (var i = 0; i < 256; i++) {
          if (hist[i] > limit) {
            excess += hist[i] - limit;
            hist[i] = limit;
          }
        }
        final share = excess ~/ 256, remainder = excess % 256;
        for (var i = 0; i < 256; i++) {
          hist[i] += share;
        }
        if (remainder > 0) {
          for (var i = 0; i < remainder; i++) {
            hist[i * 256 ~/ remainder]++;
          }
        }
        var cdf = 0;
        for (var i = 0; i < 256; i++) {
          cdf += hist[i];
          // Mild blend preserves the original tone and thin print.
          map[i] = (.25 * i + .75 * 255 * cdf / n)
              .round()
              .clamp(0, 255)
              .toInt();
        }
      }
      maps.add(map);
    }
  }
  final out = Uint8List(w * h);
  for (var y = 0; y < h; y++) {
    final gy = ((y + .5) * ny / h - .5).clamp(0.0, (ny - 1).toDouble());
    final ya = gy.floor(), yb = math.min(ya + 1, ny - 1), fy = gy - ya;
    for (var x = 0; x < w; x++) {
      final gx = ((x + .5) * nx / w - .5).clamp(0.0, (nx - 1).toDouble());
      final xa = gx.floor(), xb = math.min(xa + 1, nx - 1), fx = gx - xa;
      final v = image.pixels[y * w + x];
      final a = maps[ya * nx + xa][v] * (1 - fx) + maps[ya * nx + xb][v] * fx;
      final b = maps[yb * nx + xa][v] * (1 - fx) + maps[yb * nx + xb][v] * fx;
      out[y * w + x] = (a * (1 - fy) + b * fy).round().clamp(0, 255).toInt();
    }
  }
  return ReceiptGray(w, h, out);
}

ReceiptGray applyReceiptFilter(ReceiptGray image, ReceiptFilter mode) =>
    switch (mode) {
      ReceiptFilter.original => image,
      ReceiptFilter.median => medianReceipt(image),
      ReceiptFilter.sharpen => sharpenReceipt(image),
      ReceiptFilter.clahe => claheReceipt(image),
      ReceiptFilter.combined => sharpenReceipt(
        claheReceipt(medianReceipt(image)),
      ),
    };

class ReceiptPoint {
  const ReceiptPoint(this.x, this.y);
  final double x, y;
}

class ReceiptRegion {
  const ReceiptRegion(this.left, this.top, this.right, this.bottom);
  final double left, top, right, bottom;
  double get area => (right - left) * (bottom - top);
  List<ReceiptPoint> get corners => [
    ReceiptPoint(left, top),
    ReceiptPoint(right, top),
    ReceiptPoint(right, bottom),
    ReceiptPoint(left, bottom),
  ];
}

/// Propose bright paper components on a darker background. Not a trained detector.
/// Returns at most four non-overlapping boxes, with an explicit manual fallback.
List<ReceiptRegion> detectReceiptRegions(ReceiptGray image) {
  final scale = math.min(1.0, 160 / math.max(image.width, image.height));
  final w = math.max(1, (image.width * scale).round());
  final h = math.max(1, (image.height * scale).round());
  final small = Uint8List(w * h);
  final histogram = List<int>.filled(256, 0);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final v = image.at(
        ((x + .5) * image.width / w).floor(),
        ((y + .5) * image.height / h).floor(),
      );
      small[y * w + x] = v;
      histogram[v]++;
    }
  }
  int quantile(double p) {
    var sum = 0;
    for (var i = 0; i < 256; i++) {
      sum += histogram[i];
      if (sum >= w * h * p) {
        return i;
      }
    }
    return 255;
  }

  final dark = quantile(.15), light = quantile(.85);
  if (light - dark < 35) {
    return [];
  }
  final threshold = math.max(135, dark + .58 * (light - dark));
  final mask = Uint8List(w * h);
  // Majority filter fills small gaps caused by printed characters.
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      var count = 0, total = 0;
      for (var dy = -1; dy <= 1; dy++) {
        for (var dx = -1; dx <= 1; dx++) {
          final xx = x + dx, yy = y + dy;
          if (xx >= 0 && xx < w && yy >= 0 && yy < h) {
            total++;
            if (small[yy * w + xx] >= threshold) {
              count++;
            }
          }
        }
      }
      if (count * 2 >= total) {
        mask[y * w + x] = 1;
      }
    }
  }
  final result = <ReceiptRegion>[];
  for (var i = 0; i < mask.length; i++) {
    if (mask[i] == 0) {
      continue;
    }
    final queue = <int>[i];
    mask[i] = 0;
    var minX = w, minY = h, maxX = 0, maxY = 0;
    for (var k = 0; k < queue.length; k++) {
      final p = queue[k], x = p % w, y = p ~/ w;
      minX = math.min(minX, x);
      maxX = math.max(maxX, x);
      minY = math.min(minY, y);
      maxY = math.max(maxY, y);
      void add(int xx, int yy) {
        if (xx < 0 || xx >= w || yy < 0 || yy >= h) {
          return;
        }
        final j = yy * w + xx;
        if (mask[j] != 0) {
          mask[j] = 0;
          queue.add(j);
        }
      }

      add(x - 1, y);
      add(x + 1, y);
      add(x, y - 1);
      add(x, y + 1);
    }
    final bw = maxX - minX + 1, bh = maxY - minY + 1;
    final area = bw * bh;
    if (queue.length < w * h * .045 ||
        bw < w * .10 ||
        bh < h * .16 ||
        queue.length < area * .58 ||
        area > w * h * .94) {
      continue;
    }
    result.add(
      ReceiptRegion(
        math.max(0, minX - 2) / w,
        math.max(0, minY - 2) / h,
        math.min(w, maxX + 3) / w,
        math.min(h, maxY + 3) / h,
      ),
    );
  }
  result.sort((a, b) => b.area.compareTo(a.area));
  final kept = <ReceiptRegion>[];
  for (final r in result) {
    final overlaps = kept.any(
      (q) =>
          math.min(r.right, q.right) > math.max(r.left, q.left) &&
          math.min(r.bottom, q.bottom) > math.max(r.top, q.top),
    );
    if (!overlaps) {
      kept.add(r);
    }
    if (kept.length == 4) {
      break;
    }
  }
  kept.sort((a, b) => a.left.compareTo(b.left));
  return kept;
}

/// Inverse projective mapping from an output rectangle to a convex quadrilateral.
/// Points must be TL, TR, BR, BL in normalized source coordinates.
ReceiptGray rectifyReceipt(ReceiptGray image, List<ReceiptPoint> corners) {
  if (corners.length != 4 ||
      corners.any(
        (p) =>
            !p.x.isFinite ||
            !p.y.isFinite ||
            p.x < 0 ||
            p.x > 1 ||
            p.y < 0 ||
            p.y > 1,
      )) {
    throw ArgumentError('Choose four valid corners');
  }
  final p = corners
      .map(
        (q) => ReceiptPoint(q.x * (image.width - 1), q.y * (image.height - 1)),
      )
      .toList();
  double cross(ReceiptPoint a, ReceiptPoint b, ReceiptPoint c) =>
      (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x);
  for (var i = 0; i < 4; i++) {
    if (cross(p[i], p[(i + 1) % 4], p[(i + 2) % 4]) <= 1) {
      throw ArgumentError('Corners must follow TL, TR, BR, BL');
    }
  }
  double distance(ReceiptPoint a, ReceiptPoint b) =>
      math.sqrt(math.pow(a.x - b.x, 2) + math.pow(a.y - b.y, 2));
  final wide = math.max(distance(p[0], p[1]), distance(p[3], p[2]));
  final high = math.max(distance(p[0], p[3]), distance(p[1], p[2]));
  if (wide < 24 || high < 24) {
    throw ArgumentError('Region is too small');
  }
  final scale = math.min(1.0, 2000 / math.max(wide, high));
  final w = math.max(2, (wide * scale).round() + 1),
      h = math.max(2, (high * scale).round() + 1);
  final dx1 = p[1].x - p[2].x,
      dx2 = p[3].x - p[2].x,
      dx3 = p[0].x - p[1].x + p[2].x - p[3].x;
  final dy1 = p[1].y - p[2].y,
      dy2 = p[3].y - p[2].y,
      dy3 = p[0].y - p[1].y + p[2].y - p[3].y;
  final den = dx1 * dy2 - dx2 * dy1;
  if (den.abs() < 1e-9) {
    throw ArgumentError('Degenerate region');
  }
  final g = (dx3 * dy2 - dx2 * dy3) / den, j = (dx1 * dy3 - dx3 * dy1) / den;
  if ([1.0, 1 + g, 1 + j, 1 + g + j].any((z) => z <= 1e-6)) {
    throw ArgumentError('Invalid perspective');
  }
  final a = p[1].x - p[0].x + g * p[1].x, b = p[3].x - p[0].x + j * p[3].x;
  final d = p[1].y - p[0].y + g * p[1].y, e = p[3].y - p[0].y + j * p[3].y;
  final out = Uint8List(w * h);
  for (var y = 0; y < h; y++) {
    final v = y / (h - 1);
    for (var x = 0; x < w; x++) {
      final u = x / (w - 1), z = 1 + g * u + j * v;
      final sx = ((a * u + b * v + p[0].x) / z).clamp(
        0.0,
        (image.width - 1).toDouble(),
      );
      final sy = ((d * u + e * v + p[0].y) / z).clamp(
        0.0,
        (image.height - 1).toDouble(),
      );
      final ix = sx.floor(), iy = sy.floor(), fx = sx - ix, fy = sy - iy;
      final top = image.at(ix, iy) * (1 - fx) + image.at(ix + 1, iy) * fx;
      final bottom =
          image.at(ix, iy + 1) * (1 - fx) + image.at(ix + 1, iy + 1) * fx;
      out[y * w + x] = (top * (1 - fy) + bottom * fy)
          .round()
          .clamp(0, 255)
          .toInt();
    }
  }
  return ReceiptGray(w, h, out);
}
