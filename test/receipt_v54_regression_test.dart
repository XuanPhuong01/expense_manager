import 'package:expense_manager/utils/receipt_parser.dart';
import 'package:expense_manager/utils/receipt_details.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const parser = ReceiptReviewParser();
  ReceiptReview review(String text) => parser.analyze(
    text.split('\n').map((line) => ReceiptLine(line)).toList(),
  );
  test('Unmarked quantity 9 cannot become automatic total or option', () {
    final result = review('T.Cộng 9\n225,000\n225,000');
    expect(result.suggestedAmount, isNull);
    expect(result.options.map((o) => o.amount), [225000]);
  });
  test('Small explicitly marked VND amount remains valid', () {
    expect(review('T.Cộng 500 ₫').suggestedAmount, 500);
  });
  test('Vinh Nguyen layout: quantity column and monetary column', () {
    final result = parser.analyze(const [
      ReceiptLine('SL', left: 95, top: 20, right: 115, bottom: 30),
      ReceiptLine('T.Cộng', left: 10, top: 100, right: 65, bottom: 110),
      ReceiptLine('9', left: 100, top: 100, right: 110, bottom: 110),
      ReceiptLine('225,000', left: 200, top: 100, right: 260, bottom: 110),
      ReceiptLine('TIỀN MẶT', left: 10, top: 120, right: 80, bottom: 130),
      ReceiptLine('225,000', left: 200, top: 120, right: 260, bottom: 130),
    ]);
    expect(result.suggestedAmount, 225000);
    expect(result.options.map((o) => o.amount), isNot(contains(9)));
  });
  test('Co.opmart style: matching total and signed change', () {
    final result = review(
      'Tổng tiền: 416.147\nTiền mặt: 420.000\nTiền thối lại: -3.853',
    );
    expect(result.suggestedAmount, 416147);
  });
  test('Tender and change alone are not enough', () {
    expect(
      review('Tiền mặt 420.000\nTiền thối lại -3.853').suggestedAmount,
      isNull,
    );
  });
  test('Ambiguous conflicting totals remain unresolved', () {
    expect(
      review('Tổng cộng 180.000\nTổng cộng 117.000').suggestedAmount,
      isNull,
    );
  });
  test('Negative total on separate line blocks confirmation', () {
    final result = review('Tổng thanh toán:\n-82.500\n75.000');
    expect(result.isAdjustment, isTrue);
    expect(result.options, isEmpty);
  });
  test('Large product text is not a merchant header', () {
    final result = const ReceiptDetailsParser().parse(const [
      ReceiptLine('vuong chum kg', left: 10, top: 10, right: 200, bottom: 40),
      ReceiptLine(
        'PHIẾU THANH TOÁN',
        left: 10,
        top: 60,
        right: 180,
        bottom: 72,
      ),
      ReceiptLine('Tổng cộng', left: 10, top: 200, right: 100, bottom: 212),
    ]);
    expect(result.merchant, isNull);
  });
  test('Two receipts with text-only headings are not auto-selected', () {
    final result = review(
      'PHIẾU THANH TOÁN\nTổng cộng 180.000\nPHIẾU THANH TOÁN\nTổng cộng 117.000',
    );
    expect(result.multipleReceipts, isTrue);
    expect(result.suggestedAmount, isNull);
  });
}
