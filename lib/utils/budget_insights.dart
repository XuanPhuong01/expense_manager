import '../models/category_model.dart';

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

  /// Gợi ý chi thêm mỗi ngày, bằng 0 khi hết/vượt hạn mức.
  /// Không thay đổi suggestedDaily để giữ tương thích với logic cũ.
  int? get dailyAllowance => daysRemaining > 0 ? (suggestedDaily ?? 0) : null;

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

/// Tổng hợp ngân sách, phân biệt phần còn ròng và phần vượt từng mục.
class BudgetOverview {
  const BudgetOverview._({
    required this.totalLimit,
    required this.usedWithLimit,
    required this.unbudgetedSpending,
    required this.remainingInCategories,
    required this.overage,
    required this.overCount,
    required this.atLimitCount,
  });

  final int totalLimit;
  final int usedWithLimit;
  final int unbudgetedSpending;
  final int remainingInCategories;
  final int overage;
  final int overCount;
  final int atLimitCount;
  int get netRemaining => totalLimit - usedWithLimit;

  static BudgetOverview calculate(
    Map<String, int> limits,
    Map<String, int> spending,
  ) {
    var total = 0;
    var used = 0;
    var unbudgeted = 0;
    var remaining = 0;
    var overage = 0;
    var overCount = 0;
    var atLimitCount = 0;
    for (final entry in limits.entries) {
      if (entry.value <= 0) continue;
      final spent = spending[entry.key] ?? 0;
      total += entry.value;
      used += spent;
      final delta = entry.value - spent;
      if (delta < 0) {
        overage -= delta;
        overCount++;
      } else {
        remaining += delta;
        if (delta == 0) atLimitCount++;
      }
    }
    for (final entry in spending.entries) {
      if ((limits[entry.key] ?? 0) <= 0) unbudgeted += entry.value;
    }
    return BudgetOverview._(
      totalLimit: total,
      usedWithLimit: used,
      unbudgetedSpending: unbudgeted,
      remainingInCategories: remaining,
      overage: overage,
      overCount: overCount,
      atLimitCount: atLimitCount,
    );
  }

  static String usageLabel(int spent, int limit) {
    if (spent > limit * 2) {
      final tenths = (spent / limit * 10).round();
      final value = tenths % 10 == 0
          ? '${tenths ~/ 10}'
          : '${tenths ~/ 10},${tenths % 10}';
      return 'Gấp $value lần';
    }
    // Không làm tròn 99,9% lên 100% khi chưa dùng hết.
    var tenths = (spent / limit * 1000).round();
    if (spent < limit && tenths >= 1000) {
      tenths = 999;
    }
    return tenths % 10 == 0
        ? '${tenths ~/ 10}%'
        : '${tenths ~/ 10},${tenths % 10}%';
  }
}

/// Trạng thái dùng chung cho lọc, đếm và sắp xếp danh mục.
enum BudgetStatus { over, exhausted, near, unplanned, within, unset }

class BudgetPlanning {
  static const keys = {
    'food',
    'transport',
    'shopping',
    'education',
    'health',
    'other',
  };

  static BudgetStatus status(int? limit, int spent) {
    if (limit == null || limit <= 0) {
      return spent > 0 ? BudgetStatus.unplanned : BudgetStatus.unset;
    }
    if (spent > limit) return BudgetStatus.over;
    if (spent == limit) return BudgetStatus.exhausted;
    if (spent * 5 >= limit * 4) return BudgetStatus.near;
    return BudgetStatus.within;
  }

  /// Cảnh báo chính chỉ dựa vào tỷ lệ sử dụng hạn mức thực tế.
  static bool needsLimitAttention(BudgetStatus status) =>
      status == BudgetStatus.over ||
      status == BudgetStatus.exhausted ||
      status == BudgetStatus.near;

  /// Số danh mục cần chú ý, dùng chung ở Trang chủ và Ngân sách.
  static int limitAttentionCount(
    Map<String, int> limits,
    Map<String, int> spending,
  ) => limits.entries
      .where(
        (entry) =>
            needsLimitAttention(status(entry.value, spending[entry.key] ?? 0)),
      )
      .length;

  // Giữ hành vi cũ cho các API dự báo/kiểm thử hiện có.
  static bool needsAttention(BudgetStatus status) =>
      needsLimitAttention(status) || status == BudgetStatus.unplanned;

  /// Dùng chung một quy tắc dự báo cho thẻ danh mục và bộ lọc.
  static bool projectedRisk({
    required int? limit,
    required int spent,
    required DateTime month,
    required DateTime today,
  }) {
    if (limit == null || limit <= 0 || spent < 0) return false;
    return BudgetInsights.calculate(
      limit: limit,
      spent: spent,
      month: month,
      today: today,
    ).projectedOverLimit;
  }

  /// Dự báo chỉ là cảnh báo tham khảo, không đổi trạng thái đã chi thực tế.
  static bool needsReview(BudgetStatus status, {required bool projectedRisk}) =>
      needsAttention(status) || projectedRisk;

  /// Danh mục dự báo vượt được xếp trước các mục bình thường.
  static int reviewRank(BudgetStatus status, {required bool projectedRisk}) {
    if (status == BudgetStatus.within && projectedRisk) return 4;
    return switch (status) {
      BudgetStatus.over => 0,
      BudgetStatus.exhausted => 1,
      BudgetStatus.near => 2,
      BudgetStatus.unplanned => 3,
      BudgetStatus.within => 5,
      BudgetStatus.unset => 6,
    };
  }

  /// Chỉ sao chép hạn mức hợp lệ chưa tồn tại trong tháng đích.
  static Map<String, int> missingLimits(
    Map<String, int> previous,
    Set<String> existing,
  ) => {
    for (final entry in previous.entries)
      if (CategoryCatalog.isBudgetKey(entry.key) &&
          !existing.contains(entry.key) &&
          entry.value >= 1000 &&
          entry.value <= 999999999999)
        entry.key: entry.value,
  };
}
