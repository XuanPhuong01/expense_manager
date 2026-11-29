import 'package:expense_manager/utils/receipt_details.dart';
import 'package:expense_manager/utils/receipt_parser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const parser = ReceiptDetailsParser();
  final today = DateTime(2026, 11, 27);
  ReceiptDetails parse(String text) => parser.parse(
    text.split('\n').map((s) => ReceiptLine(s)).toList(),
    today: today,
  );

  final dates = <String, DateTime>{
    'Ngày bán: 26/10/2018 13:20': DateTime(2018, 10, 26),
    'Ngày 19 tháng 10 năm 2023': DateTime(2023, 10, 19),
    '2024-03-19': DateTime(2024, 3, 19),
    'Ngày: 07/01/2025 10:30': DateTime(2025, 1, 7),
    '19.01.2014 8:49:59 CH': DateTime(2014, 1, 19),
    'Ngày (Date) 09 tháng (month) 01 năm (year) 2024': DateTime(2024, 1, 9),
    'Ngày (day) 07 tháng (month) 01 năm (year) 2025': DateTime(2025, 1, 7),
    '2024 03 19 16 00': DateTime(2024, 3, 19),
    'Ngày 29/02/2024': DateTime(2024, 2, 29),
    'Ngày bán 07/01/2025\nNgày ký 09/01/2025': DateTime(2025, 1, 7),
    'Điều chỉnh hóa đơn ngày 01/01/2025\nNgày lập 09/01/2025': DateTime(
      2025,
      1,
      9,
    ),
  };
  for (final e in dates.entries) {
    test('Date: ${e.key}', () => expect(parse(e.key).date, e.value));
  }
  for (final text in [
    '31/02/2025',
    '29/02/2025',
    'Ngày 31/12/2026',
    'MST 0101011114',
    'Ngày ký 09/01/2025',
    'Ngày 01/01/2025\nNgày 02/01/2025',
    'Ngày bán: 23.4.04',
  ]) {
    test(
      'Reject uncertain date: $text',
      () => expect(parse(text).date, isNull),
    );
  }
  test('Positioned merchant rather than first OCR line', () {
    final result = parser.parse(const [
      ReceiptLine('Số 67/5, Tổ 5', left: 10, top: 50, right: 250, bottom: 65),
      ReceiptLine('BÁCH HÓA XANH', left: 60, top: 10, right: 210, bottom: 30),
      ReceiptLine('Tổng tiền', left: 10, top: 700, right: 110, bottom: 720),
    ], today: today);
    expect(result.merchant, 'BÁCH HÓA XANH');
    expect(result.category, 'Mua sắm');
  });
  test('Pharmacy category matches project vocabulary', () {
    final result = parse(
      'NHÀ THUỐC BỆNH VIỆN ĐK HẢI DƯƠNG\nHÓA ĐƠN THANH TOÁN',
    );
    expect(result.category, 'Sức khỏe');
    expect(result.merchant, 'NHÀ THUỐC BỆNH VIỆN ĐK HẢI DƯƠNG');
  });
  test('Document fallback not random OCR text', () {
    final result = parse('nay\nPHIẾU THU TIỀN THUỐC\nTổng tiềe z\n2.718.984');
    expect(result.category, 'Sức khỏe');
    expect(result.merchant, 'PHIẾU THU TIỀN THUỐC');
  });
  test('Unknown seller remains empty', () {
    expect(
      parse('nay\nBệnh nhân: Nguyễn A\nTổng tiền 125000').merchant,
      isNull,
    );
  });
  test('Never use buyer as merchant', () {
    expect(
      parse('Người mua: Công ty ABC\nMST 123456789\nTổng tiền').merchant,
      isNull,
    );
  });
  test(
    'Category travel',
    () => expect(parse('HÀNG XĂNG DẦU\nXăng RON 95').category, 'Di chuyển'),
  );
  test(
    'Category education',
    () => expect(parse('NHÀ SÁCH MẪU\nSách').category, 'Học tập'),
  );
  test(
    'Category food',
    () => expect(parse('LIKE CAFE\nTổng cộng').category, 'Ăn uống'),
  );
  test(
    'Utilities map to existing category',
    () => expect(parse('EVN\nTiền điện').category, 'Khác'),
  );
  test(
    'No false guess for random text',
    () => expect(parse('nay\nfrg khen').category, 'Khác'),
  );
  test('Formatting', () {
    expect(formatReceiptDate(DateTime(2025, 1, 7)), '07/01/2025');
    expect(formatReceiptMoney(2718984), '2.718.984');
  });
  test('Short date with arrival time', () {
    expect(
      parse('G.vào: 13.03.14 16:56\nG.ra: 13.03.14 16:57').date,
      DateTime(2014, 3, 13),
    );
  });
  test('Short date with labelled time', () {
    expect(parse('Ngày bán: 26/10/18 13:20').date, DateTime(2018, 10, 26));
  });
  test(
    'Unlabelled short number not a date',
    () => expect(parse('13.03.14 16:56').date, isNull),
  );
  test(
    'Short date conflict',
    () => expect(
      parse('G.vào: 13.03.14 16:56\nG.ra: 14.03.14 00:57').date,
      isNull,
    ),
  );
  test(
    'Short date future',
    () => expect(parse('Ngày bán: 13.03.29 16:56').date, isNull),
  );
  test('Short merchant name', () {
    final result = parse('Ốc Vàng\nPHIẾU THANH TOÁN\nTổng cộng 117.000');
    expect(result.merchant, 'Ốc Vàng');
    expect(result.category, 'Ăn uống');
  });
  test('Generic large header with receipt context', () {
    final result = parser.parse(const [
      ReceiptLine('MINH ANH', left: 50, top: 5, right: 180, bottom: 35),
      ReceiptLine(
        'PHIẾU THANH TOÁN',
        left: 25,
        top: 60,
        right: 190,
        bottom: 72,
      ),
      ReceiptLine('Tổng cộng', left: 10, top: 200, right: 100, bottom: 212),
    ], today: today);
    expect(result.merchant, 'MINH ANH');
  });
  test(
    'Generic header must not use amount',
    () => expect(parse('117000\nTổng cộng').merchant, isNull),
  );
  test(
    'Manual date exact format',
    () => expect(
      parseManualReceiptDate('19/10/2023', today),
      DateTime(2023, 10, 19),
    ),
  );
  test(
    'Manual date leap day',
    () => expect(
      parseManualReceiptDate('29/02/2024', today),
      DateTime(2024, 2, 29),
    ),
  );
  test(
    'Manual invalid date',
    () => expect(parseManualReceiptDate('31/02/2025', today), isNull),
  );
  test(
    'Manual future date',
    () => expect(parseManualReceiptDate('28/11/2026', today), isNull),
  );
  test(
    'Manual requires full year',
    () => expect(parseManualReceiptDate('19/10/23', today), isNull),
  );
  test('Same receipt preserves metadata', () {
    final old = ReceiptDetails(
      merchant: 'Nhà thuốc A',
      date: DateTime(2023, 10, 19),
      category: 'Sức khỏe',
    );
    final merged = mergeReceiptDetails(
      old,
      const ReceiptDetails(),
      sameReceipt: true,
    );
    expect(merged.merchant, old.merchant);
    expect(merged.date, old.date);
    expect(merged.category, old.category);
  });
  test('Separate receipts never inherit metadata', () {
    final old = ReceiptDetails(
      merchant: 'Quán A',
      date: DateTime(2023, 10, 19),
      category: 'Ăn uống',
    );
    const next = ReceiptDetails(merchant: 'Quán B');
    final merged = mergeReceiptDetails(old, next, sameReceipt: false);
    expect(merged.merchant, 'Quán B');
    expect(merged.date, isNull);
    expect(merged.category, 'Khác');
  });
  test('Same receipt fills missing metadata', () {
    final next = ReceiptDetails(
      merchant: 'Quán A',
      date: DateTime(2023, 10, 19),
      category: 'Ăn uống',
    );
    final merged = mergeReceiptDetails(
      const ReceiptDetails(),
      next,
      sameReceipt: true,
    );
    expect(merged.merchant, next.merchant);
    expect(merged.date, next.date);
    expect(merged.category, next.category);
  });
  test('Explicitly cleared metadata stays cleared', () {
    final next = ReceiptDetails(
      merchant: 'Quán A',
      date: DateTime(2023, 10, 19),
      category: 'Ăn uống',
    );
    final merged = mergeReceiptDetails(
      const ReceiptDetails(),
      next,
      sameReceipt: true,
      merchantEdited: true,
      dateEdited: true,
      categoryEdited: true,
    );
    expect(merged.merchant, isNull);
    expect(merged.date, isNull);
    expect(merged.category, 'Khác');
  });
}
