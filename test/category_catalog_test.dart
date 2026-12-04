import 'package:flutter_test/flutter_test.dart';
import 'package:expense_manager/models/category_model.dart';
import 'package:expense_manager/utils/budget_insights.dart';

void main() {
  const id = 'cat_ABCDEFGHIJKLMNOPQRST';
  const incomeId = 'cat_abcdefghijklmnopqrst';
  const old = ExpenseCategory(id: id, name: 'Phóng sinh', type: 'expense');
  const renamed = ExpenseCategory(
    id: id,
    name: 'Thiện nguyện',
    type: 'expense',
  );
  const archived = ExpenseCategory(
    id: id,
    name: 'Thiện nguyện',
    type: 'expense',
    archived: true,
  );
  const earning = ExpenseCategory(id: incomeId, name: 'Gia sư', type: 'income');
  test('Legacy budget keys unchanged', () {
    expect(CategoryCatalog.budgetKey('Ăn uống'), 'food');
    expect(CategoryCatalog.budgetKey('Khác'), 'other');
    expect(CategoryCatalog.transactionCategory('education'), 'Học tập');
    expect(CategoryCatalog.budgetKey('Tên cũ'), 'unmapped:Tên cũ');
    expect(CategoryCatalog.transactionCategory('unmapped:Tên cũ'), 'Tên cũ');
  });
  test('Rename keeps stable budget and transaction association', () {
    expect(const CategoryCatalog([old]).label(id), 'Phóng sinh');
    expect(const CategoryCatalog([renamed]).label(id), 'Thiện nguyện');
    expect(CategoryCatalog.budgetKey(id), id);
    final result = BudgetOverview.calculate({id: 500000}, {id: 150000});
    expect(result.netRemaining, 350000);
    expect(result.usedWithLimit, 150000);
  });
  test('Archive hides new selection but retains old labels and selection', () {
    const catalog = CategoryCatalog([archived]);
    expect(catalog.choices('expense'), isNot(contains(id)));
    expect(catalog.choices('expense', selected: id), contains(id));
    expect(catalog.label(id), 'Thiện nguyện');
  });
  test('Income and expense choices separated', () {
    const catalog = CategoryCatalog([old, earning]);
    expect(catalog.choices('expense'), contains(id));
    expect(catalog.choices('expense'), isNot(contains(incomeId)));
    expect(catalog.choices('income'), contains(incomeId));
    expect(catalog.choices('income'), isNot(contains(id)));
  });
  test('Name checks default and custom, ignores whitespace and case', () {
    const catalog = CategoryCatalog([old]);
    expect(catalog.duplicateName('  PHÓNG  SINH ', 'expense'), isTrue);
    expect(catalog.duplicateName('khác', 'expense'), isTrue);
    expect(catalog.duplicateName('Phóng sinh', 'expense', except: id), isFalse);
  });
  test('Copy supports valid custom ID but not arbitrary unknown key', () {
    expect(BudgetPlanning.missingLimits({id: 500000, 'unknown': 500000}, {}), {
      id: 500000,
    });
    expect(BudgetPlanning.missingLimits({id: 500000}, {id}), isEmpty);
  });
  test('Usage percentage precision without false 100 percent', () {
    expect(BudgetOverview.usageLabel(275000, 2000000), '13,8%');
    expect(BudgetOverview.usageLabel(416147, 1000000), '41,6%');
    expect(BudgetOverview.usageLabel(99999, 100000), '99,9%');
    expect(BudgetOverview.usageLabel(100000, 100000), '100%');
    expect(BudgetOverview.usageLabel(3000000, 1000000), 'Gấp 3 lần');
  });
}
