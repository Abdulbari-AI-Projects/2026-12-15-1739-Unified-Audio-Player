import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/models/dsp_settings.dart';
import '../theme/sada_theme.dart';

class AudioVisualizer extends StatelessWidget {
  const AudioVisualizer({
    super.key,
    required this.fftBands,
    required this.mode,
    required this.isPlaying,
    this.accent = SadaPalette.emerald,
    this.height = 170,
  });

  final List<double> fftBands;
  final VisualizerMode mode;
  final bool isPlaying;
  final Color accent;
  final double height;

  @override
  Widget build(BuildContext context) {
    final bands = fftBands.isNotEmpty
        ? fftBands
        : List<double>.generate(
            32,
            (i) => isPlaying
                ? (0.2 + 0.35 * math.sin(i * 0.6).abs())
                : (0.06 + 0.04 * math.sin(i * 0.4).abs()),
          );

    return Container(
      height: height,
      width: double.infinity,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Theme.of(context).colorScheme.outline),
      ),
      padding: const EdgeInsets.all(12),
      child: CustomPaint(
        painter: _VisualizerPainter(
          bands: bands,
          mode: mode,
          accent: accent,
          secondary: SadaPalette.cyanOverplayed,
          tertiary: SadaPalette.violetDna,
          isPlaying: isPlaying,
        ),
      ),
    );
  }
}

class _VisualizerPainter extends CustomPainter {
  _VisualizerPainter({
    required this.bands,
    required this.mode,
    required this.accent,
    required this.secondary,
    required this.tertiary,
    required this.isPlaying,
  });

  final List<double> bands;
  final VisualizerMode mode;
  final Color accent;
  final Color secondary;
  final Color tertiary;
  final bool isPlaying;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0 || bands.isEmpty) return;

    switch (mode) {
      case VisualizerMode.auroraBars:
        _paintBars(canvas, size);
      case VisualizerMode.radialPulse:
        _paintRadial(canvas, size);
      case VisualizerMode.oscilloscope:
        _paintScope(canvas, size);
    }
  }

  void _paintBars(Canvas canvas, Size size) {
    final n = bands.length;
    final slot = size.width / n;
    final barW = math.max(3.0, slot * 0.62);
    final grad = LinearGradient(
      begin: Alignment.bottomCenter,
      end: Alignment.topCenter,
      colors: [accent, secondary, tertiary],
    ).createShader(Rect.fromLTWH(0, 0, size.width, size.height));
    final paint = Paint()..shader = grad;
    final capPaint = Paint()..color = Colors.white.withValues(alpha: 0.78);

    for (var i = 0; i < n; i++) {
      final mag = bands[i].clamp(0.03, 1.0);
      final h = mag * (size.height - 12);
      final x = i * slot + (slot - barW) * 0.5;
      final top = size.height - h;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x, top, barW, h),
          const Radius.circular(4),
        ),
        paint,
      );
      canvas.drawRect(Rect.fromLTWH(x, math.max(0, top - 3), barW, 2), capPaint);
    }
  }

  void _paintRadial(Canvas canvas, Size size) {
    final center = Offset(size.width * 0.5, size.height * 0.5);
    final baseRadius = math.min(size.width, size.height) * 0.24;
    final maxExtra = math.min(size.width, size.height) * 0.22;

    canvas.drawCircle(
      center,
      baseRadius,
      Paint()
        ..color = accent.withValues(alpha: 0.22)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );

    final n = bands.length;
    for (var i = 0; i < n; i++) {
      final angle = (i / n) * math.pi * 2 - math.pi / 2;
      final len = bands[i].clamp(0.05, 1.0) * maxExtra;
      final p1 = Offset(
        center.dx + math.cos(angle) * (baseRadius + 4),
        center.dy + math.sin(angle) * (baseRadius + 4),
      );
      final p2 = Offset(
        center.dx + math.cos(angle) * (baseRadius + 4 + len),
        center.dy + math.sin(angle) * (baseRadius + 4 + len),
      );
      canvas.drawLine(
        p1,
        p2,
        Paint()
          ..color = Color.lerp(accent, secondary, i / n)!
          ..strokeWidth = 3
          ..strokeCap = StrokeCap.round,
      );
    }
  }

  void _paintScope(Canvas canvas, Size size) {
    final n = bands.length;
    final midY = size.height * 0.5;
    final path = Path();
    for (var i = 0; i < n; i++) {
      final x = (i / math.max(1, n - 1)) * size.width;
      final signed = (i.isEven ? 1 : -1) * bands[i].clamp(0.02, 1.0);
      final y = midY + signed * (size.height * 0.42);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        final prevX = ((i - 1) / math.max(1, n - 1)) * size.width;
        final prevSigned = ((i - 1).isEven ? 1 : -1) * bands[i - 1].clamp(0.02, 1.0);
        final prevY = midY + prevSigned * (size.height * 0.42);
        final ctrlX = (prevX + x) * 0.5;
        path.cubicTo(ctrlX, prevY, ctrlX, y, x, y);
      }
    }
    canvas.drawPath(
      path,
      Paint()
        ..shader = LinearGradient(colors: [accent, secondary, tertiary])
            .createShader(Rect.fromLTWH(0, 0, size.width, size.height))
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.6
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant _VisualizerPainter oldDelegate) =>
      oldDelegate.bands != bands ||
      oldDelegate.mode != mode ||
      oldDelegate.isPlaying != isPlaying ||
      oldDelegate.accent != accent;
}
