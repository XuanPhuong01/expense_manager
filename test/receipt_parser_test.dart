import 'package:expense_manager/utils/receipt_parser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const parser = ReceiptParser();
  final examples = <String, int>{
    'Tổng cộng: 225.000': 225000,
    'TONG THANH TOAN 225,000': 225000,
    'Tổng tiền 225000': 225000,
    'Tổng cộng 225 000': 225000,
    'Tổng cộng 1.250.000đ': 1250000,
    'T.Cộng 500 ₫': 500,
    'Grand total VND 125,000': 125000,
    'Tổng thanh toán 125.000,00 VND': 125000,
    'Total 125,000.00 VND': 125000,
    'Tổng thanh toán\n225.000': 225000,
    'Tạm tính 250.000\nGiảm giá 25.000\nTổng cộng 225.000\nKhách đưa 500.000\nTiền thừa 275.000':
        225000,
    'Thanh toán 300.000\nTổng cộng 225.000': 225000,
    'Tổng cộng 125.000\nTổng cộng 125.000': 125000,
  };
  for (final entry in examples.entries) {
    test('Recognizes ${entry.key.replaceAll('\n', ' / ')}', () {
      expect(parser.parseText(entry.key)?.amount, entry.value);
    });
  }

  final rejected = <String>[
    'HÓA ĐƠN THANH TOÁN\n0002',
    'Khách đưa 500.000\nTiền thừa 275.000',
    'Tạm tính 250.000\nVAT 25.000',
    'Tiền mặt 500.000',
    'Tổng cộng trước thuế 125.000',
    'Tổng cộng 24/11/2026',
    'Tổng cộng 0',
    'Tổng cộng\n0002',
    'Tổng cộng -125000',
    'Tổng cộng 1.25.000',
    'Tổng cộng 125.50',
    'Tổng cộng 1000000000000',
    'Tổng cộng 125.000 225.000',
    'Tổng cộng 125.000\nTổng cộng 225.000',
    'Tổng cộng\nKhách đưa 500.000',
    '',
  ];
  for (final text in rejected) {
    test('Does not guess ${text.replaceAll('\n', ' / ')}', () {
      expect(parser.parseText(text), isNull);
    });
  }

  test('Matches value on the same row despite OCR reading order', () {
    final result = parser.suggestTotal(const [
      ReceiptLine('500.000', left: 160, top: 140, right: 240, bottom: 160),
      ReceiptLine('225.000', left: 160, top: 100, right: 240, bottom: 120),
      ReceiptLine('Tổng cộng', left: 10, top: 100, right: 130, bottom: 120),
      ReceiptLine('Khách đưa', left: 10, top: 140, right: 130, bottom: 160),
    ]);
    expect(result?.amount, 225000);
    expect(result?.source, 'sameRow');
  });

  test('Matches a value on the next visual row', () {
    final result = parser.suggestTotal(const [
      ReceiptLine('Tổng cộng', left: 10, top: 100, right: 130, bottom: 120),
      ReceiptLine('225.000', left: 160, top: 125, right: 240, bottom: 145),
    ]);
    expect(result?.amount, 225000);
    expect(result?.source, 'nextRow');
  });

  test('Does not take cash value from the next visual row', () {
    final result = parser.suggestTotal(const [
      ReceiptLine('Tổng cộng', left: 10, top: 100, right: 130, bottom: 120),
      ReceiptLine('Khách đưa', left: 10, top: 125, right: 130, bottom: 145),
      ReceiptLine('500.000', left: 160, top: 125, right: 240, bottom: 145),
    ]);
    expect(result, isNull);
  });

  test('Rejects a numeric value on the left of the label', () {
    final result = parser.suggestTotal(const [
      ReceiptLine('Tổng cộng', left: 120, top: 100, right: 240, bottom: 120),
      ReceiptLine('225.000', left: 10, top: 100, right: 100, bottom: 120),
    ]);
    expect(result, isNull);
  });

  group('OCR regression: grouped numbers and O/0 confusion', () {
    test('Corrects O in a three-digit group', () {
      expect(parser.parseText('Tổng tiền 125 O00')?.amount, 125000);
    });
    test('Accepts narrow nonbreaking space', () {
      expect(parser.parseText('Tổng tiền 125\u202F000')?.amount, 125000);
    });
    test('Accepts nonbreaking space', () {
      expect(parser.parseText('Tổng tiền 125\u00A0000')?.amount, 125000);
    });
    test('Corrects O in a separate value line with image coordinates', () {
      final result = parser.suggestTotal(const [
        ReceiptLine('Hàng hóa', left: 10, top: 60, right: 100, bottom: 80),
        ReceiptLine('Tổng tiền', left: 10, top: 100, right: 100, bottom: 120),
        ReceiptLine('125 000', left: 160, top: 60, right: 240, bottom: 80),
        ReceiptLine('125 O00', left: 160, top: 100, right: 240, bottom: 120),
      ]);
      expect(result?.amount, 125000);
    });
    test('Does not correct an arbitrary alphanumeric code', () {
      expect(parser.parseText('Tổng tiền AB125O00'), isNull);
    });
    test('Does not correct an ungrouped alphanumeric value', () {
      expect(parser.parseText('Tổng tiền 125O00'), isNull);
    });
    test('Rejects an all-letter group', () {
      expect(parser.parseText('Tổng tiền 125 OOO'), isNull);
    });
    test('Does not suggest a repaired cash or change value without total', () {
      expect(parser.parseText('Khách đưa 125 O00\nTiền thừa 25 O00'), isNull);
    });
  });

  group('V4 - selected geometry from OCR diagnostic log', () {
    test('Rounded checkout - actual geometry', () {
      final result = parser.suggestTotal(const [
        ReceiptLine(
          "Tổng tiền:",
          left: 655.0,
          top: 1702.0,
          right: 766.0,
          bottom: 1738.0,
        ),
        ReceiptLine(
          "Thanh toán:",
          left: 594.0,
          top: 1768.0,
          right: 766.0,
          bottom: 1802.0,
        ),
        ReceiptLine(
          "(Đã làm tròn)",
          left: 616.0,
          top: 1810.0,
          right: 768.0,
          bottom: 1843.0,
        ),
        ReceiptLine(
          "450,430",
          left: 950.0,
          top: 1707.0,
          right: 1043.0,
          bottom: 1736.0,
        ),
        ReceiptLine(
          "450,000",
          left: 928.0,
          top: 1769.0,
          right: 1044.0,
          bottom: 1796.0,
        ),
      ]);
      expect(result?.amount, 450000);
    });
    test('Skewed pharmacy - actual geometry', () {
      final result = parser.suggestTotal(const [
        ReceiptLine(
          "Đơn giá",
          left: 832.0,
          top: 335.0,
          right: 922.0,
          bottom: 366.0,
          slope: 0.102040816,
        ),
        ReceiptLine(
          "15.218",
          left: 887.0,
          top: 376.0,
          right: 964.0,
          bottom: 411.0,
        ),
        ReceiptLine(
          "10.112",
          left: 884.0,
          top: 419.0,
          right: 962.0,
          bottom: 450.0,
        ),
        ReceiptLine(
          "5.885",
          left: 893.0,
          top: 460.0,
          right: 959.0,
          bottom: 490.0,
        ),
        ReceiptLine(
          "Tổng tiền :",
          left: 821.0,
          top: 491.0,
          right: 950.0,
          bottom: 535.0,
          slope: 0.133333333,
        ),
        ReceiptLine(
          "Thành tiển",
          left: 1016.0,
          top: 349.0,
          right: 1149.0,
          bottom: 384.0,
          slope: 0.078014184,
        ),
        ReceiptLine(
          "304.360",
          left: 1081.0,
          top: 398.0,
          right: 1179.0,
          bottom: 427.0,
        ),
        ReceiptLine(
          "202.240",
          left: 1079.0,
          top: 441.0,
          right: 1173.0,
          bottom: 469.0,
        ),
        ReceiptLine(
          "353.100",
          left: 1075.0,
          top: 481.0,
          right: 1171.0,
          bottom: 513.0,
        ),
        ReceiptLine(
          "859.700",
          left: 1071.0,
          top: 530.0,
          right: 1167.0,
          bottom: 561.0,
        ),
      ]);
      expect(result?.amount, 859700);
    });
    test('Fuzzy total with corroborating column - actual geometry', () {
      final result = parser.suggestTotal(const [
        ReceiptLine(
          "Tống tiềe z",
          left: 383.0,
          top: 176.0,
          right: 419.0,
          bottom: 188.0,
        ),
        ReceiptLine(
          "37290",
          left: 444.0,
          top: 151.0,
          right: 471.0,
          bottom: 165.0,
        ),
        ReceiptLine(
          "sỐ tien",
          left: 504.0,
          top: 88.0,
          right: 534.0,
          bottom: 100.0,
        ),
        ReceiptLine(
          "385,200",
          left: 519.0,
          top: 103.0,
          right: 554.0,
          bottom: 115.0,
        ),
        ReceiptLine(
          "62,130",
          left: 523.0,
          top: 120.0,
          right: 553.0,
          bottom: 131.0,
        ),
        ReceiptLine(
          "34,254",
          left: 522.0,
          top: 140.0,
          right: 553.0,
          bottom: 148.0,
        ),
        ReceiptLine(
          "2,237,400",
          left: 507.0,
          top: 156.0,
          right: 553.0,
          bottom: 165.0,
        ),
        ReceiptLine(
          "2.718.984",
          left: 510.0,
          top: 170.0,
          right: 558.0,
          bottom: 183.0,
        ),
      ]);
      expect(result?.amount, 2718984);
    });
    test('Wrapped bilingual total - actual geometry', () {
      final result = parser.suggestTotal(const [
        ReceiptLine(
          "Cộng tiên hàng (Total amount):",
          left: 604.0,
          top: 816.0,
          right: 835.0,
          bottom: 834.0,
        ),
        ReceiptLine(
          "Tiền thuế GTGT (VAT amount):",
          left: 606.0,
          top: 846.0,
          right: 838.0,
          bottom: 864.0,
        ),
        ReceiptLine(
          "Tống cộng tiền thanh toán (Total",
          left: 597.0,
          top: 876.0,
          right: 838.0,
          bottom: 893.0,
        ),
        ReceiptLine(
          "payment):",
          left: 763.0,
          top: 903.0,
          right: 835.0,
          bottom: 920.0,
        ),
        ReceiptLine(
          "Thành tiền",
          left: 909.0,
          top: 627.0,
          right: 988.0,
          bottom: 643.0,
        ),
        ReceiptLine(
          "1.252.337",
          left: 987.0,
          top: 723.0,
          right: 1049.0,
          bottom: 736.0,
        ),
        ReceiptLine(
          "1.252.337",
          left: 977.0,
          top: 818.0,
          right: 1049.0,
          bottom: 830.0,
        ),
        ReceiptLine(
          "100.187",
          left: 990.0,
          top: 849.0,
          right: 1050.0,
          bottom: 861.0,
        ),
        ReceiptLine(
          "1.352.524",
          left: 977.0,
          top: 891.0,
          right: 1049.0,
          bottom: 903.0,
        ),
      ]);
      expect(result?.amount, 1352524);
    });
    test('Fuel receipt - actual geometry', () {
      final result = parser.suggestTotal(const [
        ReceiptLine(
          "Tong SL mon",
          left: 527.0,
          top: 785.0,
          right: 653.0,
          bottom: 812.0,
        ),
        ReceiptLine(
          "Thanh tien",
          left: 525.0,
          top: 818.0,
          right: 636.0,
          bottom: 838.0,
        ),
        ReceiptLine(
          "Tong thanh toán",
          left: 527.0,
          top: 864.0,
          right: 695.0,
          bottom: 893.0,
        ),
        ReceiptLine(
          "+ Tíen mat",
          left: 533.0,
          top: 899.0,
          right: 640.0,
          bottom: 920.0,
        ),
        ReceiptLine(
          "12,727.27206",
          left: 766.0,
          top: 807.0,
          right: 912.0,
          bottom: 833.0,
        ),
        ReceiptLine(
          "Tong",
          left: 853.0,
          top: 596.0,
          right: 906.0,
          bottom: 618.0,
        ),
        ReceiptLine(
          "80,000",
          left: 837.0,
          top: 669.0,
          right: 907.0,
          bottom: 689.0,
        ),
        ReceiptLine(
          "80,000",
          left: 842.0,
          top: 863.0,
          right: 916.0,
          bottom: 884.0,
        ),
        ReceiptLine(
          "80,000",
          left: 847.0,
          top: 893.0,
          right: 916.0,
          bottom: 913.0,
        ),
      ]);
      expect(result?.amount, 80000);
    });
    test('Negative adjustment - actual geometry', () {
      final result = parser.suggestTotal(const [
        ReceiptLine(
          "Cộng tiền hàng:",
          left: 393.0,
          top: 451.0,
          right: 472.0,
          bottom: 466.0,
        ),
        ReceiptLine(
          "-20,0000",
          left: 483.0,
          top: 431.0,
          right: 529.0,
          bottom: 442.0,
        ),
        ReceiptLine(
          "10% Tiền thuế GTGT:",
          left: 362.0,
          top: 474.0,
          right: 481.0,
          bottom: 486.0,
        ),
        ReceiptLine(
          "Tổng tiền thanh toán:",
          left: 393.0,
          top: 497.0,
          right: 503.0,
          bottom: 512.0,
        ),
        ReceiptLine(
          "Thành tiền",
          left: 659.0,
          top: 405.0,
          right: 719.0,
          bottom: 417.0,
        ),
        ReceiptLine(
          "-5.000.000",
          left: 685.0,
          top: 430.0,
          right: 744.0,
          bottom: 441.0,
        ),
        ReceiptLine(
          "-5.000.000",
          left: 686.0,
          top: 454.0,
          right: 740.0,
          bottom: 463.0,
        ),
        ReceiptLine(
          "-550.000|",
          left: 696.0,
          top: 472.0,
          right: 745.0,
          bottom: 487.0,
        ),
        ReceiptLine(
          "-5.500.000",
          left: 687.0,
          top: 500.0,
          right: 741.0,
          bottom: 509.0,
        ),
      ]);
      expect(result, isNull);
    });
    test('Illegible total - actual geometry', () {
      final result = parser.suggestTotal(const [
        ReceiptLine(
          "1ổng SL.",
          left: 12.0,
          top: 832.0,
          right: 106.0,
          bottom: 871.0,
        ),
        ReceiptLine(
          "Tống:",
          left: 16.0,
          top: 881.0,
          right: 141.0,
          bottom: 949.0,
        ),
        ReceiptLine("10", left: 257.0, top: 849.0, right: 286.0, bottom: 873.0),
        ReceiptLine(
          "180,0",
          left: 611.0,
          top: 611.0,
          right: 718.0,
          bottom: 644.0,
        ),
        ReceiptLine(
          "1D,10(",
          left: 625.0,
          top: 672.0,
          right: 728.0,
          bottom: 700.0,
        ),
        ReceiptLine(
          "33100",
          left: 627.0,
          top: 779.0,
          right: 728.0,
          bottom: 811.0,
        ),
        ReceiptLine(
          "407,():C",
          left: 514.0,
          top: 879.0,
          right: 710.0,
          bottom: 935.0,
        ),
      ]);
      expect(result, isNull);
    });
  });

  group('V4 - additional safety checks', () {
    test('Bilingual total and inline amount', () {
      expect(
        parser
            .parseText('Tổng cộng tiền thanh toán (Total payment): 334.000')
            ?.amount,
        334000,
      );
    });
    test('Rounded payment overrides a subtotal only with rounding context', () {
      expect(
        parser
            .parseText('Tổng tiền: 450.430\nThanh toán: 450.000\n(Đã làm tròn)')
            ?.amount,
        450000,
      );
    });
    test('Adjustment never becomes positive expense', () {
      expect(
        parser.parseText('Điều chỉnh giảm\nTổng tiền thanh toán: 82.500'),
        isNull,
      );
    });
    test('Fuzzy label alone does not authorize a suggestion', () {
      expect(parser.parseText('Tống tiềe z\n2.718.984'), isNull);
    });
    test('Recognizes amount due rather than tender', () {
      expect(
        parser
            .parseText(
              'Tổng tiền hàng: 900.000\nKhách phải trả: 935.000\nTiền khách đưa: 935.000',
            )
            ?.amount,
        935000,
      );
    });
    test('Different totals in disjoint receipt columns are ambiguous', () {
      expect(
        parser.suggestTotal(const [
          ReceiptLine('Tổng cộng', left: 10, top: 100, right: 100, bottom: 120),
          ReceiptLine('180.000', left: 160, top: 100, right: 240, bottom: 120),
          ReceiptLine(
            'Tổng cộng',
            left: 300,
            top: 150,
            right: 390,
            bottom: 170,
          ),
          ReceiptLine('117.000', left: 450, top: 150, right: 530, bottom: 170),
        ]),
        isNull,
      );
    });
  });
  group('V4.1 review choices', () {
    const reviewParser = ReceiptReviewParser();
    ReceiptReview review(String text) => reviewParser.analyze(
      text.split('\n').map((line) => ReceiptLine(line)).toList(),
    );
    test('Cafe fallback exposes 334000 without choosing it', () {
      final result = review('Tổng cộng\nVAT (100%)\n167,000\n334,000\n334,000');
      expect(result.suggestedAmount, isNull);
      expect(
        result.options.map((o) => o.amount),
        containsAll([167000, 334000]),
      );
      expect(result.options.where((o) => o.amount == 334000), hasLength(1));
    });
    test('Thương Hạnh fallback exposes total and VAT', () {
      final result = review(
        'Tổng cộng tiền thanh toán (Total payment:\n6.113.800\n489.104\n6.602.904',
      );
      expect(result.suggestedAmount, isNull);
      expect(
        result.options.map((o) => o.amount),
        containsAll([6113800, 489104, 6602904]),
      );
    });
    test('BKAV fallback keeps valid amount despite corrupted duplicates', () {
      final result = review('498:000\n498.000\n498.00e');
      expect(result.suggestedAmount, isNull);
      expect(result.options.map((o) => o.amount), [498000]);
    });
    test('Explicit adjustment blocks choices even with positive numbers', () {
      final result = review(
        'Điều chỉnh hóa đơn số 00000003: Điều chỉnh giảm số lượng\n82.500\n-82.500',
      );
      expect(result.isAdjustment, isTrue);
      expect(result.suggestedAmount, isNull);
      expect(result.options, isEmpty);
    });
    test('Negative explicit total blocks positive choices', () {
      final result = review('Tổng cộng: -82.500\n75.000');
      expect(result.isAdjustment, isTrue);
      expect(result.options, isEmpty);
    });
    test('Two disjoint receipt headings prevent automatic choice', () {
      final result = reviewParser.analyze(const [
        ReceiptLine(
          'PHIẾU THANH TOÁN',
          left: 10,
          top: 10,
          right: 160,
          bottom: 30,
        ),
        ReceiptLine(
          'PHIẾU THANH TOÁN 8',
          left: 300,
          top: 20,
          right: 460,
          bottom: 40,
        ),
        ReceiptLine('Tổng cộng', left: 10, top: 100, right: 100, bottom: 120),
        ReceiptLine('180.000', left: 160, top: 100, right: 240, bottom: 120),
        ReceiptLine('117.000', left: 450, top: 150, right: 530, bottom: 170),
      ]);
      expect(result.multipleReceipts, isTrue);
      expect(result.suggestedAmount, isNull);
      expect(
        result.options.map((o) => o.amount),
        containsAll([180000, 117000]),
      );
    });
    test('No candidate for malformed amount or long plain ID', () {
      final result = review(
        '407,():C\n0312563939\n0002\nMST: 12345678\n-82.500',
      );
      expect(result.options, isEmpty);
    });
    test('Existing automatic suggestion remains first', () {
      final result = review('Tổng cộng 225.000\n500.000');
      expect(result.suggestedAmount, 225000);
      expect(result.options.first.amount, 225000);
    });
    test('Empty OCR supports no suggestion', () {
      final result = review('');
      expect(result.suggestedAmount, isNull);
      expect(result.options, isEmpty);
    });
  });
}
