import 'package:expense_manager/utils/receipt_details.dart';
import 'package:expense_manager/utils/receipt_parser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const parser = ReceiptReviewParser();
  ReceiptReview read(String text) => parser.analyze(
    text.split('\n').map((line) => ReceiptLine(line)).toList(),
  );
  test('Single item corroborates tender less change, no total label', () {
    final review = read(
      'HÓA ĐƠN BÁN HÀNG\nMặt hàng A 35.000\nKhách đưa 100.000\nTiền thừa 65.000',
    );
    expect(review.suggestedAmount, 35000);
  });
  test('Separate columns with geometry still support the single item', () {
    final review = parser.analyze(const [
      ReceiptLine('HÓA ĐƠN BÁN HÀNG'),
      ReceiptLine('Mặt hàng A', left: 10, top: 100, right: 95, bottom: 120),
      ReceiptLine('Khách đưa', left: 10, top: 140, right: 95, bottom: 160),
      ReceiptLine('Tiền thừa', left: 10, top: 180, right: 95, bottom: 200),
      ReceiptLine('100.000', left: 150, top: 140, right: 220, bottom: 160),
      ReceiptLine('65.000', left: 150, top: 180, right: 220, bottom: 200),
      ReceiptLine('35.000', left: 150, top: 100, right: 220, bottom: 120),
    ]);
    expect(review.suggestedAmount, 35000);
  });
  test('Tender and change without corroboration remain uncertain', () {
    expect(
      read('HÓA ĐƠN BÁN HÀNG\nKhách đưa 100.000\nTiền thừa 65.000')
          .suggestedAmount,
      isNull,
    );
  });
  test('Two items cannot be treated as a single corroborating item', () {
    expect(
      read(
        'HÓA ĐƠN BÁN HÀNG\nMặt hàng A 35.000\nMặt hàng B 10.000\nKhách đưa 100.000\nTiền thừa 65.000',
      ).suggestedAmount,
      isNull,
    );
  });
  test('Signed change with stray currency glyph: corroborated total', () {
    final review = parser.analyze(const [
      ReceiptLine('Tổng tiền:', left: 10, top: 100, right: 100, bottom: 120),
      ReceiptLine('Tiền mặt i', left: 10, top: 140, right: 100, bottom: 160),
      ReceiptLine(
        'Tiền thối lại:',
        left: 10,
        top: 180,
        right: 100,
        bottom: 200,
      ),
      ReceiptLine('420.000', left: 160, top: 140, right: 240, bottom: 160),
      ReceiptLine('-3.853 4', left: 160, top: 180, right: 240, bottom: 200),
      ReceiptLine('416.147 d', left: 160, top: 100, right: 240, bottom: 120),
    ]);
    expect(review.suggestedAmount, 416147);
  });
  test('Change glyph is not treated as an ordinary total', () {
    expect(read('Tổng tiền 3.853 4').suggestedAmount, isNull);
  });
  test('Multi-receipt guard remains active', () {
    final review = read(
      'HÓA ĐƠN BÁN HÀNG\nTổng cộng 35.000\nHÓA ĐƠN BÁN HÀNG\nTổng cộng 117.000',
    );
    expect(review.multipleReceipts, isTrue);
    expect(review.suggestedAmount, isNull);
  });
  test('Negative adjustment guard remains active', () {
    final review = read('Hóa đơn điều chỉnh giảm\nTổng tiền -82.500');
    expect(review.isAdjustment, isTrue);
    expect(review.suggestedAmount, isNull);
  });
  test('Retail contact and branch identify Co.opmart', () {
    final result = const ReceiptDetailsParser().parse(const [
      ReceiptLine('Email: chamsockhachhangcoopmart. Vn'),
      ReceiptLine('Website: wwW. Co-0pmart.Com, vn'),
      ReceiptLine('PHIEU TINH TIEN'),
      ReceiptLine('COt.opnarsOA-LONG BIEN'),
    ]);
    expect(result.merchant, 'Co.opmart Long Biên');
    expect(result.category, 'Mua sắm');
  });
  test('Stamp is not a merchant; medication context suggests health', () {
    final result = const ReceiptDetailsParser().parse(const [
      ReceiptLine('PAGLAOHANG VA', left: 0, top: 0, right: 200, bottom: 40),
      ReceiptLine('PHIẾU THANH TOÁN', left: 0, top: 80, right: 200, bottom: 90),
      ReceiptLine(
        'Allopurinol 300mg',
        left: 0,
        top: 120,
        right: 200,
        bottom: 130,
      ),
      ReceiptLine('Hộp 1', left: 0, top: 160, right: 200, bottom: 170),
      ReceiptLine(
        'Tổng cộng 72.000',
        left: 0,
        top: 200,
        right: 200,
        bottom: 210,
      ),
    ]);
    expect(result.merchant, isNull);
    expect(result.category, 'Sức khỏe');
  });
  const previous = ReceiptReview(
    suggestedAmount: 2718984,
    options: [],
    isAdjustment: false,
    multipleReceipts: false,
  );
  test('Retry preserves a corroborated prior suggestion', () {
    const next = ReceiptReview(
      suggestedAmount: null,
      options: [ReceiptReviewOption(2718984, 'Column sum', 65)],
      isAdjustment: false,
      multipleReceipts: false,
    );
    expect(
      retainReceiptSuggestion(previous: previous, next: next, amount: 2718984),
      2718984,
    );
  });
  test('Retry with conflicting evidence requires review', () {
    const next = ReceiptReview(
      suggestedAmount: null,
      options: [
        ReceiptReviewOption(2718984, 'Column sum', 65),
        ReceiptReviewOption(3000000, 'Total label', 85),
      ],
      isAdjustment: false,
      multipleReceipts: false,
    );
    expect(
      retainReceiptSuggestion(previous: previous, next: next, amount: 2718984),
      isNull,
    );
  });
  test(
    'Retry does not retain old values for multiple receipts or adjustments',
    () {
      for (final next in [
        const ReceiptReview(
          suggestedAmount: null,
          options: [ReceiptReviewOption(2718984, 'Column sum', 65)],
          isAdjustment: true,
          multipleReceipts: false,
        ),
        const ReceiptReview(
          suggestedAmount: null,
          options: [ReceiptReviewOption(2718984, 'Column sum', 65)],
          isAdjustment: false,
          multipleReceipts: true,
        ),
      ]) {
        expect(
          retainReceiptSuggestion(
            previous: previous,
            next: next,
            amount: 2718984,
          ),
          isNull,
        );
      }
    },
  );
}
