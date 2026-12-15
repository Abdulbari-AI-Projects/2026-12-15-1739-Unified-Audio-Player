/// Conflict-free fractional string ordering (LexoRank) for concurrent
/// playlist reordering & insertion across offline devices.
abstract final class LexoRank {
  static const String _alphabet =
      '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz';
  static final int _base = _alphabet.length; // 62
  static const String initialRank = 'U000';

  static int _indexOfChar(String ch) {
    final idx = _alphabet.indexOf(ch);
    if (idx < 0) throw FormatException('Invalid LexoRank character: $ch');
    return idx;
  }

  static String after(String rank) {
    if (rank.isEmpty) return initialRank;
    return between(rank, null);
  }

  static String before(String rank) {
    if (rank.isEmpty) return initialRank;
    return between(null, rank);
  }

  /// Generates a string strictly between [prev] and [next] in ASCII lexicographic order.
  static String between(String? prev, String? next) {
    final a = prev ?? '';
    final b = next ?? '';
    if (a.isNotEmpty && b.isNotEmpty && a.compareTo(b) >= 0) {
      throw ArgumentError('LexoRank.between requires prev < next ($a >= $b)');
    }

    if (a.isEmpty && b.isEmpty) return initialRank;

    if (a.isEmpty) {
      final firstIdx = _indexOfChar(b[0]);
      if (firstIdx > 1) {
        return _alphabet[firstIdx ~/ 2].padRight(4, '0');
      }
      return '0${between(null, b.substring(1).isEmpty ? 'U' : b.substring(1))}';
    }

    if (b.isEmpty) {
      final firstIdx = _indexOfChar(a[0]);
      if (firstIdx < _base - 2) {
        final mid = firstIdx + ((_base - 1 - firstIdx) ~/ 2).clamp(1, _base - 1);
        return _alphabet[mid].padRight(4, '0');
      }
      final tail = a.length > 1 ? a.substring(1) : '';
      return '${_alphabet[_base - 1]}${between(tail, null)}';
    }

    // Both non-empty with a < b.
    final buf = StringBuffer();
    var i = 0;
    while (true) {
      final ca = i < a.length ? _indexOfChar(a[i]) : 0;
      final cb = i < b.length ? _indexOfChar(b[i]) : _base - 1;
      if (ca == cb) {
        buf.write(_alphabet[ca]);
        i++;
        continue;
      }
      if (cb - ca > 1) {
        final mid = (ca + cb) ~/ 2;
        buf.write(_alphabet[mid]);
        final candidate = buf.toString();
        if (candidate.compareTo(a) > 0 && candidate.compareTo(b) < 0) {
          return candidate;
        }
      }
      buf.write(_alphabet[ca]);
      // Pick midpoint between remainder of a and upper bound of ca-bucket.
      var j = i + 1;
      while (true) {
        final rca = j < a.length ? _indexOfChar(a[j]) : 0;
        if (rca < _base - 2) {
          final rmid = rca + ((_base - 1 - rca) ~/ 2).clamp(1, _base - 1);
          buf.write(_alphabet[rmid]);
          final cand = buf.toString();
          if (cand.compareTo(a) > 0 && cand.compareTo(b) < 0) {
            return cand;
          }
        }
        buf.write(_alphabet[_base - 1]);
        j++;
        if (buf.length > 32) {
          // Emergency deterministic midpoint fallback.
          return '${a}U';
        }
      }
    }
  }

  /// Evenly spaces [count] ranks across the keyspace.
  static List<String> distribute(int count) {
    if (count <= 0) return const [];
    final out = <String>[];
    var prev = '1000';
    for (var i = 0; i < count; i++) {
      if (i == 0) {
        out.add(prev);
      } else {
        prev = between(prev, null);
        out.add(prev);
      }
    }
    return out;
  }
}
