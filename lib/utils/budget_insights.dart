/// Tinh goi y ngan sach tu du lieu da co, khong ghi Firestore.
/// Gia tri goi y chi mang tinh tham khao.
class BudgetInsights {
  const BudgetInsights._({
    required this.remaining,
    required this.daysRemaining,
    required this.suggestedDaily,
    required this.projectedSpending,
    required this.projectedOverLimit,
  });

  /// So tien con lai; am neu da vuot han muc.
  final int remaining;

  /// So ngay con lai trong thang hien tai (tinh ca hom nay).
  /// Bang 0 neu dang xem thang khac.
  final int daysRemaining;

  /// Muc chi tham khao/ngay cho thang hien tai, hoac null neu
  /// thang khong phu hop / khong con ngan sach.
  final int? suggestedDaily;

  /// Du bao chi tieu cuoi thang theo trung binh ngay. Chi du bao
  /// sau it nhat 5 ngay de tranh canh bao khi qua it du lieu.
  final int? projectedSpending;

  /// Canh bao neu du bao vuot muc, nhung thuc te chua vuot.
  final bool projectedOverLimit;

  static BudgetInsights calculate({
    required int limit,
    required int spent,
    required DateTime month,
    required DateTime today,
  }) {
    if (limit <= 0 || spent < 0) {
      throw ArgumentError('Han muc phai duong va so da chi khong duoc am.');
    }

    final remaining = limit - spent;
    final isCurrentMonth =
        month.year == today.year && month.month == today.month;
    final daysInMonth = DateTime(month.year, month.month + 1, 0).day;
    final daysRemaining = isCurrentMonth ? daysInMonth - today.day + 1 : 0;

    final int? suggestedDaily = isCurrentMonth && remaining > 0
        ? remaining ~/ daysRemaining
        : null;

    // Du bao la uoc tinh don gian, khong phai cam ket ket qua.
    final int? projectedSpending = isCurrentMonth && today.day >= 5
        ? (spent * daysInMonth / today.day).round()
        : null;
    final projectedOverLimit =
        projectedSpending != null && spent < limit && projectedSpending > limit;

    return BudgetInsights._(
      remaining: remaining,
      daysRemaining: daysRemaining,
      suggestedDaily: suggestedDaily,
      projectedSpending: projectedSpending,
      projectedOverLimit: projectedOverLimit,
    );
  }
}
