import 'dart:io';
import 'dart:ui' as ui;

import 'package:expense_manager/utils/receipt_duplicate.dart';
import 'package:expense_manager/utils/receipt_image_enhancer.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group('Receipt image preprocessing', () {
    test('flat image does not exaggerate noise', () {
      final h = List<int>.filled(256, 0)..[140] = 100;
      final tone = ReceiptTone.fromHistogram(h);
      expect(tone.gain, 1);
      expect(tone.offset, 0);
    });
    test('contrast gain is bounded', () {
      final h = List<int>.filled(256, 0)
        ..[100] = 50
        ..[120] = 50;
      expect(ReceiptTone.fromHistogram(h).gain, 2.4);
    });
    test('wide contrast stays unchanged', () {
      final h = List<int>.filled(256, 0)
        ..[0] = 50
        ..[255] = 50;
      expect(ReceiptTone.fromHistogram(h).gain, 1);
    });
    test('empty histogram safe', () {
      expect(ReceiptTone.fromHistogram(List<int>.filled(256, 0)).gain, 1);
    });
    test('invalid histogram rejected', () {
      expect(() => ReceiptTone.fromHistogram([1]), throwsArgumentError);
    });
    test('grayscale matrix has 20 coefficients and preserves alpha', () {
      final m = const ReceiptTone(1, 0).matrix;
      expect(m.length, 20);
      expect(m.sublist(15), [0, 0, 0, 1, 0]);
      expect(m.sublist(0, 5), m.sublist(5, 10));
    });
    testWidgets('enhancement creates another PNG without overwriting source', (
      tester,
    ) async {
      await tester.runAsync(() async {
        final dir = await Directory.systemTemp.createTemp(
          'receipt_quality_test_',
        );
        String? enhanced;
        try {
          final recorder = ui.PictureRecorder();
          final canvas = ui.Canvas(recorder);
          canvas.drawColor(const ui.Color(0xFFB0B0B0), ui.BlendMode.src);
          canvas.drawRect(
            const ui.Rect.fromLTWH(0, 0, 20, 10),
            ui.Paint()..color = const ui.Color(0xFF707070),
          );
          final picture = recorder.endRecording();
          final image = await picture.toImage(40, 20);
          picture.dispose();
          final data = (await image.toByteData(
            format: ui.ImageByteFormat.png,
          ))!;
          image.dispose();
          final source = File('${dir.path}/source.png');
          final original = data.buffer.asUint8List(
            data.offsetInBytes,
            data.lengthInBytes,
          );
          await source.writeAsBytes(original);
          enhanced = await enhanceReceiptImage(source.path);
          expect(enhanced, isNot(source.path));
          expect(await source.readAsBytes(), original);
          expect(await File(enhanced).length(), greaterThan(0));
        } finally {
          if (enhanced != null) await File(enhanced).delete();
          await dir.delete(recursive: true);
        }
      });
    });
  });
  group('Receipt duplicate advisory', () {
    final now = DateTime(2026, 11, 28, 10);
    final date = DateTime(2023, 10, 19);
    ReceiptDuplicateRisk risk({
      int amount = 859700,
      String type = 'expense',
      String? merchant = 'Nhà thuốc Hải Dương',
      DateTime? receiptDate,
      String note = 'Hóa đơn: NHÀ THUỐC HẢI DƯƠNG | Ngày hóa đơn: 19/10/2023',
      int oldAmount = 859700,
      String oldType = 'expense',
      int ageHours = 1,
    }) => receiptDuplicateRisk(
      amount: amount,
      type: type,
      merchant: merchant,
      receiptDate: receiptDate,
      existing: {'amount': oldAmount, 'type': oldType, 'note': note},
      existingCreatedAt: now.subtract(Duration(hours: ageHours)),
      now: now,
    );
    test(
      'same merchant amount date even across wallets and accents',
      () => expect(
        risk(receiptDate: date, merchant: 'nha thuoc hai duong'),
        ReceiptDuplicateRisk.high,
      ),
    );
    test(
      'different invoice date',
      () => expect(
        risk(receiptDate: DateTime(2023, 10, 20)),
        ReceiptDuplicateRisk.none,
      ),
    );
    test(
      'different merchant',
      () => expect(
        risk(receiptDate: date, merchant: 'Bách Hóa Xanh'),
        ReceiptDuplicateRisk.none,
      ),
    );
    test(
      'different amount',
      () =>
          expect(risk(receiptDate: date, amount: 1), ReceiptDuplicateRisk.none),
    );
    test(
      'income not considered',
      () => expect(
        risk(receiptDate: date, type: 'income'),
        ReceiptDuplicateRisk.none,
      ),
    );
    test(
      'existing income ignored',
      () => expect(
        risk(receiptDate: date, oldType: 'income'),
        ReceiptDuplicateRisk.none,
      ),
    );
    test(
      'recent matching merchant without date',
      () => expect(risk(), ReceiptDuplicateRisk.possible),
    );
    test(
      'older matching merchant without date not automatically warned',
      () => expect(risk(ageHours: 48), ReceiptDuplicateRisk.none),
    );
    test(
      'manual note recent same amount possible only',
      () => expect(risk(note: 'Mua thuốc'), ReceiptDuplicateRisk.possible),
    );
    test(
      'unknown merchant same date possible',
      () => expect(
        risk(receiptDate: date, merchant: null),
        ReceiptDuplicateRisk.possible,
      ),
    );
    test(
      'same invoice even if created long ago',
      () => expect(
        risk(receiptDate: date, ageHours: 500),
        ReceiptDuplicateRisk.high,
      ),
    );
  });
}
