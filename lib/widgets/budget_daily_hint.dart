import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../utils/budget_insights.dart';
import '../utils/receipt_details.dart' show formatReceiptMoney;

/// Một cách trình bày thống nhất cho thẻ, chi tiết và xem trước ngân sách.
/// Không phụ thuộc trạng thái cảnh báo dự báo, không ghi Firestore.
class BudgetDailyHint extends StatelessWidget {
  const BudgetDailyHint({
    super.key,
    required this.insights,
    this.label = 'Gợi ý chi thêm',
  });

  final BudgetInsights insights;
  final String label;

  @override
  Widget build(BuildContext context) {
    final daily = insights.dailyAllowance;
    if (daily == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Text(
        '$label: ${formatReceiptMoney(daily)} đ/ngày',
        style: TextStyle(
          fontSize: 13,
          color: daily == 0 ? AppColors.expense : AppColors.primary,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
