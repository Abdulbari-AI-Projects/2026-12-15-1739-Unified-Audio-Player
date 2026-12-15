import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' hide RepeatMode;
import 'package:uuid/uuid.dart';

import '../../core/models/dsp_settings.dart';
import '../../core/models/playlist.dart';
import '../../state/playback_controller.dart';
import '../../state/providers.dart';
import '../theme/sada_theme.dart';
import 'rating_control.dart';
import 'track_artwork.dart';

class QueueDrawer extends ConsumerWidget {
  const QueueDrawer({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = SadaStrings.of(context);
    final cs = Theme.of(context).colorScheme;
    final services = ref.watch(sadaServicesProvider);
    final snap = ref.watch(playbackProvider).asData?.value ??
        services.playbackController.state;
    final ctrl = services.playbackController;

    return Drawer(
      width: 380,
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
              child: Row(
                children: [
                  Icon(Icons.queue_music_rounded, color: cs.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${s.queueTitle} (${snap.queue.length})',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                  ),
                  if (snap.queue.isNotEmpty)
                    IconButton(
                      tooltip: s.t('Save Queue as Playlist', 'حفظ الطابور كقائمة'),
                      icon: const Icon(Icons.playlist_add_rounded),
                      onPressed: () {
                        final now = DateTime.now().millisecondsSinceEpoch;
                        final plId = const Uuid().v4();
                        services.syncEngine.upsertPlaylistLocal(
                          SadaPlaylist(
                            id: plId,
                            name: s.t('Queue Mix', 'مزيج الطابور'),
                            description: s.t('Saved from playback queue',
                                'محفوظة من قائمة التشغيل'),
                            createdAtMs: now,
                            modifiedAtMs: now,
                          ),
                        );
                        for (final t in snap.queue) {
                          services.syncEngine
                              .addTrackToPlaylistLocal(plId, t.id);
                        }
                        ctrl.showBanner(s.t(
                            'Saved queue as playlist', 'تم حفظ الطابور كقائمة'));
                      },
                    ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final mode in ShuffleMode.values)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          label: Text(
                            switch (mode) {
                              ShuffleMode.standard => s.t('Standard', 'عادي'),
                              ShuffleMode.tasteWeighted =>
                                s.t('Taste 4★ Cool', 'الذائقة'),
                              ShuffleMode.rediscoverOverplayed =>
                                s.t('Rediscover 4★', 'استعادة 4★'),
                              ShuffleMode.discovery => s.t('Discovery', 'اكتشاف'),
                            },
                            style: const TextStyle(fontSize: 11.5),
                          ),
                          selected: snap.shuffleEnabled && snap.shuffleMode == mode,
                          onSelected: (_) =>
                              ctrl.setShuffleMode(mode, enabled: true),
                        ),
                      ),
                    ActionChip(
                      avatar: Icon(
                        snap.repeatMode == RepeatMode.one
                            ? Icons.repeat_one_rounded
                            : Icons.repeat_rounded,
                        size: 16,
                      ),
                      label: Text(snap.repeatMode.name.toUpperCase(),
                          style: const TextStyle(fontSize: 11)),
                      onPressed: ctrl.cycleRepeatMode,
                    ),
                  ],
                ),
              ),
            ),
            const Divider(height: 16),
            Expanded(
              child: snap.queue.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          s.t(
                            'Queue is empty. Tap any track or Smart Playlist to begin listening.',
                            'قائمة التشغيل فارغة. اضغط على أي مقطع للبدء.',
                          ),
                          textAlign: TextAlign.center,
                          style: TextStyle(color: cs.onSurfaceVariant),
                        ),
                      ),
                    )
                  : ReorderableListView.builder(
                      buildDefaultDragHandles: false,
                      itemCount: snap.queue.length,
                      onReorderItem: (oldIndex, newIndex) {
                        ctrl.reorderQueue(oldIndex, newIndex);
                      },
                      itemBuilder: (context, index) {
                        final track = snap.queue[index];
                        final active = index == snap.currentIndex;
                        return ListTile(
                          key: ValueKey('queue_${track.id}_$index'),
                          selected: active,
                          leading: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              ReorderableDragStartListener(
                                index: index,
                                child: Icon(Icons.drag_handle_rounded,
                                    size: 18, color: cs.onSurfaceVariant),
                              ),
                              const SizedBox(width: 6),
                              TrackArtworkBox(track: track, size: 38),
                            ],
                          ),
                          title: Text(
                            track.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight:
                                  active ? FontWeight.w700 : FontWeight.w500,
                              color: active ? cs.primary : cs.onSurface,
                            ),
                          ),
                          subtitle: Row(
                            children: [
                              Flexible(
                                child: Text(
                                  track.displayArtist,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 11),
                                ),
                              ),
                              if (track.rating > 0) ...[
                                const SizedBox(width: 6),
                                RatingStatusChip(
                                    rating: track.rating, arabic: s.isArabic),
                              ],
                            ],
                          ),
                          trailing: IconButton(
                            icon: const Icon(Icons.close_rounded, size: 16),
                            onPressed: () => ctrl.removeFromQueue(index),
                          ),
                          onTap: () => ctrl.playQueueIndex(index),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
