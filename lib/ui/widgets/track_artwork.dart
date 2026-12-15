import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/track.dart';
import '../../state/providers.dart';

class TrackArtworkBox extends ConsumerWidget {
  const TrackArtworkBox({
    super.key,
    required this.track,
    this.size = 48,
    this.borderRadius = 10,
    this.showCodecBadge = false,
  });

  final Track? track;
  final double size;
  final double borderRadius;
  final bool showCodecBadge;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = track;
    final services = ref.watch(sadaServicesProvider);
    final artFile = (t != null && t.artHash.isNotEmpty)
        ? services.metadataService.resolveArtworkFile(t.artHash)
        : null;

    final seed = '${t?.album ?? ''}:${t?.artist ?? ''}:${t?.title ?? 'sada'}';
    final gradient = _gradientForSeed(seed);
    final letter = _monogram(t?.title ?? 'S');

    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: SizedBox(
        width: size,
        height: size,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (artFile != null)
              Image.file(
                artFile,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => _FallbackArt(
                  gradient: gradient,
                  letter: letter,
                  size: size,
                ),
              )
            else
              _FallbackArt(
                gradient: gradient,
                letter: letter,
                size: size,
              ),
            if (showCodecBadge && t != null && t.codec.isNotEmpty)
              Positioned(
                right: 4,
                bottom: 4,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 5,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.72),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    t.codec.toUpperCase(),
                    style: const TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                      letterSpacing: 0.5,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  static String _monogram(String title) {
    final trimmed = title.trim();
    if (trimmed.isEmpty) return '♪';
    return String.fromCharCode(trimmed.runes.first).toUpperCase();
  }

  static List<Color> _gradientForSeed(String seed) {
    var hash = 17;
    for (final code in seed.codeUnits) {
      hash = (hash * 37 + code) & 0x7fffffff;
    }
    const pairs = <List<Color>>[
      [Color(0xFF0E7490), Color(0xFF064E3B)],
      [Color(0xFF4F46E5), Color(0xFF0F766E)],
      [Color(0xFF9D174D), Color(0xFF4C1D95)],
      [Color(0xFFB45309), Color(0xFF7C2D12)],
      [Color(0xFF1D4ED8), Color(0xFF0E7490)],
      [Color(0xFF047857), Color(0xFF1E3A8A)],
    ];
    return pairs[hash % pairs.length];
  }
}

class _FallbackArt extends StatelessWidget {
  const _FallbackArt({
    required this.gradient,
    required this.letter,
    required this.size,
  });

  final List<Color> gradient;
  final String letter;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: gradient,
        ),
      ),
      child: Center(
        child: size >= 120
            ? Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.graphic_eq_rounded,
                    size: size * 0.28,
                    color: Colors.white.withValues(alpha: 0.85),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    letter,
                    style: TextStyle(
                      fontSize: size * 0.18,
                      fontWeight: FontWeight.w800,
                      color: Colors.white.withValues(alpha: 0.9),
                    ),
                  ),
                ],
              )
            : Icon(
                Icons.music_note_rounded,
                size: size * 0.46,
                color: Colors.white.withValues(alpha: 0.88),
              ),
      ),
    );
  }
}
