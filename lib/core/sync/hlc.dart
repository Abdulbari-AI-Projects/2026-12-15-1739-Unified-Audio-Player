import 'dart:math';

/// Hybrid Logical Clock (HLC) timestamp for deterministic causal & total order
/// across offline devices with skewed wall clocks.
///
/// Canonical wire encoding: `<16-digit ms>:<6-digit counter>:<deviceId>`
/// Both `compareTo` and plain ASCII string comparison yield identical total order.
class HlcTimestamp implements Comparable<HlcTimestamp> {
  const HlcTimestamp({
    required this.physicalMs,
    required this.counter,
    required this.deviceId,
  });

  final int physicalMs;
  final int counter;
  final String deviceId;

  static const HlcTimestamp zero = HlcTimestamp(
    physicalMs: 0,
    counter: 0,
    deviceId: '',
  );

  String encode() {
    final ms = physicalMs.clamp(0, 9999999999999999).toString().padLeft(16, '0');
    final cnt = counter.clamp(0, 999999).toString().padLeft(6, '0');
    return '$ms:$cnt:$deviceId';
  }

  static HlcTimestamp parse(String raw) {
    if (raw.isEmpty) return zero;
    final parts = raw.split(':');
    if (parts.length < 3) return zero;
    final ms = int.tryParse(parts[0]) ?? 0;
    final cnt = int.tryParse(parts[1]) ?? 0;
    final dev = parts.sublist(2).join(':');
    return HlcTimestamp(physicalMs: ms, counter: cnt, deviceId: dev);
  }

  static int compareStrings(String a, String b) {
    if (a == b) return 0;
    if (a.isEmpty) return -1;
    if (b.isEmpty) return 1;
    return parse(a).compareTo(parse(b));
  }

  static String maxString(String a, String b) =>
      compareStrings(a, b) >= 0 ? a : b;

  @override
  int compareTo(HlcTimestamp other) {
    final msCmp = physicalMs.compareTo(other.physicalMs);
    if (msCmp != 0) return msCmp;
    final cntCmp = counter.compareTo(other.counter);
    if (cntCmp != 0) return cntCmp;
    return deviceId.compareTo(other.deviceId);
  }

  @override
  bool operator ==(Object other) =>
      other is HlcTimestamp &&
      other.physicalMs == physicalMs &&
      other.counter == counter &&
      other.deviceId == deviceId;

  @override
  int get hashCode => Object.hash(physicalMs, counter, deviceId);

  @override
  String toString() => encode();
}

class HlcClock {
  HlcClock({
    required this.deviceId,
    String? initialHlc,
    int Function()? nowMsProvider,
  }) : _nowMsProvider = nowMsProvider ?? (() => DateTime.now().millisecondsSinceEpoch) {
    if (initialHlc != null && initialHlc.isNotEmpty) {
      final parsed = HlcTimestamp.parse(initialHlc);
      _lastMs = parsed.physicalMs;
      _counter = parsed.counter;
    }
  }

  final String deviceId;
  final int Function() _nowMsProvider;
  int _lastMs = 0;
  int _counter = 0;

  String get currentString => HlcTimestamp(
        physicalMs: _lastMs,
        counter: _counter,
        deviceId: deviceId,
      ).encode();

  HlcTimestamp tick() {
    final wall = _nowMsProvider();
    if (wall > _lastMs) {
      _lastMs = wall;
      _counter = 0;
    } else {
      _counter += 1;
    }
    return HlcTimestamp(
      physicalMs: _lastMs,
      counter: _counter,
      deviceId: deviceId,
    );
  }

  HlcTimestamp receive(String remoteRaw) {
    final remote = HlcTimestamp.parse(remoteRaw);
    final wall = _nowMsProvider();
    final nextMs = max(wall, max(_lastMs, remote.physicalMs));
    if (nextMs == _lastMs && nextMs == remote.physicalMs) {
      _counter = max(_counter, remote.counter) + 1;
    } else if (nextMs == _lastMs) {
      _counter += 1;
    } else if (nextMs == remote.physicalMs) {
      _counter = remote.counter + 1;
    } else {
      _counter = 0;
    }
    _lastMs = nextMs;
    return HlcTimestamp(
      physicalMs: _lastMs,
      counter: _counter,
      deviceId: deviceId,
    );
  }
}
