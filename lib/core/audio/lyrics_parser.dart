import '../database/arabic_normalizer.dart';

class LyricLine {
  const LyricLine({
    required this.timestampMs,
    required this.text,
    this.isRtl = false,
  });

  final int timestampMs;
  final String text;
  final bool isRtl;

  Duration get timestamp => Duration(milliseconds: timestampMs);

  LyricLine copyWith({int? timestampMs, String? text}) {
    final t = text ?? this.text;
    return LyricLine(
      timestampMs: timestampMs ?? this.timestampMs,
      text: t,
      isRtl: ArabicNormalizer.isRtlText(t),
    );
  }
}

class ParsedLyrics {
  const ParsedLyrics({
    required this.lines,
    required this.isSynced,
    this.offsetMs = 0,
  });

  final List<LyricLine> lines;
  final bool isSynced;
  final int offsetMs;

  bool get isEmpty => lines.isEmpty;

  /// Returns index of the active line at [positionMs], or -1 before first line.
  int activeIndexAt(int positionMs) {
    if (!isSynced || lines.isEmpty) return -1;
    final adjusted = positionMs - offsetMs;
    var low = 0;
    var high = lines.length - 1;
    var best = -1;
    while (low <= high) {
      final mid = (low + high) >> 1;
      if (lines[mid].timestampMs <= adjusted) {
        best = mid;
        low = mid + 1;
      } else {
        high = mid - 1;
      }
    }
    return best;
  }
}

abstract final class LyricsParser {
  static final RegExp _timeTag = RegExp(r'\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?\]');
  static final RegExp _offsetTag = RegExp(r'^\[offset:([+-]?\d+)\]$', caseSensitive: false);
  static final RegExp _metaTag = RegExp(r'^\[(ti|ar|al|au|by|re|ve):.*\]$', caseSensitive: false);

  static ParsedLyrics parse(String raw) {
    if (raw.trim().isEmpty) {
      return const ParsedLyrics(lines: [], isSynced: false);
    }

    var offsetMs = 0;
    final syncedLines = <LyricLine>[];
    final plainLines = <LyricLine>[];

    for (final rawLine in raw.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;

      final offMatch = _offsetTag.firstMatch(line);
      if (offMatch != null) {
        offsetMs = int.tryParse(offMatch.group(1)!) ?? 0;
        continue;
      }
      if (_metaTag.hasMatch(line)) continue;

      final matches = _timeTag.allMatches(line).toList();
      if (matches.isNotEmpty) {
        final text = line.replaceAll(_timeTag, '').trim();
        for (final m in matches) {
          final mins = int.parse(m.group(1)!);
          final secs = int.parse(m.group(2)!);
          final fracStr = m.group(3) ?? '0';
          final millis = switch (fracStr.length) {
            1 => int.parse(fracStr) * 100,
            2 => int.parse(fracStr) * 10,
            _ => int.parse(fracStr.substring(0, 3)),
          };
          final ts = (mins * 60 + secs) * 1000 + millis;
          syncedLines.add(
            LyricLine(
              timestampMs: ts,
              text: text.isEmpty ? '• • •' : text,
              isRtl: ArabicNormalizer.isRtlText(text),
            ),
          );
        }
      } else {
        plainLines.add(
          LyricLine(
            timestampMs: 0,
            text: line,
            isRtl: ArabicNormalizer.isRtlText(line),
          ),
        );
      }
    }

    if (syncedLines.isNotEmpty) {
      syncedLines.sort((a, b) => a.timestampMs.compareTo(b.timestampMs));
      return ParsedLyrics(lines: syncedLines, isSynced: true, offsetMs: offsetMs);
    }
    return ParsedLyrics(lines: plainLines, isSynced: false);
  }

  /// Shifts all synced timestamps by [deltaMs] and serializes back to LRC.
  static String shiftAndSerialize(String raw, int deltaMs) {
    final parsed = parse(raw);
    if (!parsed.isSynced) return raw;
    final buf = StringBuffer();
    for (final line in parsed.lines) {
      final ts = (line.timestampMs + deltaMs).clamp(0, 36000000);
      final mins = (ts ~/ 60000).toString().padLeft(2, '0');
      final secs = ((ts % 60000) ~/ 1000).toString().padLeft(2, '0');
      final cs = ((ts % 1000) ~/ 10).toString().padLeft(2, '0');
      buf.writeln('[$mins:$secs.$cs]${line.text}');
    }
    return buf.toString().trimRight();
  }
}
