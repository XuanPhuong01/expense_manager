import 'dart:typed_data';

import 'package:expense_manager/utils/receipt_advanced_pixels.dart';
import 'package:flutter_test/flutter_test.dart';

ReceiptGray makeGray(int w, int h, int Function(int, int) value) => ReceiptGray(
  w,
  h,
  Uint8List.fromList([
    for (var y = 0; y < h; y++)
      for (var x = 0; x < w; x++) value(x, y),
  ]),
);

void main() {
  test('reject malformed dimensions', () {
    expect(() => ReceiptGray(3, 3, Uint8List(8)), throwsArgumentError);
  });
  test('gray composites transparent pixels on white', () {
    final result = ReceiptGray.fromRgba(
      2,
      1,
      Uint8List.fromList([0, 0, 0, 0, 255, 0, 0, 255]),
    );
    expect(result.pixels, [255, 76]);
  });
  test('median suppresses bright impulse', () {
    final input = makeGray(5, 5, (x, y) => x == 2 && y == 2 ? 255 : 80);
    expect(medianReceipt(input).at(2, 2), 80);
    expect(input.at(2, 2), 255);
  });
  test('median suppresses dark impulse', () {
    final input = makeGray(5, 5, (x, y) => x == 2 && y == 2 ? 0 : 200);
    expect(medianReceipt(input).at(2, 2), 200);
  });
  test('sharpen maintains uniform brightness', () {
    final input = makeGray(9, 9, (x, y) => 120);
    expect(sharpenReceipt(input).pixels, input.pixels);
  });
  test('sharpen strengthens step edge', () {
    final input = makeGray(8, 8, (x, y) => x < 4 ? 80 : 160);
    final result = sharpenReceipt(input);
    expect(result.at(3, 4), lessThan(80));
    expect(result.at(4, 4), greaterThan(160));
  });
  test('CLAHE does not invent contrast on flat tile', () {
    final input = makeGray(96, 64, (x, y) => 120);
    expect(claheReceipt(input).pixels, input.pixels);
  });
  test('all filters preserve dimensions and source bytes', () {
    final input = makeGray(71, 65, (x, y) => (x * 7 + y * 3) % 256);
    final before = Uint8List.fromList(input.pixels);
    for (final mode in ReceiptFilter.values) {
      final out = applyReceiptFilter(input, mode);
      expect(out.width, input.width);
      expect(out.height, input.height);
      expect(out.pixels.length, before.length);
      expect(input.pixels, before);
    }
  });
  test('CLAHE mapping is monotone in one tile', () {
    final input = makeGray(24, 24, (x, y) => 100 + x);
    final result = claheReceipt(input);
    for (var x = 1; x < 24; x++) {
      expect(result.at(x, 0), greaterThanOrEqualTo(result.at(x - 1, 0)));
    }
  });
  test('flat background does not propose a document', () {
    expect(detectReceiptRegions(makeGray(160, 100, (x, y) => 210)), isEmpty);
  });
  test('bright paper on dark background proposes one region', () {
    final input = makeGray(
      160,
      120,
      (x, y) => x >= 42 && x < 112 && y >= 10 && y < 110 ? 235 : 50,
    );
    final regions = detectReceiptRegions(input);
    expect(regions.length, 1);
    expect(regions.first.left, closeTo(42 / 160, .04));
    expect(regions.first.right, closeTo(112 / 160, .04));
  });
  test('two separated papers produce two ordered regions', () {
    final input = makeGray(
      160,
      120,
      (x, y) =>
          y >= 10 && y < 110 && ((x >= 12 && x < 58) || (x >= 91 && x < 145))
          ? 235
          : 50,
    );
    final regions = detectReceiptRegions(input);
    expect(regions.length, 2);
    expect(regions.first.right, lessThan(regions.last.left));
  });
  test('identity perspective keeps original dimensions and values', () {
    final input = makeGray(61, 51, (x, y) => (x + y) % 256);
    final output = rectifyReceipt(
      input,
      const ReceiptRegion(0, 0, 1, 1).corners,
    );
    expect(output.width, 61);
    expect(output.height, 51);
    expect(output.pixels, input.pixels);
  });
  test('rectangular crop samples intended corners', () {
    final input = makeGray(101, 101, (x, y) => x + y);
    final output = rectifyReceipt(
      input,
      const ReceiptRegion(.2, .2, .8, .8).corners,
    );
    expect(output.width, 61);
    expect(output.height, 61);
    expect(output.at(0, 0), 40);
    expect(output.at(60, 60), 160);
  });
  test('perspective quadrilateral maps four corners', () {
    final input = makeGray(101, 101, (x, y) => x + y);
    final result = rectifyReceipt(input, const [
      ReceiptPoint(.1, .1),
      ReceiptPoint(.8, .2),
      ReceiptPoint(.9, .9),
      ReceiptPoint(.2, .8),
    ]);
    expect(result.at(0, 0), 20);
    expect(result.at(result.width - 1, 0), 100);
    expect(result.at(result.width - 1, result.height - 1), 180);
    expect(result.at(0, result.height - 1), 100);
  });
  test('reject crossed, out-of-range and tiny quadrilaterals', () {
    final input = makeGray(101, 101, (x, y) => 100);
    expect(
      () => rectifyReceipt(input, const [
        ReceiptPoint(0, 0),
        ReceiptPoint(1, 1),
        ReceiptPoint(1, 0),
        ReceiptPoint(0, 1),
      ]),
      throwsArgumentError,
    );
    expect(
      () => rectifyReceipt(input, const ReceiptRegion(-.1, 0, 1, 1).corners),
      throwsArgumentError,
    );
    expect(
      () => rectifyReceipt(input, const ReceiptRegion(.1, .1, .2, .2).corners),
      throwsArgumentError,
    );
  });
}
