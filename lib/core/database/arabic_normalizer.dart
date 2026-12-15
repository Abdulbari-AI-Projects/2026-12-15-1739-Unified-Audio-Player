/// Arabic + Latin search normalization & FTS5 query builder.
///
/// Handles:
/// - Arabic Tashkeel (harakat / diacritics: U+064B..U+065F, U+0670, U+06D6..U+06ED)
/// - Arabic Tatweel / Kashida (U+0640)
/// - Alef normalization: أ إ آ ٱ -> ا
/// - Teh Marbuta: ة -> ه
/// - Alef Maksura: ى -> ي
/// - Hamza carriers: ؤ -> و, ئ -> ي
/// - Arabic-Indic digits (٠-٩, ۰-۹) -> 0-9
/// - Latin diacritics folding (é->e, à->a, ç->c, ñ->n, etc.) & combining marks
/// - Case folding & whitespace collapse
abstract final class ArabicNormalizer {
  static final RegExp _arabicDiacritics = RegExp(
    r'[\u0610-\u061A\u064B-\u065F\u0670\u06D6-\u06DC\u06DF-\u06E8\u06EA-\u06ED\u0640]',
  );

  static final RegExp _combiningMarks = RegExp(r'[\u0300-\u036F]');
  static final RegExp _whitespace = RegExp(r'\s+');
  static final RegExp _nonWord = RegExp(r'[^\p{L}\p{N}\s]+', unicode: true);

  static const Map<String, String> _charMap = {
    'أ': 'ا',
    'إ': 'ا',
    'آ': 'ا',
    'ٱ': 'ا',
    'ى': 'ي',
    'ة': 'ه',
    'ؤ': 'و',
    'ئ': 'ي',
    '٠': '0',
    '١': '1',
    '٢': '2',
    '٣': '3',
    '٤': '4',
    '٥': '5',
    '٦': '6',
    '٧': '7',
    '٨': '8',
    '٩': '9',
    '۰': '0',
    '۱': '1',
    '۲': '2',
    '۳': '3',
    '۴': '4',
    '۵': '5',
    '۶': '6',
    '۷': '7',
    '۸': '8',
    '۹': '9',
    'á': 'a',
    'à': 'a',
    'â': 'a',
    'ä': 'a',
    'ã': 'a',
    'å': 'a',
    'ç': 'c',
    'é': 'e',
    'è': 'e',
    'ê': 'e',
    'ë': 'e',
    'í': 'i',
    'ì': 'i',
    'î': 'i',
    'ï': 'i',
    'ñ': 'n',
    'ó': 'o',
    'ò': 'o',
    'ô': 'o',
    'ö': 'o',
    'õ': 'o',
    'ú': 'u',
    'ù': 'u',
    'û': 'u',
    'ü': 'u',
    'ý': 'y',
    'ÿ': 'y',
  };

  static String normalize(String input) {
    if (input.isEmpty) return '';
    var s = input.toLowerCase();
    s = s.replaceAll(_arabicDiacritics, '');
    s = s.replaceAll(_combiningMarks, '');
    final buf = StringBuffer();
    for (final rune in s.runes) {
      final ch = String.fromCharCode(rune);
      buf.write(_charMap[ch] ?? ch);
    }
    return buf.toString().replaceAll(_whitespace, ' ').trim();
  }

  /// Normalizes text specifically for clean token comparison / fuzzy deduplication.
  static String normalizeForDedup(String input) {
    final norm = normalize(input);
    return norm.replaceAll(_nonWord, ' ').replaceAll(_whitespace, ' ').trim();
  }

  /// Builds a safe FTS5 prefix query from raw user input.
  ///
  /// Example: `"مشـاري العفاسي"` -> `"مشاري"* "العفاسي"*`
  static String buildFtsQuery(String rawQuery) {
    final norm = normalize(rawQuery)
        .replaceAll('"', ' ')
        .replaceAll('*', ' ')
        .replaceAll('(', ' ')
        .replaceAll(')', ' ')
        .replaceAll(':', ' ');
    final tokens = norm
        .split(_whitespace)
        .map((t) => t.trim())
        .where((t) => t.isNotEmpty)
        .toList();
    if (tokens.isEmpty) return '';
    return tokens.map((t) => '"$t"*').join(' ');
  }

  /// Detects if the text predominantly uses Arabic / RTL script.
  static bool isRtlText(String text) {
    var rtl = 0;
    var ltr = 0;
    for (final rune in text.runes) {
      if ((rune >= 0x0600 && rune <= 0x06FF) ||
          (rune >= 0x0750 && rune <= 0x077F) ||
          (rune >= 0x08A0 && rune <= 0x08FF) ||
          (rune >= 0xFB50 && rune <= 0xFDFF) ||
          (rune >= 0xFE70 && rune <= 0xFEFF)) {
        rtl++;
      } else if ((rune >= 0x0041 && rune <= 0x005A) ||
          (rune >= 0x0061 && rune <= 0x007A)) {
        ltr++;
      }
    }
    return rtl > 0 && rtl >= ltr;
  }
}
