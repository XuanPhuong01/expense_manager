import 'package:flutter_test/flutter_test.dart';
import 'package:excel_community/excel_community.dart';
import 'package:expense_manager/services/report_export_service.dart';

ReportTransaction row(
  String wallet,
  String category,
  String type,
  int amount, {
  String? walletId,
  String? categoryId,
}) => ReportTransaction(
  date: DateTime(2026, 12, 4),
  walletName: wallet,
  type: type,
  category: category,
  amount: amount,
  note: '',
  walletId: walletId,
  categoryId: categoryId,
);

void main() {
  final rows = [
    row(
      'VCB',
      'Thiện Nguyện',
      'expense',
      150000,
      walletId: 'vcb',
      categoryId: 'charity',
    ),
    row(
      'VCB',
      'Mua sắm',
      'expense',
      334000,
      walletId: 'vcb',
      categoryId: 'shopping',
    ),
    row(
      'Tiền mặt',
      'tiền trợ cấp',
      'income',
      1000000,
      walletId: 'cash',
      categoryId: 'allowance',
    ),
  ];
  test('Category totals preserve income and expense separately', () {
    final groups = summarizeReport(rows, byWallet: false);
    expect(groups.length, 3);
    expect(groups.fold<int>(0, (total, g) => total + g.income), 1000000);
    expect(groups.fold<int>(0, (total, g) => total + g.expense), 484000);
    expect(groups.fold<int>(0, (total, g) => total + g.count), 3);
  });
  test(
    'Wallet totals use stable wallet IDs even when display names coincide',
    () {
      final groups = summarizeReport([
        ...rows,
        row('VCB', 'Mua sắm', 'expense', 1000, walletId: 'other'),
      ], byWallet: true);
      expect(groups.length, 3);
      expect(groups.where((g) => g.label == 'VCB').length, 2);
      expect(groups.fold<int>(0, (total, g) => total + g.expense), 485000);
    },
  );
  test('Empty report aggregation stays empty', () {
    expect(summarizeReport([], byWallet: false), isEmpty);
    expect(summarizeReport([], byWallet: true), isEmpty);
  });
  test(
    'Excel round trip keeps monetary cells numeric and includes summaries',
    () {
      final report = MonthlyExportReport(
        month: DateTime(2026, 12),
        walletLabel: 'Tất cả ví',
        rows: rows,
        totalIncome: 1000000,
        totalExpense: 484000,
      );
      final excel = Excel.decodeBytes(
        ReportExportService.buildExcel(report).encode()!,
      );
      expect(
        excel.tables.keys,
        containsAll(['Giao dich', 'Theo danh muc', 'Theo vi']),
      );
      final sheet = excel['Giao dich'];
      expect(
        sheet.cell(CellIndex.indexByString('B3')).value,
        IntCellValue(1000000),
      );
      expect(
        sheet.cell(CellIndex.indexByString('E9')).value,
        IntCellValue(-150000),
      );
      expect(
        sheet.cell(CellIndex.indexByString('D9')).value,
        TextCellValue('Thiện Nguyện'),
      );
      expect(
        excel['Theo vi'].cell(CellIndex.indexByString('D6')).value,
        IntCellValue(516000),
      );
    },
  );
}
