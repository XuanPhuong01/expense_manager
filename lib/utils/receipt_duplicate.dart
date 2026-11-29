import 'receipt_details.dart';

enum ReceiptDuplicateRisk { none, possible, high }

/// Uses the existing note convention; no schema migration or new write path.
/// A high risk is still only a suggestion, never proof of a duplicate.
ReceiptDuplicateRisk receiptDuplicateRisk({
  required int amount,
  required String type,
  required String? merchant,
  required DateTime? receiptDate,
  required Map<String, dynamic> existing,
  required DateTime? existingCreatedAt,
  required DateTime now,
}) {
  if (type != 'expense' ||
      existing['type'] != type ||
      existing['amount'] != amount ||
      amount <= 0) {
    return ReceiptDuplicateRisk.none;
  }
  final noteValue = existing['note'];
  final note = ReceiptDetailsParser.normalize(
    noteValue is String ? noteValue : '',
  );
  final merchantKey = ReceiptDetailsParser.normalize(merchant ?? '');
  final oldMerchant =
      RegExp(r'(?:^|\|\s*)hoa don:\s*([^|]+)')
          .firstMatch(note)
          ?.group(1)
          ?.trim() ??
      '';
  final oldDate = RegExp(
    r'(?:^|\|\s*)ngay hoa don:\s*(\d{2}/\d{2}/\d{4})(?:\s*\||\s*$)',
  ).firstMatch(note)?.group(1);
  final date = receiptDate == null ? null : formatReceiptDate(receiptDate);
  if (date != null && oldDate != null && date != oldDate) {
    return ReceiptDuplicateRisk.none;
  }
  if (merchantKey.isNotEmpty &&
      oldMerchant.isNotEmpty &&
      merchantKey != oldMerchant) {
    return ReceiptDuplicateRisk.none;
  }
  final sameMerchant = merchantKey.isNotEmpty && merchantKey == oldMerchant;
  final sameDate = date != null && date == oldDate;
  if (sameMerchant && sameDate) {
    return ReceiptDuplicateRisk.high;
  }
  final age = existingCreatedAt == null
      ? null
      : now.difference(existingCreatedAt);
  final recent =
      age != null && !age.isNegative && age <= const Duration(hours: 24);
  if (sameDate ||
      (recent &&
          (sameMerchant || merchantKey.isEmpty || oldMerchant.isEmpty))) {
    return ReceiptDuplicateRisk.possible;
  }
  return ReceiptDuplicateRisk.none;
}
