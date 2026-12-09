import 'dart:typed_data';

import 'package:expense_manager/utils/receipt_advanced_pixels.dart';
import 'package:expense_manager/utils/receipt_batch_split.dart';
import 'package:flutter_test/flutter_test.dart';

ReceiptGray gray(int w, int h, int Function(int, int) value) => ReceiptGray(
  w,
  h,
  Uint8List.fromList([
    for (var y = 0; y < h; y++)
      for (var x = 0; x < w; x++) value(x, y),
  ]),
);

void main() {
  test('vertical divider finds dark gap', () {
    final image = gray(100, 60, (x, y) => x >= 43 && x <= 47 ? 45 : 205);
    expect(suggestBatchDivider(image, vertical: true), closeTo(.45, .03));
  });
  test('horizontal divider finds dark gap', () {
    final image = gray(60, 100, (x, y) => y >= 57 && y <= 63 ? 40 : 200);
    expect(suggestBatchDivider(image, vertical: false), closeTo(.60, .04));
  });
  test('flat photo defaults to center', () {
    expect(
      suggestBatchDivider(gray(10, 10, (x, y) => 180), vertical: true),
      .5,
    );
  });
  test('vertical regions meet without overlap and cover full image', () {
    final regions = batchDividerRegions(.45, vertical: true);
    expect(regions.first.left, 0);
    expect(regions.first.right, regions.last.left);
    expect(regions.last.right, 1);
    expect(regions.first.area + regions.last.area, closeTo(1, 1e-9));
  });
  test('horizontal regions meet without overlap', () {
    final regions = batchDividerRegions(.6, vertical: false);
    expect(regions.first.bottom, regions.last.top);
    expect(regions.first.top, 0);
    expect(regions.last.bottom, 1);
    expect(regions.first.area + regions.last.area, closeTo(1, 1e-9));
  });
  test('reject invalid divider', () {
    for (final f in [double.nan, double.infinity, .1, .9]) {
      expect(() => batchDividerRegions(f, vertical: true), throwsArgumentError);
    }
  });
}
