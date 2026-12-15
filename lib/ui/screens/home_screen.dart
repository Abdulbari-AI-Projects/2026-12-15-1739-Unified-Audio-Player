import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/dsp_settings.dart';
import '../../core/models/track.dart';
import '../../state/providers.dart';
import '../theme/sada_theme.dart';
import '../widgets/rating_control.dart';
import '../widgets/track_artwork.dart';
import '../widgets/track_tile.dart';

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = SadaStrings.of(context);
    final cs = Theme.of(context).colorScheme;
    final services = ref.watch(sadaServicesProvider);
    final allTracks = ref.watch(allTracksProvider);
    final playable = ref.watch(playableTracksProvider);
    final playlists = ref.watch(playlistsProvider);
    final stats = ref.watch(statsSnapshotProvider);
    final syncStatus = ref.watch(syncStatusProvider).asData?.value ??
        services.syncEngine.status;
    final snap = ref.watch(playbackProvider).asData?.value ??
        services.playbackController.state;

    final rediscover = services.tasteEngine
        .rediscoveryQueue(allTracks, onlyReadyAfterCooldown: true);
    final favorites =
        playable.where((t) => t.rating == SadaRatings.favorite).toList();
    final unrated =
        playable.where((t) => t.rating == SadaRatings.unrated).take(5).toList();
    final ctrl = services.playbackController;

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
      children: [
        // Hero Banner
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                cs.primary.withValues(alpha: 0.22),
                SadaPalette.cyanOverplayed.withValues(alpha: 0.14),
                cs.surfaceContainerHighest,
              ],
            ),
            border: Border.all(color: cs.outline),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          s.t('Welcome to Sada (صدى)', 'مرحباً بك في صدى (Sada)'),
                          style: Theme.of(context)
                              .textTheme
                              .headlineSmall
                              ?.copyWith(fontWeight: FontWeight.w800),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          s.t(
                            'Offline-first audiophile studio · ${stats.activeTracks} playable tracks · ${formatBytes(stats.totalStorageBytes)}',
                            'استوديو صوتي يعمل دون إنترنت · ${stats.activeTracks} مقطع جاهز · ${formatBytes(stats.totalStorageBytes)}',
                          ),
                          style: TextStyle(color: cs.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                  ActionChip(
                    avatar: Icon(
                      syncStatus.pendingOutboxCount > 0
                          ? Icons.sync_problem_rounded
                          : Icons.cloud_done_rounded,
                      size: 16,
                      color: cs.primary,
                    ),
                    label: Text(
                      syncStatus.pendingOutboxCount > 0
                          ? s.t('${syncStatus.pendingOutboxCount} pending',
                              '${syncStatus.pendingOutboxCount} بانتظار المزامنة')
                          : s.t('Synced', 'متزامن'),
                    ),
                    onPressed: () =>
                        ref.read(navSectionProvider.notifier).goTo(AppNavSection.sync),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    key: const ValueKey('home_taste_shuffle_btn'),
                    onPressed: playable.isEmpty
                        ? null
                        : () => ctrl.playTracks(
                              playable,
                              shuffle: true,
                              shuffleMode: ShuffleMode.tasteWeighted,
                            ),
                    icon: const Icon(Icons.auto_awesome_rounded, size: 18),
                    label: Text(s.smartShuffle),
                  ),
                  OutlinedButton.icon(
                    key: const ValueKey('home_play_all_btn'),
                    onPressed: playable.isEmpty
                        ? null
                        : () => ctrl.playTracks(playable, shuffle: false),
                    icon: const Icon(Icons.play_arrow_rounded, size: 18),
                    label: Text(s.playAll),
                  ),
                  if (rediscover.isNotEmpty)
                    OutlinedButton.icon(
                      key: const ValueKey('home_rediscover_btn'),
                      onPressed: () =>
                          ctrl.playTracks(rediscover, shuffle: false),
                      icon: const Icon(Icons.history_edu_rounded,
                          size: 18, color: SadaPalette.cyanOverplayed),
                      label: Text(
                        s.t('Rediscover 4★ (${rediscover.length})',
                            'استعادة 4★ (${rediscover.length})'),
                      ),
                    ),
                  OutlinedButton.icon(
                    key: const ValueKey('home_import_library_btn'),
                    onPressed: () =>
                        ref.read(navSectionProvider.notifier).goTo(AppNavSection.tools),
                    icon: const Icon(Icons.folder_open_rounded, size: 18),
                    label: Text(s.t('Scan / Import Audio', 'فحص / استيراد الصوتيات')),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),

        // KPI Strip
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            _MetricCard(
              icon: Icons.star_rounded,
              color: SadaPalette.goldFavorite,
              title: s.t('5★ Favorites', 'مفضلة 5★'),
              value: '${stats.favoriteTracks}',
              onTap: () =>
                  ref.read(navSectionProvider.notifier).goTo(AppNavSection.library),
            ),
            _MetricCard(
              icon: Icons.auto_awesome_rounded,
              color: SadaPalette.cyanOverplayed,
              title: s.t('4★ Loved·Overplayed', 'محبوب·مُشبَع 4★'),
              value: '${stats.lovedOverplayedTracks}',
              onTap: () =>
                  ref.read(navSectionProvider.notifier).goTo(AppNavSection.stats),
            ),
            _MetricCard(
              icon: Icons.headphones_rounded,
              color: SadaPalette.emerald,
              title: s.t('Total Plays (All Devices)', 'إجمالي التشغيل'),
              value: '${stats.totalPlays}',
              onTap: () =>
                  ref.read(navSectionProvider.notifier).goTo(AppNavSection.stats),
            ),
            _MetricCard(
              icon: Icons.block_rounded,
              color: SadaPalette.crimsonDisliked,
              title: s.t('1★ Auto-Excluded', 'مستبعد 1★'),
              value: '${stats.dislikedTracks}',
              onTap: () =>
                  ref.read(navSectionProvider.notifier).goTo(AppNavSection.library),
            ),
          ],
        ),
        const SizedBox(height: 22),

        // Smart Playlists Horizontal Carousel
        _SectionHeader(
          title: s.t('Smart Discovery Mixes', 'قوائم الاكتشاف الذكية'),
          actionLabel: s.t('All Playlists', 'كل القوائم'),
          onAction: () =>
              ref.read(navSectionProvider.notifier).goTo(AppNavSection.playlists),
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 126,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: playlists.length,
            separatorBuilder: (_, _) => const SizedBox(width: 12),
            itemBuilder: (context, index) {
              final pl = playlists[index];
              final trackById = {for (final t in allTracks) t.id: t};
              final matches = pl.kind.name == 'smart' && pl.smartRules != null
                  ? services.smartPlaylistEngine
                      .evaluate(pl.smartRules!, allTracks)
                  : [
                      for (final item in services.db.getPlaylistItems(pl.id))
                        if (trackById[item.trackId] != null &&
                            !trackById[item.trackId]!.isDisliked)
                          trackById[item.trackId]!,
                    ];
              return InkWell(
                onTap: matches.isEmpty
                    ? null
                    : () => ctrl.playTracks(matches, shuffle: false),
                borderRadius: BorderRadius.circular(14),
                child: Container(
                  width: 220,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: cs.surface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: cs.outline),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            pl.kind.name == 'smart'
                                ? Icons.auto_fix_high_rounded
                                : Icons.queue_music_rounded,
                            size: 18,
                            color: cs.primary,
                          ),
                          const Spacer(),
                          Text(
                            '${matches.length}',
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              color: cs.primary,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        pl.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 13.5,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        pl.description,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 22),

        // Ready to Rediscover (4★ Loved·Overplayed)
        if (rediscover.isNotEmpty) ...[
          _SectionHeader(
            title: s.t(
              'Ready to Rediscover · 4★ Loved & Rested',
              'جاهز للاستعادة · 4★ محبوب واستراح',
            ),
            actionLabel: s.t('Play Mix', 'تشغيل'),
            onAction: () => ctrl.playTracks(rediscover, shuffle: false),
          ),
          const SizedBox(height: 8),
          Container(
            decoration: BoxDecoration(
              color: cs.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: SadaPalette.cyanOverplayed.withValues(alpha: 0.4),
              ),
            ),
            padding: const EdgeInsets.all(8),
            child: Column(
              children: [
                for (final t in rediscover.take(4))
                  TrackTile(
                    track: t,
                    isPlayingTrack: snap.currentTrack?.id == t.id,
                    onTapPlay: () => ctrl.playTracks(
                      rediscover,
                      startIndex: rediscover.indexOf(t),
                      shuffle: false,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 20),
        ],

        // 5★ Favorites & Unrated Quick Triage
        if (favorites.isNotEmpty) ...[
          _SectionHeader(
            title: s.t('Pinned 5★ Favorites', 'المفضلات المثبتة 5★'),
            actionLabel: s.t('Play All', 'تشغيل الكل'),
            onAction: () => ctrl.playTracks(favorites, shuffle: false),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              for (final t in favorites.take(6))
                SizedBox(
                  width: 260,
                  child: Card(
                    child: InkWell(
                      onTap: () => ctrl.playTracks(
                        favorites,
                        startIndex: favorites.indexOf(t),
                        shuffle: false,
                      ),
                      borderRadius: BorderRadius.circular(16),
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: Row(
                          children: [
                            TrackArtworkBox(track: t, size: 52, showCodecBadge: true),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    t.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 13,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    t.displayArtist,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: cs.onSurfaceVariant,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  RatingStatusChip(
                                    rating: t.rating,
                                    arabic: s.isArabic,
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 20),
        ],

        if (unrated.isNotEmpty) ...[
          _SectionHeader(
            title: s.t('Quick Taste Triage (Unrated 0★)', 'فرز سريع للمقاطع الجديدة'),
            actionLabel: s.t('Open Library', 'فتح المكتبة'),
            onAction: () =>
                ref.read(navSectionProvider.notifier).goTo(AppNavSection.library),
          ),
          const SizedBox(height: 8),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Column(
                children: [
                  for (final t in unrated)
                    TrackTile(
                      track: t,
                      isPlayingTrack: snap.currentTrack?.id == t.id,
                      onTapPlay: () => ctrl.playTracks(
                        unrated,
                        startIndex: unrated.indexOf(t),
                        shuffle: false,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({
    required this.icon,
    required this.color,
    required this.title,
    required this.value,
    required this.onTap,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SizedBox(
      width: 210,
      child: Card(
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(icon, color: color, size: 22),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        value,
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.w800,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                      ),
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.title,
    required this.actionLabel,
    required this.onAction,
  });

  final String title;
  final String actionLabel;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: Theme.of(context)
                .textTheme
                .titleMedium
                ?.copyWith(fontWeight: FontWeight.w800),
          ),
        ),
        TextButton(onPressed: onAction, child: Text(actionLabel)),
      ],
    );
  }
}
