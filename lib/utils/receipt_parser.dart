/// A line of recognized text, optionally with its position in the image.
/// Independent of Flutter and ML Kit so that the parser can be unit tested.
class ReceiptLine {
  const ReceiptLine(
    this.text, {
    this.left,
    this.top,
    this.right,
    this.bottom,
    this.slope,
  });

  final String text;
  final double? left, top, right, bottom;
  // Estimated vertical change per horizontal pixel from OCR word centers.
  final double? slope;
  double get centerX => (left! + right!) / 2;

  bool get hasBounds =>
      left != null &&
      top != null &&
      right != null &&
      bottom != null &&
      right! > left! &&
      bottom! > top!;
  double get height => bottom! - top!;
  double get centerY => (top! + bottom!) / 2;
}

/// A suggestion, not a confirmed transaction or a calibrated probability.
class ReceiptTotal {
  const ReceiptTotal({
    required this.amount,
    required this.label,
    required this.score,
    required this.source,
  });

  final int amount;
  final String label;
  final int score;
  final String source;
}

class ReceiptParser {
  const ReceiptParser();

  static const maxAmount = 999999999999;
  static final _accentGroups = <String, String>{
    'a': 'àáảãạăằắẳẵặâầấẩẫậ',
    'e': 'èéẻẽẹêềếểễệ',
    'i': 'ìíỉĩị',
    'o': 'òóỏõọôồốổỗộơờớởỡợ',
    'u': 'ùúủũụưừứửữự',
    'y': 'ỳýỷỹỵ',
    'd': 'đ',
  };

  static String _normalize(String value) {
    var text = value.toLowerCase();
    for (final entry in _accentGroups.entries) {
      text = text.replaceAll(RegExp('[${entry.value}]'), entry.key);
    }
    return text
        .replaceAll(RegExp(r'[\u0300-\u036f]'), '')
        .replaceAll(RegExp(r'[\s\u00A0\u2007\u202F]+'), ' ')
        .trim();
  }

  // Ordered from most specific to least specific. Match only at line start.
  static final _strong = RegExp(
    r'^(?:tong cong tien thanh toan|tong tien phai thanh toan|tong so tien thanh toan|tong tien thanh toan|tong thanh toan|'
    r'tong cong thanh toan|tong cong|tong tien phai tra|tong tien|'
    r'tong so tien|so tien phai tra|so tien thanh toan|khach phai tra|phai tra|thuc tra|tong t\.? toan|'
    r'grand total|amount due|total amount|total payment|total of payment|total payable|t\s*\.\s*cong)'
    r'(?=$|\s|[:=])',
  );
  static final _weak = RegExp(r'^(?:thanh toan|total|tong)(?=$|\s|[:=])');
  static final _excluded = RegExp(
    r'\b(?:hoa don|tam tinh|subtotal|sub total|giam gia|chiet khau|'
    r'tien thua|tien tra lai|khach dua|khach tra|tien khach|tien mat|'
    r'don gia|so luong|truoc thue|chua thue|vat|thue|discount|change|'
    r'cash|tax|da thanh toan|da tra|ma giao dich|so hd|mst)\b',
  );
  static final _plain = RegExp(r'^\d{1,12}$');
  static final _grouped = RegExp(r'^\d{1,3}([., ])\d{3}(?:\1\d{3})*$');
  // OCR sometimes reads zero as the letter O in a grouped amount.
  // Require a numeric first group and groups of exactly three characters.
  static final _ocrGrouped = RegExp(
    r'^\d{1,3}([., ])(?=[0-9o]{0,2}\d)[0-9o]{3}(?:\1(?=[0-9o]{0,2}\d)[0-9o]{3})*$',
  );
  static final _prefixCurrency = RegExp(r'^(?:vnd|dong|d|₫)\s*');
  static final _suffixCurrency = RegExp(r'\s*(?:vnd|dong|d|₫)$');
  static final _decimalZero = RegExp(r'^(.+)([.,])00$');

  /// Accept only a complete monetary value, not a number embedded in an ID.
  static int? _money(String raw) {
    var value = _normalize(raw)
        .replaceFirst(_prefixCurrency, '')
        .replaceFirst(_suffixCurrency, '')
        .trim();
    // Correct only a complete grouped monetary token in a total candidate.
    // Never replace O in arbitrary text, IDs, or ungrouped alphanumerics.
    if (value.contains('o') && _ocrGrouped.hasMatch(value)) {
      value = value.replaceAll('o', '0');
    }
    if (!_plain.hasMatch(value) && !_grouped.hasMatch(value)) {
      final decimal = _decimalZero.firstMatch(value);
      if (decimal == null) return null;
      final base = decimal.group(1)!;
      final grouping = _grouped.firstMatch(base);
      if (!_plain.hasMatch(base) &&
          (grouping == null || grouping.group(1) == decimal.group(2))) {
        return null;
      }
      value = base;
    }
    final digits = value.replaceAll(RegExp(r'[., ]'), '');
    // Padded receipt IDs such as 0002 are not monetary suggestions.
    if (digits.length > 1 && digits.startsWith('0')) return null;
    final amount = int.tryParse(digits);
    if (amount == null || amount <= 0 || amount > maxAmount) return null;
    return amount;
  }

  // Small unmarked integers are commonly quantities, not monetary totals.
  // They remain valid for manual input and for explicitly currency-marked totals.
  static bool _autoMoney(String raw, int amount) =>
      amount >= 1000 || _hasCurrency(raw);

  static bool _quantityColumn(ReceiptLine value, List<ReceiptLine> lines) {
    if (!value.hasBounds) return false;
    return lines.any(
      (header) =>
          header.hasBounds &&
          header.centerY < value.centerY &&
          RegExp(r'^(?:sl|s\.?l\.?|so luong|qty|quantity)(?:\s*[:.]?)$')
              .hasMatch(_normalize(header.text)) &&
          (header.centerX - value.centerX).abs() <=
              (header.right! - header.left!) / 2 + value.height * .5,
    );
  }

  static bool _usesOcrCorrection(String raw) {
    final value = _normalize(raw)
        .replaceFirst(_prefixCurrency, '')
        .replaceFirst(_suffixCurrency, '')
        .trim();
    return value.contains('o') && _ocrGrouped.hasMatch(value);
  }

  static bool _hasCurrency(String text) {
    final value = _normalize(text);
    return _prefixCurrency.hasMatch(value) || _suffixCurrency.hasMatch(value);
  }

  static bool _sameRow(ReceiptLine a, ReceiptLine b) {
    if (!a.hasBounds || !b.hasBounds) return false;
    final height = a.height > b.height ? a.height : b.height;
    final slope = a.slope ?? 0;
    final predictedY = a.centerY + slope * (b.centerX - a.centerX);
    return (predictedY - b.centerY).abs() <= height * 0.6;
  }

  /// Convenience method for text fixtures without image coordinates.
  ReceiptTotal? parseText(String text) => suggestTotal(
    text
        .split(RegExp(r'\r?\n'))
        .where((line) => line.trim().isNotEmpty)
        .map((line) => ReceiptLine(line))
        .toList(),
  );

  // Remove only known bilingual annotations, not arbitrary words or numbers.
  static final _translation = RegExp(
    r'\s*\((?:grand total|total payment|total of payment|total amount|amount due|total payable)\)',
  );

  static bool _fuzzyTotal(String text) {
    // A single substitution in "tien", with at most one stray letter.
    // This low-confidence path must also pass independent arithmetic checks.
    final match = RegExp(r'^tong ([a-z]{4})(?: [a-z])?\s*:?$').firstMatch(text);
    if (match == null) return false;
    final word = match.group(1)!;
    var differences = 0;
    for (var i = 0; i < 4; i++) {
      if (word[i] != 'tien'[i]) differences++;
    }
    return differences == 1;
  }

  static bool _sameColumn(ReceiptLine a, ReceiptLine b) =>
      a.hasBounds &&
      b.hasBounds &&
      (a.right! - b.right!).abs() <= a.height * 1.5;

  static bool _columnSumSupports(
    ReceiptLine value,
    List<ReceiptLine> lines,
    int amount,
  ) {
    if (!value.hasBounds) return false;
    final previous =
        lines
            .where(
              (line) =>
                  _sameColumn(value, line) &&
                  line.centerY < value.centerY &&
                  _money(line.text) != null,
            )
            .toList()
          ..sort((a, b) => b.centerY.compareTo(a.centerY));
    var sum = 0;
    var count = 0;
    var last = value;
    for (final line in previous) {
      // Do not bridge distant rows or count overlapping OCR duplicates.
      if (last.centerY - line.centerY > value.height * 3.5) break;
      if (last.centerY - line.centerY < value.height * 0.35) continue;
      sum += _money(line.text)!;
      count++;
      if (sum == amount && count >= 2) return true;
      if (sum >= amount) break;
      last = line;
    }
    return false;
  }

  static List<ReceiptLine> _joinTranslations(List<ReceiptLine> input) {
    final result = <ReceiptLine>[];
    for (final line in input) {
      final text = _normalize(line.text);
      if (line.hasBounds && text.endsWith('(total')) {
        final matches = input
            .where(
              (other) =>
                  other.hasBounds &&
                  RegExp(r'^(?:payment|of payment|amount)\)\s*:?$')
                      .hasMatch(_normalize(other.text)) &&
                  other.centerY > line.centerY &&
                  other.top! - line.bottom! <= line.height * 1.2 &&
                  other.left! >= line.left! - line.height &&
                  other.right! <= line.right! + line.height,
            )
            .toList();
        if (matches.length == 1) {
          final next = matches.single;
          result.add(
            ReceiptLine(
              '${line.text} ${next.text}',
              left: line.left,
              top: line.top,
              right: line.right! > next.right! ? line.right : next.right,
              bottom: next.bottom,
              slope: 0,
            ),
          );
          continue;
        }
      }
      result.add(line);
    }
    return result;
  }

  static bool _roundedPayment(
    ReceiptLine label,
    List<ReceiptLine> lines,
    int index,
  ) {
    for (var i = 0; i < lines.length; i++) {
      final note = lines[i];
      if (!_normalize(note.text).contains('lam tron')) continue;
      if (label.hasBounds && note.hasBounds) {
        if (note.centerY >= label.centerY &&
            note.centerY - label.centerY <= label.height * 3 &&
            note.left! <= label.right! &&
            note.right! >= label.left!) {
          return true;
        }
      } else if (!label.hasBounds &&
          !note.hasBounds &&
          i > index &&
          i <= index + 2) {
        return true;
      }
    }
    return false;
  }

  // Reconcile tender/change only when a total label and a matching printed
  // total are present. No inference from the largest number alone.
  static ReceiptTotal? _cashVerifiedTotal(List<ReceiptLine> lines) {
    final totalLabel = RegExp(
      r'^(?:tong cong tien thanh toan|tong tien phai thanh toan|tong tien thanh toan|tong thanh toan|tong cong|tong tien|t\s*\.\s*cong|tong t\.? toan|khach phai tra)(?=$|\s|[:=])',
    );
    final tender = RegExp(
      r'^(?:tien khach (?:dua|tra)|khach (?:dua|tra)|tien dua)(?=$|\s|[:=])',
    );
    final cash = RegExp(r'^tien mat(?=$|\s|[:=])');
    final change = RegExp(
      r'^(?:tien thua|tien tra lai|tra lai|tien thoi lai)(?=$|\s|[:=])',
    );
    Set<int> valuesFor(RegExp pattern, {bool isChange = false}) {
      final found = <int>{};
      int? parse(String raw) {
        var text = _normalize(raw);
        if (isChange) {
          text = text.replaceFirst(RegExp(r'^[-−]\s*'), '');
          // A currency glyph can be misread as a trailing 4. Accept this
          // only for a change value; reconciliation still requires evidence.
          final glyph = RegExp(r'^(\d{1,3}(?:[.,]\d{3})+)\s+4$')
              .firstMatch(text);
          if (glyph != null) text = glyph.group(1)!;
          if (RegExp(r'^0(?:[.,]00)?(?:\s*(?:d|dong|vnd|₫))?$')
              .hasMatch(text)) {
            return 0;
          }
        }
        final amount = _money(text);
        if (amount == null || (!isChange && !_autoMoney(text, amount))) {
          return null;
        }
        return amount;
      }

      for (var i = 0; i < lines.length; i++) {
        final label = lines[i];
        final text = _normalize(label.text).replaceAll(_translation, '').trim();
        final match = pattern.firstMatch(text);
        if (match == null) continue;
        if (pattern == totalLabel && _excluded.hasMatch(text)) continue;
        var tail = text
            .substring(match.end)
            .replaceFirst(RegExp(r'^\s*[:=]\s*'), '')
            .trim();
        // OCR may read the colon after the cash label as i/l. Only
        // recover it with geometry; never parse the stray letter as money.
        if (pattern == cash &&
            label.hasBounds &&
            RegExp(r'^[il]$').hasMatch(tail)) {
          tail = '';
        }
        if (tail.isNotEmpty) {
          final value = parse(tail);
          if (value != null) found.add(value);
          continue;
        }
        if (!label.hasBounds) {
          if (i + 1 < lines.length && !lines[i + 1].hasBounds) {
            final value = parse(lines[i + 1].text);
            if (value != null) found.add(value);
          }
          continue;
        }
        final row = lines
            .where(
              (v) =>
                  v.hasBounds &&
                  v.left! >= label.right! - label.height * .2 &&
                  _sameRow(label, v) &&
                  !_quantityColumn(v, lines) &&
                  parse(v.text) != null,
            )
            .toList();
        // Don't assume which amount is correct if a row has several values.
        if (row.length == 1) found.add(parse(row.single.text)!);
      }
      return found;
    }

    final totals = valuesFor(totalLabel);
    if (totals.length > 1) return null;
    final explicitTender = valuesFor(tender);
    final tenders = explicitTender.isEmpty ? valuesFor(cash) : explicitTender;
    final changes = valuesFor(change, isChange: true);
    if (tenders.length != 1 || changes.length != 1) return null;
    final amount = tenders.single - changes.single;
    if (amount <= 0) return null;
    if (!totals.contains(amount)) {
      if (totals.isNotEmpty) return null;
      final hasTotalLabel = lines.any((line) {
        final text = _normalize(line.text);
        return totalLabel.hasMatch(text) && !_excluded.hasMatch(text);
      });
      final printed = lines
          .where(
            (line) =>
                _money(line.text) == amount && !_quantityColumn(line, lines),
          )
          .toList();
      if (!hasTotalLabel) {
        // Receipts without a total label: require an explicit tender, a
        // receipt heading and an independently labeled single item amount.
        // A tender/change pair alone is intentionally insufficient.
        final heading = lines.any(
          (line) => RegExp(
            r'^(?:hoa don ban hang|hoa don thanh toan|phieu thanh toan|phieu tinh tien)(?:\s|:|$)',
          ).hasMatch(_normalize(line.text)),
        );
        final item = RegExp(
          r'^(?:mat hang|hang hoa|san pham)\s+[a-z0-9][a-z0-9 ]{0,30}?\s*[:=]?\s+(\d{1,3}(?:[., ]\d{3})+|\d{4,8})(?:\s*(?:d|dong|vnd|₫))?$',
        );
        final items = <int>[];
        var itemLabels = 0;
        for (final line in lines) {
          final text = _normalize(line.text);
          if (RegExp(r'^(?:mat hang|hang hoa|san pham)\s+').hasMatch(text)) {
            itemLabels++;
          }
          final match = item.firstMatch(text);
          if (match != null) {
            final value = _money(match.group(1)!);
            if (value != null) items.add(value);
          } else if (line.hasBounds &&
              RegExp(
                r'^(?:mat hang|hang hoa|san pham)\s+[a-z0-9][a-z0-9 ]{0,30}$',
              ).hasMatch(text)) {
            final row = printed
                .where(
                  (value) =>
                      value.hasBounds &&
                      value.left! >= line.right! &&
                      _sameRow(line, value),
                )
                .toList();
            if (row.length == 1) items.add(amount);
          }
        }
        if (!heading ||
            explicitTender.length != 1 ||
            itemLabels != 1 ||
            items.length != 1 ||
            items.single != amount ||
            lines.any(
              (line) => RegExp(
                r'\b(?:giam gia|chiet khau|vat|thue|phu phi|tra gop|chuyen khoan)\b',
              ).hasMatch(_normalize(line.text)),
            )) {
          return null;
        }
      } else {
        // Preserve the previous requirement for a repeated printed total
        // when there is no reliable same-row total.
        if (printed.length < 2) return null;
        if (printed.every((line) => line.hasBounds) &&
            !printed
                .skip(1)
                .any(
                  (line) =>
                      (line.centerY - printed.first.centerY).abs() >
                          line.height * .5 ||
                      (line.centerX - printed.first.centerX).abs() >
                          line.height,
                )) {
          return null;
        }
      }
    }
    return ReceiptTotal(
      amount: amount,
      label: 'Tổng thanh toán',
      score: 108,
      source: 'cashReconciliation',
    );
  }

  // A cash amount is not automatically a total. It may corroborate a
  // printed total immediately above it, in the same monetary column.
  static ReceiptTotal? _cashCorroboration(List<ReceiptLine> lines) {
    final totalPattern = RegExp(
      r'^(?:t\s*\.\s*cong|tong cong|tong tien|tong thanh toan)(?=$|\s|[:=])',
    );
    final cashPattern = RegExp(r'^(?:tien mat|cash)(?=$|\s|[:=])');
    final candidates = <int>{};
    for (final total in lines) {
      if (!total.hasBounds ||
          !totalPattern.hasMatch(_normalize(total.text)) ||
          _excluded.hasMatch(_normalize(total.text))) {
        continue;
      }
      for (final cash in lines) {
        if (!cash.hasBounds ||
            !cashPattern.hasMatch(_normalize(cash.text)) ||
            cash.centerY <= total.centerY ||
            cash.centerY - total.centerY > total.height * 4 ||
            (cash.left! - total.left!).abs() > total.height * 3) {
          continue;
        }
        for (final value in lines) {
          final amount = _money(value.text);
          if (!value.hasBounds ||
              amount == null ||
              !_autoMoney(value.text, amount) ||
              value.left! < total.right! - total.height * .2 ||
              !_sameRow(total, value) ||
              _quantityColumn(value, lines)) {
            continue;
          }
          final match = lines.any(
            (v) =>
                v.hasBounds &&
                v != value &&
                v.left! >= cash.right! - cash.height * .2 &&
                _sameRow(cash, v) &&
                _sameColumn(value, v) &&
                _money(v.text) == amount &&
                !_quantityColumn(v, lines),
          );
          if (match) candidates.add(amount);
        }
      }
    }
    if (candidates.length != 1) return null;
    return ReceiptTotal(
      amount: candidates.single,
      label: 'Tổng cộng / Tiền mặt',
      score: 105,
      source: 'cashCorroboration',
    );
  }

  /// Scores are heuristic priorities, not confidence percentages.
  /// Refuse conflicting top candidates and never convert negative totals.
  ReceiptTotal? suggestTotal(List<ReceiptLine> input) {
    final lines = _joinTranslations(input);
    // An adjustment document is not evidence of a new expense.
    if (lines.any(
      (line) => RegExp(r'\bdieu chinh giam\b').hasMatch(_normalize(line.text)),
    )) {
      return null;
    }
    final candidates = <ReceiptTotal>[];
    final anchors = <ReceiptLine>[];
    final values = <ReceiptLine?>[];
    for (var i = 0; i < lines.length; i++) {
      final label = lines[i];
      final text = _normalize(label.text).replaceAll(_translation, '').trim();
      if (_excluded.hasMatch(text)) continue;
      final strong = _strong.firstMatch(text);
      final match = strong ?? _weak.firstMatch(text);
      final fuzzy = strong == null && _fuzzyTotal(text);
      if (match == null && !fuzzy) continue;
      final rounded =
          RegExp(r'^thanh toan(?=$|\s|[:=])').hasMatch(text) &&
          _roundedPayment(label, lines, i);
      final explicit = RegExp(
        r'^(?:tong cong tien thanh toan|tong tien phai thanh toan|tong so tien thanh toan|tong tien thanh toan|tong thanh toan|tong cong thanh toan|khach phai tra|thuc tra|amount due|total payment|total of payment)(?=$|\s|[:=])',
      ).hasMatch(text);
      final priority = rounded
          ? 110
          : explicit
          ? 85
          : fuzzy
          ? 50
          : strong != null
          ? 60
          : 30;

      void add(String raw, int relation, String source, [ReceiptLine? value]) {
        final amount = _money(raw);
        if (amount == null || !_autoMoney(raw, amount)) return;
        if (value != null && _quantityColumn(value, lines)) return;
        final checked =
            value != null && _columnSumSupports(value, lines, amount);
        if (fuzzy && !checked) return;
        candidates.add(
          ReceiptTotal(
            amount: amount,
            label: label.text,
            score:
                priority +
                relation +
                (_hasCurrency(raw) ? 5 : 0) -
                (_usesOcrCorrection(raw) ? 5 : 0) +
                (checked ? 12 : 0),
            source: source,
          ),
        );
        anchors.add(label);
        values.add(value);
      }

      final tail = fuzzy
          ? ''
          : text
                .substring(match!.end)
                .replaceFirst(RegExp(r'^\s*[:=]\s*'), '')
                .trim();
      if (tail.isNotEmpty) {
        add(tail, 30, 'inline');
        final inlineAmount = _money(tail);
        // OCR can group a label and the quantity in one line. Still look
        // to its right for the separate money column.
        if (!label.hasBounds ||
            inlineAmount == null ||
            _autoMoney(tail, inlineAmount)) {
          continue;
        }
      }

      if (label.hasBounds) {
        for (var j = 0; j < lines.length; j++) {
          if (i == j) continue;
          final value = lines[j];
          if (!_sameRow(label, value)) continue;
          if (value.left! < label.right! - label.height * 0.2) continue;
          final conflictingRow = lines.asMap().entries.any(
            (entry) =>
                entry.key != i &&
                entry.key != j &&
                entry.value.hasBounds &&
                entry.value.left! < value.left! &&
                _sameRow(entry.value, value) &&
                _excluded.hasMatch(_normalize(entry.value.text)),
          );
          if (!conflictingRow) add(value.text, 25, 'sameRow', value);
        }
        final below =
            lines
                .where(
                  (line) =>
                      line.hasBounds &&
                      line.centerY > label.centerY &&
                      !_sameRow(label, line) &&
                      line.top! - label.bottom! <= label.height * 1.5,
                )
                .toList()
              ..sort((a, b) => a.centerY.compareTo(b.centerY));
        if (below.isNotEmpty) {
          final first = below.first;
          final row = below.where((line) => _sameRow(first, line)).toList();
          if (row.length == 1 && first.left! >= label.left!) {
            add(first.text, 10, 'nextRow', first);
          }
        }
      } else if (i + 1 < lines.length && !lines[i + 1].hasBounds) {
        add(lines[i + 1].text, 10, 'nextRow');
      }
    }
    // Side-by-side independent totals: refuse to choose one receipt arbitrarily.
    for (var i = 0; i < candidates.length; i++) {
      for (var j = i + 1; j < candidates.length; j++) {
        final a = anchors[i], b = anchors[j];
        final av = values[i], bv = values[j];
        if (candidates[i].amount == candidates[j].amount ||
            !a.hasBounds ||
            !b.hasBounds ||
            candidates[i].score < 80 ||
            candidates[j].score < 80) {
          continue;
        }
        final aRight = av?.right ?? a.right!;
        final bRight = bv?.right ?? b.right!;
        if (aRight < b.left! || bRight < a.left!) return null;
      }
    }
    candidates.sort((a, b) => b.score.compareTo(a.score));
    final supported = _cashVerifiedTotal(lines) ?? _cashCorroboration(lines);
    if (supported != null) {
      if (candidates.isEmpty) return supported;
      final leading = candidates.first;
      // A verified rounded/final payment takes precedence. A contradictory
      // strong total is left for review rather than silently overwritten.
      if (leading.amount == supported.amount) return leading;
      if (leading.score >= 110) return leading;
      if (!candidates.any(
        (c) => c.amount != supported.amount && c.score >= 85,
      )) {
        return supported;
      }
      return null;
    }
    if (candidates.isEmpty) return null;
    final best = candidates.first;
    if (candidates.any(
      (c) => c.score == best.score && c.amount != best.amount,
    )) {
      return null;
    }
    return best;
  }
}

/// An amount visible in OCR, not a verified total.
class ReceiptReviewOption {
  const ReceiptReviewOption(this.amount, this.reason, this.priority);
  final int amount;
  final String reason;
  final int priority;
}

class ReceiptReview {
  const ReceiptReview({
    required this.suggestedAmount,
    required this.options,
    required this.isAdjustment,
    required this.multipleReceipts,
  });
  final int? suggestedAmount;
  final List<ReceiptReviewOption> options;
  final bool isAdjustment;
  final bool multipleReceipts;
}

/// Conservative review layer. It never promotes a fallback candidate into
/// an automatic suggestion. Keep money/ID parsing and display separate.
class ReceiptReviewParser {
  const ReceiptReviewParser();

  ReceiptReview analyze(List<ReceiptLine> lines) {
    final normalized = ReceiptParser._normalize(
      lines.map((l) => l.text).join(' '),
    );
    final adjustmentByText = RegExp(
      r'\bdieu chinh(?: hoa don[^.!?]{0,120})? giam\b|\b(?:so tien (?:viet )?bang chu|amount in words)[^.!?]{0,45}:?\s+giam\b|\b(?:adjusted down|dieu chinh giam)\b',
    ).hasMatch(normalized);
    final negativeTotal = lines.any((line) {
      final text = ReceiptParser._normalize(line.text)
          .replaceAll(ReceiptParser._translation, '')
          .trim();
      if (ReceiptParser._excluded.hasMatch(text)) return false;
      final match =
          ReceiptParser._strong.firstMatch(text) ??
          ReceiptParser._weak.firstMatch(text);
      if (match == null) return false;
      final tail = text
          .substring(match.end)
          .replaceFirst(RegExp(r'^\s*[:=]\s*'), '')
          .trim();
      if (tail.startsWith('-') || tail.startsWith('−')) {
        return ReceiptParser._money(tail.substring(1).trim()) != null;
      }
      if (tail.isNotEmpty) return false;
      if (!line.hasBounds) {
        final index = lines.indexOf(line);
        if (index + 1 >= lines.length || lines[index + 1].hasBounds) {
          return false;
        }
        final raw = lines[index + 1].text.trim();
        return (raw.startsWith('-') || raw.startsWith('−')) &&
            ReceiptParser._money(raw.substring(1).trim()) != null;
      }
      return lines.any((value) {
        if (!value.hasBounds ||
            value.left! < line.right! ||
            !ReceiptParser._sameRow(line, value)) {
          return false;
        }
        final raw = value.text.trim();
        return (raw.startsWith('-') || raw.startsWith('−')) &&
            ReceiptParser._money(raw.substring(1).trim()) != null;
      });
    });
    final adjustment = adjustmentByText || negativeTotal;
    final headings = lines
        .where(
          (l) =>
              l.hasBounds &&
              RegExp(
                r'^(?:phieu thanh toan|hoa don thanh toan|hoa don ban hang)(?:\s|:|$)',
              ).hasMatch(ReceiptParser._normalize(l.text)),
        )
        .toList();
    var multiple = false;
    final unpositionedHeadings = lines
        .where(
          (l) =>
              !l.hasBounds &&
              RegExp(
                r'^(?:phieu thanh toan|hoa don thanh toan|hoa don ban hang)(?:\s|:|$)',
              ).hasMatch(ReceiptParser._normalize(l.text)),
        )
        .length;
    if (unpositionedHeadings > 1) multiple = true;
    for (var i = 0; i < headings.length; i++) {
      for (var j = i + 1; j < headings.length; j++) {
        final a = headings[i];
        final b = headings[j];
        if (a.right! + a.height < b.left! || b.right! + b.height < a.left!) {
          multiple = true;
        }
      }
    }
    if (adjustment) {
      return ReceiptReview(
        suggestedAmount: null,
        options: const [],
        isAdjustment: true,
        multipleReceipts: multiple,
      );
    }
    final auto = multiple ? null : const ReceiptParser().suggestTotal(lines);
    final options = <int, ReceiptReviewOption>{};
    void add(int amount, String reason, int priority) {
      final old = options[amount];
      if (old == null || priority > old.priority) {
        options[amount] = ReceiptReviewOption(amount, reason, priority);
      }
    }

    if (auto != null) {
      add(
        auto.amount,
        auto.source == 'cashReconciliation'
            ? 'Đối chiếu tiền khách đưa và tiền thừa'
            : 'Gợi ý từ bộ phân tích tổng tiền',
        1000,
      );
    }
    final anchorPattern = RegExp(
      r'^(?:tong cong tien thanh toan|tong tien phai thanh toan|tong tien thanh toan|tong thanh toan|tong cong|tong tien|khach phai tra|thuc tra|thanh toan|tong t\.? toan|t\s*\.\s*cong|grand total|total payment|total of payment|amount due)(?=$|\s|[:=])',
    );
    final anchors = lines.where((l) {
      final text = ReceiptParser._normalize(l.text);
      return anchorPattern.hasMatch(text) &&
          !ReceiptParser._excluded.hasMatch(text);
    }).toList();
    for (final anchor in anchors) {
      final text = ReceiptParser._normalize(anchor.text)
          .replaceAll(ReceiptParser._translation, '')
          .trim();
      final match = anchorPattern.firstMatch(text);
      if (match == null) continue;
      final raw = text
          .substring(match.end)
          .replaceFirst(RegExp(r'^\s*[:=]\s*'), '')
          .trim();
      final amount = ReceiptParser._money(raw);
      if (amount != null && ReceiptParser._autoMoney(raw, amount)) {
        add(amount, 'Đọc được cạnh nhãn tổng tiền', 100);
      }
    }
    for (final line in lines) {
      final text = ReceiptParser._normalize(line.text);
      final amount = ReceiptParser._money(text);
      if (amount == null || ReceiptParser._quantityColumn(line, lines)) {
        continue;
      }
      final stripped = text
          .replaceFirst(ReceiptParser._prefixCurrency, '')
          .replaceFirst(ReceiptParser._suffixCurrency, '')
          .trim();
      // A standalone ungrouped number can be a code or quantity. Only show
      // 4–8 digit plain values; grouped values or currency-marked values can
      // be smaller/larger. Never extract numeric substrings from IDs.
      final grouped =
          ReceiptParser._grouped.hasMatch(stripped) ||
          ReceiptParser._ocrGrouped.hasMatch(stripped) ||
          ReceiptParser._decimalZero.hasMatch(stripped);
      final currency = ReceiptParser._hasCurrency(text);
      final plain = RegExp(r'^\d{4,8}$').hasMatch(stripped);
      if (!grouped && !currency && !plain) continue;
      if (!ReceiptParser._autoMoney(text, amount)) continue;
      var score = grouped || currency ? 20 : 5;
      var reason = 'Số đọc được từ ảnh, cần đối chiếu';
      for (final anchor in anchors) {
        if (!line.hasBounds || !anchor.hasBounds) continue;
        if (line.left! >= anchor.right! - anchor.height * 0.2 &&
            ReceiptParser._sameRow(anchor, line)) {
          score = 85;
          reason = 'Gần nhãn tổng tiền, cần đối chiếu';
          break;
        }
      }
      if (score < 85 && ReceiptParser._columnSumSupports(line, lines, amount)) {
        score = 65;
        reason = 'Khớp phép cộng trong cột, cần đối chiếu';
      }
      add(amount, reason, score);
    }
    final sorted = options.values.toList()
      ..sort((a, b) {
        final byPriority = b.priority.compareTo(a.priority);
        if (byPriority != 0) return byPriority;
        return b.amount.compareTo(a.amount);
      });
    return ReceiptReview(
      suggestedAmount: auto?.amount,
      options: List.unmodifiable(sorted),
      isAdjustment: false,
      multipleReceipts: multiple,
    );
  }
}

/// Preserve a prior suggestion only when a same-receipt retry independently
/// still sees that amount and has no conflicting total-level candidate.
int? retainReceiptSuggestion({
  required ReceiptReview? previous,
  required ReceiptReview next,
  required int? amount,
}) {
  if (previous == null ||
      amount == null ||
      amount <= 0 ||
      previous.isAdjustment ||
      previous.multipleReceipts ||
      next.isAdjustment ||
      next.multipleReceipts ||
      previous.suggestedAmount != amount ||
      next.suggestedAmount != null) {
    return null;
  }
  if (!next.options.any(
        (option) => option.amount == amount && option.priority >= 65,
      ) ||
      next.options.any(
        (option) => option.amount != amount && option.priority >= 85,
      )) {
    return null;
  }
  return amount;
}
