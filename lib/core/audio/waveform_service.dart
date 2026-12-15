import 'dart:math' as math;

/// Generates normalized waveform peak envelopes cached per track.
abstract final class WaveformService {
  static List<double> generateDeterministicPeaks(
    String seedKey, {
    int bars = 96,
  }) {
    var seed = seedKey.hashCode;
    final out = <double>[];
    for (var i = 0; i < bars; i++) {
      seed = (seed * 1664525 + 1013904223) & 0x7FFFFFFF;
      final n = (seed % 1000) / 1000.0;
      final env = math.sin((i / bars) * math.pi) * 0.4 + 0.35;
      final val = (env * 0.65 + n * 0.45).clamp(0.12, 0.98);
      out.add(double.parse(val.toStringAsFixed(3)));
    }
    return out;
  }
}
