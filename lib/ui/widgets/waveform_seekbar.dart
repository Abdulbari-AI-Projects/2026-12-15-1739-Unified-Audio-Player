import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/models/track.dart';
import '../theme/sada_theme.dart';

class WaveformSeekbar extends StatelessWidget {
  const WaveformSeekbar({
    super.key,
    required this.peaks,
    required this.position,
    required this.duration,
    required this.onSeek,
    this.abLoopA,
    this.abLoopB,
    this.bookmarks = const [],
    this.height = 42,
    this.accentColor = SadaPalette.emerald,
  });

  final List<double> peaks;
  final Duration position;
  final Duration duration;
  final ValueChanged<Duration> onSeek;
  final Duration? abLoopA;
  final Duration? abLoopB;
  final List<AudioBookmark> bookmarks;
  final double height;
  final Color accentColor;

  void _seekFromLocalDx(double dx, double width) {
    if (width <= 0 || duration.inMilliseconds <= 0) return;
    final ratio = (dx / width).clamp(0.0, 1.0);
    onSeek(Duration(milliseconds: (duration.inMilliseconds * ratio).round()));
  }

  @override
  Widget build(BuildContext context) {
    final totalMs = duration.inMilliseconds;
    final progress = totalMs > 0
        ? (position.inMilliseconds / totalMs).clamp(0.0, 1.0)
        : 0.0;
    final bars = peaks.isNotEmpty
        ? peaks
        : List<double>.generate(
            64,
            (i) => 0.25 + 0.55 * (0.5 + 0.5 * math.sin(i * 0.45)),
          );

    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) => _seekFromLocalDx(d.localPosition.dx, w),
          onHorizontalDragUpdate: (d) => _seekFromLocalDx(d.localPosition.dx, w),
          child: SizedBox(
            width: w,
            height: height,
            child: CustomPaint(
              painter: _WaveformPainter(
                peaks: bars,
                progress: progress,
                accent: accentColor,
                inactive: Theme.of(context).colorScheme.outlineVariant,
                loopStartRatio: (totalMs > 0 && abLoopA != null)
                    ? (abLoopA!.inMilliseconds / totalMs).clamp(0.0, 1.0)
                    : null,
                loopEndRatio: (totalMs > 0 && abLoopB != null)
                    ? (abLoopB!.inMilliseconds / totalMs).clamp(0.0, 1.0)
                    : null,
                bookmarkRatios: totalMs > 0
                    ? bookmarks
                        .map((b) => (b.positionMs / totalMs).clamp(0.0, 1.0))
                        .toList()
                    : const [],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _WaveformPainter extends CustomPainter {
  _WaveformPainter({
    required this.peaks,
    required this.progress,
    required this.accent,
    required this.inactive,
    this.loopStartRatio,
    this.loopEndRatio,
    this.bookmarkRatios = const [],
  });

  final List<double> peaks;
  final double progress;
  final Color accent;
  final Color inactive;
  final double? loopStartRatio;
  final double? loopEndRatio;
  final List<double> bookmarkRatios;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0 || peaks.isEmpty) return;

    // A-B loop background highlight
    if (loopStartRatio != null &&
        loopEndRatio != null &&
        loopEndRatio! > loopStartRatio!) {
      final left = loopStartRatio! * size.width;
      final right = loopEndRatio! * size.width;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(left, 2, right, size.height - 2),
          const Radius.circular(6),
        ),
        Paint()..color = SadaPalette.goldFavorite.withValues(alpha: 0.16),
      );
    }

    final n = peaks.length;
    final step = size.width / n;
    final barW = math.max(1.8, step * 0.62);
    final midY = size.height * 0.52;
    final maxAmp = size.height * 0.42;

    final playedPaint = Paint()
      ..shader = LinearGradient(
        colors: [accent, SadaPalette.cyanOverplayed],
      ).createShader(Rect.fromLTWH(0, 0, size.width, size.height));
    final unplayedPaint = Paint()..color = inactive.withValues(alpha: 0.55);

    for (var i = 0; i < n; i++) {
      final amp = (0.14 + peaks[i].clamp(0.0, 1.0) * 0.86) * maxAmp;
      final x = i * step + (step - barW) * 0.5;
      final ratio = (i + 0.5) / n;
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTRB(x, midY - amp, x + barW, midY + amp),
        const Radius.circular(2),
      );
      canvas.drawRRect(rect, ratio <= progress ? playedPaint : unplayedPaint);
    }

    // Playhead cursor line
    final headX = progress * size.width;
    canvas.drawLine(
      Offset(headX, 2),
      Offset(headX, size.height - 2),
      Paint()
        ..color = Colors.white
        ..strokeWidth = 1.6,
    );

    // Loop A / B pins
    void drawPin(double? ratio, Color color) {
      if (ratio == null) return;
      final x = ratio * size.width;
      canvas.drawLine(
        Offset(x, 0),
        Offset(x, size.height),
        Paint()
          ..color = color
          ..strokeWidth = 2,
      );
      canvas.drawCircle(Offset(x, 4), 3.5, Paint()..color = color);
    }

    drawPin(loopStartRatio, SadaPalette.goldFavorite);
    drawPin(loopEndRatio, SadaPalette.cyanOverplayed);

    // Bookmark diamonds at top
    final bmPaint = Paint()..color = SadaPalette.amberWarm;
    for (final br in bookmarkRatios) {
      final x = br * size.width;
      canvas.drawCircle(Offset(x, size.height - 4), 3, bmPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _WaveformPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.peaks != peaks ||
      oldDelegate.accent != accent ||
      oldDelegate.loopStartRatio != loopStartRatio ||
      oldDelegate.loopEndRatio != loopEndRatio ||
      oldDelegate.bookmarkRatios.length != bookmarkRatios.length;
}
