import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' hide RepeatMode;

import '../../core/models/track.dart';
import '../../state/providers.dart';
import '../theme/sada_theme.dart';
import '../widgets/track_artwork.dart';

class MiniPlayerView extends ConsumerWidget {
  const MiniPlayerView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = SadaStrings.of(context);
    final cs = Theme.of(context).colorScheme;
    final services = ref.watch(sadaServicesProvider);
    final snap = ref.watch(playbackProvider).asData?.value ??
        services.playbackController.state;
    final ctrl = services.playbackController;
    final track = snap.currentTrack;

    final totalMs = snap.duration.inMilliseconds > 0
        ? snap.duration.inMilliseconds
        : (track?.durationMs ?? 0);
    final progress = totalMs > 0
        ? (snap.position.inMilliseconds / totalMs).clamp(0.0, 1.0)
        : 0.0;

    return Scaffold(
      key: const ValueKey('mini_player_view'),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              // Row 1: Art + Title/Artist + Expand button
              Row(
                children: [
                  TrackArtworkBox(track: track, size: 44, borderRadius: 8),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          track?.title ?? s.nothingPlaying,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          track?.displayArtist ?? s.appTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('mini_expand_btn'),
                    tooltip: s.t('Expand Full Player', 'توسيع المشغل'),
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                    padding: EdgeInsets.zero,
                    icon: const Icon(Icons.open_in_full_rounded, size: 17),
                    onPressed: () =>
                        ref.read(miniPlayerProvider.notifier).setMini(false),
                  ),
                ],
              ),

              // Row 2: Progress bar + timestamps
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: LinearProgressIndicator(
                      minHeight: 4,
                      value: progress,
                      backgroundColor: cs.surfaceContainerHighest,
                      color: cs.primary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        formatDuration(snap.position),
                        style: TextStyle(
                          fontSize: 10,
                          color: cs.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      Text(
                        formatDuration(Duration(milliseconds: totalMs)),
                        style: TextStyle(
                          fontSize: 10,
                          color: cs.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ],
              ),

              // Row 3: Transport + Instant F8/F9/F10 Ratings
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _MiniBtn(
                        icon: Icons.skip_previous_rounded,
                        onPressed: ctrl.previous,
                      ),
                      _MiniBtn(
                        key: const ValueKey('mini_play_pause_btn'),
                        icon: snap.isPlaying
                            ? Icons.pause_circle_filled_rounded
                            : Icons.play_circle_filled_rounded,
                        size: 28,
                        color: cs.primary,
                        onPressed: ctrl.togglePlayPause,
                      ),
                      _MiniBtn(
                        icon: Icons.skip_next_rounded,
                        onPressed: ctrl.next,
                      ),
                    ],
                  ),
                  if (track != null)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _MiniBtn(
                          key: const ValueKey('mini_rate_1_btn'),
                          icon: Icons.thumb_down_rounded,
                          color: track.rating == SadaRatings.disliked
                              ? SadaPalette.crimsonDisliked
                              : cs.onSurfaceVariant,
                          onPressed: () =>
                              ctrl.rateTrack(track.id, SadaRatings.disliked),
                        ),
                        _MiniBtn(
                          key: const ValueKey('mini_rate_4_btn'),
                          icon: Icons.auto_awesome_rounded,
                          color: track.rating == SadaRatings.lovedOverplayed
                              ? SadaPalette.cyanOverplayed
                              : cs.onSurfaceVariant,
                          onPressed: () => ctrl.rateTrack(
                            track.id,
                            SadaRatings.lovedOverplayed,
                          ),
                        ),
                        _MiniBtn(
                          key: const ValueKey('mini_rate_5_btn'),
                          icon: Icons.star_rounded,
                          color: track.rating == SadaRatings.favorite
                              ? SadaPalette.goldFavorite
                              : cs.onSurfaceVariant,
                          onPressed: () =>
                              ctrl.rateTrack(track.id, SadaRatings.favorite),
                        ),
                      ],
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MiniBtn extends StatelessWidget {
  const _MiniBtn({
    super.key,
    required this.icon,
    required this.onPressed,
    this.size = 19,
    this.color,
  });

  final IconData icon;
  final VoidCallback onPressed;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      onPressed: onPressed,
      visualDensity: VisualDensity.compact,
      constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
      padding: EdgeInsets.zero,
      icon: Icon(icon, size: size, color: color),
    );
  }
}
