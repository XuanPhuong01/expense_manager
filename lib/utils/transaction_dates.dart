import 'package:cloud_firestore/cloud_firestore.dart';

/// Calendar date in the device's local timezone. The server timestamp remains
/// the actual time of recording. No existing documents need to be rewritten.
DateTime transactionDay(DateTime date) =>
    DateTime(date.year, date.month, date.day);

Timestamp? transactionEffectiveTimestamp(Map<String, dynamic> data) {
  final value = data['occurredAt'];
  if (value is Timestamp) {
    return value;
  }
  final legacy = data['createdAt'];
  return legacy is Timestamp ? legacy : null;
}

DateTime? transactionEffectiveDate(Map<String, dynamic> data) =>
    transactionEffectiveTimestamp(data)?.toDate().toLocal();

bool transactionInPeriod(
  Map<String, dynamic> data,
  DateTime start,
  DateTime end,
) {
  final date = transactionEffectiveDate(data);
  return date != null && !date.isBefore(start) && date.isBefore(end);
}

Timestamp transactionDayTimestamp(DateTime date, {DateTime? now}) {
  final day = transactionDay(date);
  if (day.year < 1900 || day.isAfter(transactionDay(now ?? DateTime.now()))) {
    throw ArgumentError('Ngày ghi nhận không hợp lệ hoặc nằm trong tương lai.');
  }
  return Timestamp.fromDate(day);
}

bool transactionDateMatches(dynamic stored, DateTime? day) => day == null
    ? stored == null
    : stored is Timestamp && stored == Timestamp.fromDate(transactionDay(day));
