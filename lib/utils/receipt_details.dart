import 'receipt_parser.dart';

/// Metadata suggestions, never treated as verified invoice information.
class ReceiptDetails {
  const ReceiptDetails({this.merchant, this.date, this.category = 'Khác'});
  final String? merchant;
  final DateTime? date;
  final String category;
}

/// Merge only when the user explicitly confirms the crop is the same invoice.
/// For separate documents, never transfer metadata from the previous scan.
ReceiptDetails mergeReceiptDetails(
  ReceiptDetails previous,
  ReceiptDetails next, {
  required bool sameReceipt,
  bool merchantEdited = false,
  bool dateEdited = false,
  bool categoryEdited = false,
}) {
  if (!sameReceipt) {
    return next;
  }
  return ReceiptDetails(
    merchant: merchantEdited
        ? previous.merchant
        : previous.merchant ?? next.merchant,
    date: dateEdited ? previous.date : previous.date ?? next.date,
    category: categoryEdited || previous.category != 'Khác'
        ? previous.category
        : next.category,
  );
}

DateTime? parseManualReceiptDate(String text, DateTime today) {
  final m = RegExp(r'^(\d{1,2})/(\d{1,2})/(\d{4})$').firstMatch(text.trim());
  if (m == null) {
    return null;
  }
  final day = int.parse(m[1]!);
  final month = int.parse(m[2]!);
  final year = int.parse(m[3]!);
  final date = DateTime(year, month, day);
  if (year < 1900 ||
      date.year != year ||
      date.month != month ||
      date.day != day ||
      date.isAfter(DateTime(today.year, today.month, today.day))) {
    return null;
  }
  return date;
}

const receiptCategories = [
  'Ăn uống',
  'Di chuyển',
  'Mua sắm',
  'Học tập',
  'Sức khỏe',
  'Khác',
];

String formatReceiptDate(DateTime date) =>
    '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year.toString().padLeft(4, '0')}';

String formatReceiptMoney(int amount) => amount.toString().replaceAllMapped(
  RegExp(r'\B(?=(\d{3})+(?!\d))'),
  (_) => '.',
);

class ReceiptDetailsParser {
  const ReceiptDetailsParser();

  static String normalize(String text) {
    final groups = {
      'a': 'àáảãạăằắẳẵặâầấẩẫậ',
      'e': 'èéẻẽẹêềếểễệ',
      'i': 'ìíỉĩị',
      'o': 'òóỏõọôồốổỗộơờớởỡợ',
      'u': 'ùúủũụưừứửữự',
      'y': 'ỳýỷỹỵ',
      'd': 'đ',
    };
    var result = text.toLowerCase();
    for (final entry in groups.entries) {
      result = result.replaceAll(RegExp('[${entry.value}]'), entry.key);
    }
    return result
        .replaceAll(RegExp(r'[\u0300-\u036f]'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  ReceiptDetails parse(List<ReceiptLine> lines, {DateTime? today}) {
    final raw = lines.map((l) => l.text).join('\n');
    final merchant = _retailBrand(lines) ?? _merchant(lines);
    return ReceiptDetails(
      merchant: merchant,
      date: _date(lines, today ?? DateTime.now()),
      category: categoryFor(merchant, raw),
    );
  }

  static String categoryFor(String? merchant, String text) {
    final head = normalize(merchant ?? '');
    final all = normalize(text);
    String? classify(String s) {
      if (RegExp(
        r'\b(nha thuoc|benh vien|phieu thu tien thuoc|phong kham|duoc pham|tien thuoc|pharmacy|hospital)\b',
      ).hasMatch(s)) {
        return 'Sức khỏe';
      }
      if (RegExp(
        r'\b(xang dau|cay xang|xang ron|hang xang|taxi|ve xe|tram thu phi|gui xe|parking)\b',
      ).hasMatch(s)) {
        return 'Di chuyển';
      }
      if (RegExp(
        r'\b(nha sach|hoc phi|truong hoc|khoa hoc|tai lieu hoc|giao trinh|bookstore)\b',
      ).hasMatch(s)) {
        return 'Học tập';
      }
      if (RegExp(r'\b(dien luc|tien dien|tien nuoc|internet|evn)\b')
          .hasMatch(s)) {
        return 'Khác';
      }
      if (RegExp(
        r'\b(bach hoa xanh|sieu thi|vinmart|winmart|vincommerce|co[. ]?opmart|cua hang|shopping|mart)\b',
      ).hasMatch(s)) {
        return 'Mua sắm';
      }
      if (RegExp(
        r'\b(quan an|quan com|quan ca phe|ca phe|cafe|coffee|tra sua|nha hang|restaurant|res|quan khoi|oc vang)\b',
      ).hasMatch(s)) {
        return 'Ăn uống';
      }
      return null;
    }

    final byMerchant = classify(head);
    if (byMerchant != null) return byMerchant;
    if (RegExp(
          r'\b(?:allopurinol|paracetamol|amoxicillin|ibuprofen|thuoc vien)\b',
        ).hasMatch(all) &&
        RegExp(r'\b(?:hop|vien|tuyp|mg|thuoc)\b').hasMatch(all)) {
      return 'Sức khỏe';
    }
    return classify(all) ?? 'Khác';
  }

  // Use recognizable contact details only in a retail receipt context.
  // Do not infer a merchant from a random product or from a VAT buyer.
  String? _retailBrand(List<ReceiptLine> lines) {
    final normalized = lines.map((line) => normalize(line.text)).toList();
    if (!normalized.any(
      (line) =>
          RegExp(r'^(?:phieu tinh tien|don hang sieu thi)(?:\s|:|$)')
              .hasMatch(line),
    )) {
      return null;
    }
    final contact = normalized.any((line) {
      if (!RegExp(r'^(?:email|website|www)(?:\s|[:.]|$)').hasMatch(line)) {
        return false;
      }
      final compact = line.replaceAll(RegExp(r'[^a-z0-9]'), '');
      return compact.contains('coopmart') || compact.contains('co0pmart');
    });
    if (!contact) return null;
    final branch = normalized.any(
      (line) => RegExp(r'\blong bien\b').hasMatch(line),
    );
    return branch ? 'Co.opmart Long Biên' : 'Co.opmart';
  }

  String? _merchant(List<ReceiptLine> lines) {
    final positioned = lines.where((l) => l.hasBounds).toList();
    final top = positioned.isEmpty
        ? 0.0
        : positioned.map((l) => l.top!).reduce((a, b) => a < b ? a : b);
    final bottom = positioned.isEmpty
        ? 1.0
        : positioned.map((l) => l.bottom!).reduce((a, b) => a > b ? a : b);
    final sellerLabels = positioned
        .where(
          (l) =>
              RegExp(r'^(?:don vi ban|nguoi ban|seller)(?:\b|:)')
                  .hasMatch(normalize(l.text)),
        )
        .toList();
    final buyerLabels = positioned
        .where(
          (l) => RegExp(
            r'^(?:nguoi mua|ho ten nguoi mua|don vi mua|buyer|benh nhan|khach hang|bac si|thu ngan)(?:\b|:)',
          ).hasMatch(normalize(l.text)),
        )
        .toList();
    bool nextTo(ReceiptLine label, ReceiptLine value) =>
        value.left! >= label.left! &&
        (label.centerY - value.centerY).abs() <=
            (label.height + value.height) * 0.7;
    final typicalHeight = positioned.isEmpty
        ? 0.0
        : (positioned.map((l) => l.height).toList()
            ..sort())[positioned.length ~/ 2];
    final receiptContext = lines.any(
      (l) =>
          RegExp(r'\b(hoa don|phieu thanh toan|tong cong|tong thanh toan)\b')
              .hasMatch(normalize(l.text)),
    );
    String? best;
    var bestScore = -1;
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final text = line.text.trim().replaceAll(RegExp(r'\s+'), ' ');
      final n = normalize(text);
      final compact = n.replaceAll(RegExp(r'[^a-z]'), '');
      if (RegExp(
            r'^(?:da giao hang|da thanh toan|da thu tien|kiem tra hang|giao hang va)\b',
          ).hasMatch(n) ||
          compact.contains('glaohang') ||
          compact.contains('giaohang')) {
        continue;
      }
      if (text.length < 4 || text.length > 100) {
        continue;
      }
      if (RegExp(
            r'\b(nguoi mua|buyer|khach hang|benh nhan|bac si|thu ngan|nhan vien|nguoi ban hang|seller\)|dia chi|dien thoai|mst|ma so thue|so tai khoan|website|email|tong tien|tong cong|tam tinh|thanh tien|don gia|so luong|tien mat|tien thua|cam on|ghi chu|powered by|ma tra cuu|ky ngay|duoc ky|chu ky|signature)\b',
          ).hasMatch(n) ||
          RegExp(
            r'\d{5,}|@|https?://|www\.|\b\d{1,2}[/.-]\d{1,2}[/.-]\d{2,4}\b',
          ).hasMatch(n)) {
        continue;
      }
      final relativeY = line.hasBounds && bottom > top
          ? (line.centerY - top) / (bottom - top)
          : i / (lines.isEmpty ? 1 : lines.length);
      if (relativeY > 0.48 ||
          RegExp(r'^(don vi ban|nguoi ban|seller)\s*[:()]?').hasMatch(n)) {
        continue;
      }
      final named = RegExp(
        r'^(?:cong ty|cty|nha thuoc|benh vien|phong kham|sieu thi|cua hang|nha sach|quan|nha hang|hang xang dau|hang xang|dien luc|bach hoa xanh|vincommerce|winmart|vinmart|co[. ]?opmart|like cafe|oc vang|evn)\b|\b(?:cafe|coffee|restaurant|res)\s*$',
      );
      final isDoc = RegExp(r'^phieu thu tien thuoc\b|^hoa don thu hoc phi\b')
          .hasMatch(n);
      final explicitSeller =
          line.hasBounds && sellerLabels.any((label) => nextTo(label, line));
      // Generic brand fallback needs both strong header geometry and receipt context.
      final titleLike =
          RegExp(r'^[a-z][a-z &\-]{3,39}$').hasMatch(n) &&
          n.split(' ').length >= 2 &&
          n.split(' ').length <= 5 &&
          !RegExp(
            r'\b(hoa don|phieu|ngay|gio|khu|ban|ten|mat hang|tong|vat|thue|ky|mau|dich vu|thanh toan|don vi|giam gia|khuyen mai|so tien|so hd|so ct|chung tu|cam on)\b',
          ).hasMatch(n);
      final looksLikeItemOrAddress =
          RegExp(
            r'\b(?:kg|gram|gam|ml|lit|chai|goi|hop|tui|vien|tuyp|chum|cay|cai|chiec|qua|trai|phuong|quan huyen|huyen|thanh pho|duong|khu pho|to dan pho)\b',
          ).hasMatch(n) ||
          RegExp(r'^so\s+\d|^\d').hasMatch(n);
      final beforeTable =
          !line.hasBounds ||
          !positioned.any(
            (header) =>
                header.centerY < line.centerY &&
                RegExp(
                  r'^(?:ten hang|ten mon|mat hang|ten mat hang|sl|so luong|don gia|thanh tien)(?:\s|:|$)',
                ).hasMatch(normalize(header.text)),
          );
      final genericHeader =
          line.hasBounds &&
          relativeY < 0.18 &&
          typicalHeight > 0 &&
          line.height >= typicalHeight * 1.45 &&
          titleLike &&
          !looksLikeItemOrAddress &&
          beforeTable &&
          receiptContext;
      if (!named.hasMatch(n) && !isDoc && !explicitSeller && !genericHeader) {
        continue;
      }
      if (RegExp(
        r'^(?:cua hang|quan|nha thuoc|nha sach|sieu thi|cong ty|hang xang dau)$',
      ).hasMatch(n)) {
        continue;
      }
      if (line.hasBounds && buyerLabels.any((label) => nextTo(label, line))) {
        continue;
      }
      var score = isDoc
          ? 15
          : named.hasMatch(n)
          ? 35
          : 12;
      if (explicitSeller) {
        score += 50;
      }
      if (relativeY < 0.20) {
        score += 12;
      }
      if (RegExp(
        r'^(?:cong ty|nha thuoc|benh vien|bach hoa xanh|vincommerce|dien luc)\b',
      ).hasMatch(n)) {
        score += 5;
      }
      if (score > bestScore) {
        bestScore = score;
        best = text;
      }
    }
    return best;
  }

  DateTime? _date(List<ReceiptLine> lines, DateTime today) {
    final candidates = <DateTime, int>{};
    final dateLimit = DateTime(today.year, today.month, today.day);
    void add(String? y, String? m, String? d, int score) {
      if (y == null || m == null || d == null) {
        return;
      }
      final year = int.tryParse(y),
          month = int.tryParse(m),
          day = int.tryParse(d);
      if (year == null ||
          month == null ||
          day == null ||
          year < 1900 ||
          year > today.year ||
          month < 1 ||
          month > 12 ||
          day < 1 ||
          day > 31) {
        return;
      }
      final date = DateTime(year, month, day);
      if (date.month != month || date.day != day || date.isAfter(dateLimit)) {
        return;
      }
      if (score > (candidates[date] ?? -999)) {
        candidates[date] = score;
      }
    }

    final dmy = RegExp(
      r'(?<![\d/.-])(\d{1,2})\s*[/.-]\s*(\d{1,2})\s*[/.-]\s*(\d{4})(?![\d/.-])',
    );
    final ymd = RegExp(
      r'(?<![\d/.-])(\d{4})\s*[-/. ]\s*(\d{1,2})\s*[-/. ]\s*(\d{1,2})(?![\d/.-])',
    );
    final shortDate = RegExp(
      r'(?<![\d/.-])(\d{1,2})([/.-])(\d{1,2})\2(\d{2})(?![\d/.-])\s+\d{1,2}[:h]\d{2}\b',
    );
    final words = RegExp(
      r'\bngay\s*(?:\(day\)|\(date\))?\s*(\d{1,2})\s*thang\s*(?:\(month\))?\s*(\d{1,2})\s*nam\s*(?:\(year\))?\s*(\d{4})(?!\d)',
    );
    for (var i = 0; i < lines.length; i++) {
      final n = normalize(lines[i].text);
      if (RegExp(
        r'\b(ky ngay|ngay ky|signed|dieu chinh|tham chieu|tu ngay|den ngay|ngay sinh|han thanh toan|han su dung|ngay het han|ngay giao hang)\b',
      ).hasMatch(n)) {
        continue;
      }
      if (RegExp(
        r'^(?:mst|ma so thue|so hoa don|so hd|so ct|so tai khoan|ma giao dich|ma tra cuu|tax code|invoice no)\b',
      ).hasMatch(n)) {
        continue;
      }
      final labeled = RegExp(
        r'\b(ngay ban|ngay lap|ngay hoa don|ngay ct|ngay tao|ngay in|ngay|date)\b',
      ).hasMatch(n);
      final previous = i > 0 ? normalize(lines[i - 1].text) : '';
      final previousLabel = RegExp(
        r'^(?:ngay(?: ban| lap| ct| tao| in| hoa don)?|date)\s*:?$',
      ).hasMatch(previous);
      final arrival = RegExp(r'\b(g[. ]?vao|gio vao|g[. ]?ra|gio ra)\b')
          .hasMatch(n);
      final score = labeled
          ? 50
          : previousLabel
          ? 35
          : arrival
          ? 30
          : 15;
      // Two-digit years: only with an explicit date/time label or arrival/exit time.
      // Interpret as 2000–2099; dates in the future are rejected by add().
      if (labeled || arrival || previousLabel) {
        for (final match in shortDate.allMatches(n)) {
          add('20${match[4]}', match[3], match[1], 25);
        }
      }
      for (final match in dmy.allMatches(n)) {
        add(match[3], match[2], match[1], score);
      }
      for (final match in ymd.allMatches(n)) {
        if (match[0]!.contains(RegExp(r'[-/.]')) ||
            labeled ||
            previousLabel ||
            RegExp(r'^\d{4} \d{1,2} \d{1,2} \d{1,2} \d{2}$').hasMatch(n)) {
          add(match[1], match[2], match[3], score);
        }
      }
      for (final match in words.allMatches(n)) {
        add(match[3], match[2], match[1], 60);
      }
    }
    if (candidates.isEmpty) {
      return null;
    }
    final ranked = candidates.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    if (ranked.length > 1 && ranked[0].value == ranked[1].value) {
      return null;
    }
    return ranked.first.key;
  }
}
