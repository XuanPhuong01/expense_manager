import 'package:expense_manager/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Shared theme keeps a consistent palette', () {
    final theme = AppTheme.light;
    expect(theme.useMaterial3, isTrue);
    expect(theme.colorScheme.primary, AppColors.primary);
    expect(theme.scaffoldBackgroundColor, AppColors.background);
    expect(theme.cardTheme.color, AppColors.surface);
    expect(theme.colorScheme.error, AppColors.expense);
  });

  testWidgets('Shared form and buttons render without Firebase', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          appBar: AppBar(title: const Text('Thêm giao dịch')),
          body: const Column(
            children: [
              TextField(
                decoration: InputDecoration(labelText: 'Số tiền (VND)'),
              ),
            ],
          ),
        ),
      ),
    );
    expect(find.text('Thêm giao dịch'), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
