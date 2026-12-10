import 'package:expense_manager/utils/receipt_batch_split.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final layout in BatchLayout.values) {
    test('${layout.name} covers source without overlap', () {
      final regions = batchLayoutRegions(layout, .3, .65);
      final expected = layout == BatchLayout.grid
          ? 4
          : layout.name.startsWith('three')
          ? 3
          : 2;
      expect(regions.length, expected);
      expect(
        regions.fold<double>(0, (total, r) => total + r.area),
        closeTo(1, 1e-9),
      );
      for (var i = 0; i < regions.length; i++) {
        final a = regions[i];
        expect(a.area, greaterThan(0));
        expect(a.left, greaterThanOrEqualTo(0));
        expect(a.top, greaterThanOrEqualTo(0));
        expect(a.right, lessThanOrEqualTo(1));
        expect(a.bottom, lessThanOrEqualTo(1));
        for (var j = 0; j < i; j++) {
          final b = regions[j];
          expect(
            a.right <= b.left ||
                b.right <= a.left ||
                a.bottom <= b.top ||
                b.bottom <= a.top,
            isTrue,
          );
        }
      }
    });
  }
  test('grid follows reading order and independent separators', () {
    final r = batchLayoutRegions(BatchLayout.grid, .4, .6);
    expect(r[0].right, .4);
    expect(r[0].bottom, .6);
    expect(r[1].left, .4);
    expect(r[2].top, .6);
    expect(r[3].left, .4);
    expect(r[3].top, .6);
  });
  test('reject invalid or crossing separators', () {
    expect(
      () => batchLayoutRegions(BatchLayout.threeColumns, .5, .4),
      throwsArgumentError,
    );
    expect(
      () => batchLayoutRegions(BatchLayout.threeRows, .4, .45),
      throwsArgumentError,
    );
    expect(
      () => batchLayoutRegions(BatchLayout.grid, .4, double.nan),
      throwsArgumentError,
    );
    expect(
      () => batchLayoutRegions(BatchLayout.grid, .9, .4),
      throwsArgumentError,
    );
  });
}
