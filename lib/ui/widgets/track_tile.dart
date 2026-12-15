import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/database/arabic_normalizer.dart';
import '../../core/models/track.dart';
import '../../state/providers.dart';
import '../theme/sada_theme.dart';
import 'rating_control.dart';
import 'tag_editor_dialog.dart';
import 'track_artwork.dart';

class TrackTile extends ConsumerWidget {
  const TrackTile({
    super.key,
    required this.track,
    required this.onTapPlay,
    this.indexNumber,
    this.isPlayingTrack = false,
    this.compact = false,
    this.showAlbum = true,
    this.trailingExtra,
    this.playlistContextId,
  });

  final Track track;
  final VoidCallback onTapPlay;
  final int? indexNumber;
  final bool isPlayingTrack;
  final bool compact;
  final bool showAlbum;
  final Widget? trailingExtra;
  final String? playlistContextId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = SadaStrings.of(context);
    final cs = Theme.of(context).colorScheme;
    final services = ref.watch(sadaServicesProvider);
    final playlists = ref
        .watch(playlistsProvider)
        .where((p) => !p.isSystemSmart && p.kind.name == 'manual')
        .toList();

    final isTitleRtl = ArabicNormalizer.isRtlText(track.title);
    final isDisliked = track.isDisliked;

    return Material(
      color: isPlayingTrack
          ? cs.primary.withValues(alpha: 0.12)
          : Colors.transparent,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        key: ValueKey('track_tile_${track.id}'),
        onTap: isDisliked
            ? () => services.playbackController.showBanner(
                  s.t(
                    'Track is rated 1★ Disliked — raise rating to play normally',
                    'المقطع مُقيَّم 1★ مستبعد — ارفع التقييم للتشغيل',
                  ),
                )
            : onTapPlay,
        borderRadius: BorderRadius.circular(12),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final isNarrow = compact || constraints.maxWidth < 560;
            return Padding(
              padding: EdgeInsets.symmetric(
                horizontal: isNarrow ? 8 : 12,
                vertical: isNarrow ? 6 : 8,
              ),
              child: Row(
                children: [
                  if (indexNumber != null && !isNarrow) ...[
                    SizedBox(
                      width: 28,
                      child: isPlayingTrack
                          ? Icon(Icons.equalizer_rounded,
                              size: 18, color: cs.primary)
                          : Text(
                              '${indexNumber!}',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 12,
                                color: cs.onSurfaceVariant,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  TrackArtworkBox(
                    track: track,
                    size: isNarrow ? 40 : 46,
                    borderRadius: 9,
                  ),
                  SizedBox(width: isNarrow ? 8 : 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Directionality(
                                textDirection: isTitleRtl
                                    ? TextDirection.rtl
                                    : Directionality.of(context),
                                child: Text(
                                  track.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: isPlayingTrack
                                        ? FontWeight.w700
                                        : FontWeight.w600,
                                    decoration: isDisliked
                                        ? TextDecoration.lineThrough
                                        : null,
                                    color: isDisliked
                                        ? cs.onSurfaceVariant
                                        : (isPlayingTrack
                                            ? cs.primary
                                            : cs.onSurface),
                                  ),
                                ),
                              ),
                            ),
                            if (track.isPinnedOffline) ...[
                              const SizedBox(width: 4),
                              Icon(
                                Icons.offline_pin_rounded,
                                size: 13,
                                color: SadaPalette.emerald,
                              ),
                            ] else if (track.isAvailableOffline) ...[
                              const SizedBox(width: 4),
                              Icon(
                                Icons.download_done_rounded,
                                size: 13,
                                color: cs.onSurfaceVariant,
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          showAlbum && track.album.isNotEmpty
                              ? '${track.displayArtist} · ${track.album}'
                              : track.displayArtist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (!isNarrow) ...[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: cs.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        '${track.codec.toUpperCase()}${track.bitrate > 0 ? ' · ${track.bitrate}k' : ''}',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    RatingStatusChip(rating: track.rating, arabic: s.isArabic),
                    const SizedBox(width: 4),
                  ],
                  RatingTriageBar(
                    track: track,
                    compact: true,
                    onRate: (r) =>
                        services.playbackController.rateTrack(track.id, r),
                  ),
                  if (!isNarrow) ...[
                    const SizedBox(width: 6),
                    SizedBox(
                      width: 44,
                      child: Text(
                        formatDuration(track.duration),
                        textAlign: TextAlign.end,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: cs.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ],
                  ?trailingExtra,
                  SizedBox(
                    width: 30,
                    child: PopupMenuButton<String>(
                      key: ValueKey('track_menu_${track.id}'),
                      tooltip: s.t('More options', 'خيارات إضافية'),
                      padding: EdgeInsets.zero,
                      icon: Icon(Icons.more_vert_rounded,
                          size: 18, color: cs.onSurfaceVariant),
                onSelected: (action) async {
                  switch (action) {
                    case 'play_next':
                      services.playbackController.enqueueNext(track);
                    case 'add_queue':
                      services.playbackController.enqueueEnd(track);
                    case 'pin':
                      await services.cacheManager
                          .setTrackPinned(track.id, !track.isPinnedOffline);
                    case 'edit_tags':
                      if (context.mounted) {
                        await showDialog<void>(
                          context: context,
                          builder: (_) => TagEditorDialog(track: track),
                        );
                      }
                    case 'delete':
                      services.syncEngine.softDeleteTrackLocal(track.id);
                    default:
                      if (action.startsWith('pl:')) {
                        final plId = action.substring(3);
                        services.syncEngine
                            .addTrackToPlaylistLocal(plId, track.id);
                        services.playbackController.showBanner(
                          s.t('Added to playlist', 'تمت الإضافة إلى القائمة'),
                        );
                      }
                  }
                },
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: 'play_next',
                    child: Text(s.t('Play Next', 'تشغيل تالياً')),
                  ),
                  PopupMenuItem(
                    value: 'add_queue',
                    child: Text(s.t('Add to Queue', 'إضافة إلى الطابور')),
                  ),
                  PopupMenuItem(
                    value: 'pin',
                    child: Text(
                      track.isPinnedOffline
                          ? s.t('Unpin Offline Cache', 'إلغاء تثبيت الأوفلاين')
                          : s.t('Pin Offline Forever', 'تثبيت للأوفلاين دائماً'),
                    ),
                  ),
                  PopupMenuItem(
                    value: 'edit_tags',
                    child: Text(s.t('Edit Tags & Lyrics', 'تعديل الوسوم والكلمات')),
                  ),
                  for (final pl in playlists)
                    PopupMenuItem(
                      value: 'pl:${pl.id}',
                      child: Text(s.t('Add to "${pl.name}"', 'إضافة إلى "${pl.name}"')),
                    ),
                  const PopupMenuDivider(),
                  PopupMenuItem(
                    value: 'delete',
                    child: Text(
                      s.t('Delete from Library', 'حذف من المكتبة'),
                      style: const TextStyle(color: SadaPalette.crimsonDisliked),
                    ),
                  ),
                ],
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
