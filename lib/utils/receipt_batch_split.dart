import 'receipt_advanced_pixels.dart';

/// Suggests a straight separator from a low-brightness gap. This is only a
/// starting point for the user, not proof that there are exactly two receipts.
double suggestBatchDivider(ReceiptGray image, {required bool vertical}) {
  const samples = 100;
  final profile = List<double>.filled(samples, 0);
  for (var i = 0; i < samples; i++) {
    for (var j = 0; j < samples; j++) {
      final u = vertical ? i : j;
      final v = vertical ? j : i;
      profile[i] +=
          image.at(
            ((u + .5) * image.width / samples).floor(),
            ((v + .5) * image.height / samples).floor(),
          ) /
          samples;
    }
  }
  final minValue = profile.reduce((a, b) => a < b ? a : b);
  final maxValue = profile.reduce((a, b) => a > b ? a : b);
  if (maxValue - minValue < 12) {
    return .5;
  }
  var best = 50;
  var bestScore = double.infinity;
  for (var i = 20; i <= 80; i++) {
    final local = (profile[i - 1] + profile[i] + profile[i + 1]) / 3;
    final score = local + (i - 50).abs() * .35;
    if (score < bestScore) {
      bestScore = score;
      best = i;
    }
  }
  return best / samples;
}

/// Two non-overlapping rectangular regions. The entire source is covered;
/// the divider must be visually checked before cropping.
List<ReceiptRegion> batchDividerRegions(
  double fraction, {
  required bool vertical,
}) {
  if (!fraction.isFinite || fraction < .2 || fraction > .8) {
    throw ArgumentError('Divider must be between 20% and 80%.');
  }
  return vertical
      ? [ReceiptRegion(0, 0, fraction, 1), ReceiptRegion(fraction, 0, 1, 1)]
      : [ReceiptRegion(0, 0, 1, fraction), ReceiptRegion(0, fraction, 1, 1)];
}
