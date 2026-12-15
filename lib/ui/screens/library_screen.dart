import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../core/models/dsp_settings.dart';
import '../../core/models/track.dart';
import '../../state/providers.dart';
import '../theme/sada_theme.dart';
import '../widgets/track_artwork.dart';
import '../widgets/track_tile.dart';

enum _LibraryFilter { allPlayable, favorites5, loved4, unrated0, disliked1, offline }
enum _LibrarySort { title, artist, ratingDesc, playCountDesc, recent }

class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key});

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabCtrl;
  _LibraryFilter _filter = _LibraryFilter.allPlayable;
  _LibrarySort _sort = _LibrarySort.ratingDesc;
  String? _drillLabel;
  List<Track>? _drillTracks;
  final Set<String> _selectedIds = {};
  bool _multiSelect = false;

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: 5, vsync: this);
  }

  @override
  void dispose() {
    _tabCtrl.dispose();
    super.dispose();
  }

  List<Track> _applyFilterAndSort(List<Track> input) {
    final filtered = input.where((t) {
      return switch (_filter) {
        _LibraryFilter.allPlayable => !t.isDisliked,
        _LibraryFilter.favorites5 => t.rating == SadaRatings.favorite,
        _LibraryFilter.loved4 => t.rating == SadaRatings.lovedOverplayed,
        _LibraryFilter.unrated0 => t.rating == SadaRatings.unrated,
        _LibraryFilter.disliked1 => t.rating == SadaRatings.disliked,
        _LibraryFilter.offline => !t.isDisliked && t.isAvailableOffline,
      };
    }).toList();

    filtered.sort((a, b) {
      return switch (_sort) {
        _LibrarySort.title => a.title.compareTo(b.title),
        _LibrarySort.artist => a.displayArtist.compareTo(b.displayArtist),
        _LibrarySort.ratingDesc => b.rating.compareTo(a.rating),
        _LibrarySort.playCountDesc => b.playCount.compareTo(a.playCount),
        _LibrarySort.recent => b.addedAtMs.compareTo(a.addedAtMs),
      };
    });
    return filtered;
  }

  @override
  Widget build(BuildContext context) {
    final s = SadaStrings.of(context);
    final cs = Theme.of(context).colorScheme;
    final services = ref.watch(sadaServicesProvider);
    final allTracks = ref.watch(allTracksProvider);
    final snap = ref.watch(playbackProvider).asData?.value ??
        services.playbackController.state;
    final ctrl = services.playbackController;
    final isCompact = MediaQuery.sizeOf(context).width < 680;

    final tracks = _drillTracks != null
        ? _drillTracks!
        : _applyFilterAndSort(allTracks);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: SizedBox(
            width: double.infinity,
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_drillLabel != null)
                      IconButton(
                        icon: const Icon(Icons.arrow_back_rounded),
                        onPressed: () => setState(() {
                          _drillLabel = null;
                          _drillTracks = null;
                        }),
                      ),
                    Flexible(
                      child: Text(
                        _drillLabel ??
                            s.t('Music & Audio Library', 'مكتبة الصوتيات'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context)
                            .textTheme
                            .titleLarge
                            ?.copyWith(fontWeight: FontWeight.w800),
                      ),
                    ),
                  ],
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    IconButton(
                      tooltip: s.t('Multi-select batch actions', 'تحديد متعدد'),
                      icon: Icon(
                        _multiSelect
                            ? Icons.checklist_rtl_rounded
                            : Icons.checklist_rounded,
                        color: _multiSelect ? cs.primary : null,
                      ),
                      onPressed: () => setState(() {
                        _multiSelect = !_multiSelect;
                        _selectedIds.clear();
                      }),
                    ),
                    FilledButton.icon(
                      key: const ValueKey('lib_play_all_btn'),
                      onPressed: tracks.where((t) => !t.isDisliked).isEmpty
                          ? null
                          : () => ctrl.playTracks(tracks, shuffle: false),
                      icon: const Icon(Icons.play_arrow_rounded, size: 18),
                      label: Text(s.playAll),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('lib_shuffle_btn'),
                      onPressed: tracks.where((t) => !t.isDisliked).isEmpty
                          ? null
                          : () => ctrl.playTracks(
                                tracks,
                                shuffle: true,
                                shuffleMode: ShuffleMode.tasteWeighted,
                              ),
                      icon: const Icon(Icons.shuffle_rounded, size: 18),
                      label: Text(s.smartShuffle),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        if (_multiSelect)
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: cs.primary.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  s.t('${_selectedIds.length} selected', '${_selectedIds.length} محدد'),
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                ActionChip(
                  label: Text(s.t('Rate 5★', 'تقييم 5★')),
                  onPressed: _selectedIds.isEmpty
                      ? null
                      : () async {
                          for (final id in _selectedIds) {
                            await ctrl.rateTrack(id, SadaRatings.favorite);
                          }
                        },
                ),
                ActionChip(
                  label: Text(s.t('Rate 4★', 'تقييم 4★')),
                  onPressed: _selectedIds.isEmpty
                      ? null
                      : () async {
                          for (final id in _selectedIds) {
                            await ctrl.rateTrack(id, SadaRatings.lovedOverplayed);
                          }
                        },
                ),
                ActionChip(
                  label: Text(s.t('Pin Offline', 'تثبيت أوفلاين')),
                  onPressed: _selectedIds.isEmpty
                      ? null
                      : () async {
                          for (final id in _selectedIds) {
                            await services.cacheManager.setTrackPinned(id, true);
                          }
                        },
                ),
                ActionChip(
                  label: Text(s.t('Ban 1★', 'استبعاد 1★')),
                  onPressed: _selectedIds.isEmpty
                      ? null
                      : () async {
                          for (final id in _selectedIds.toList()) {
                            await ctrl.rateTrack(id, SadaRatings.disliked);
                          }
                          setState(() => _selectedIds.clear());
                        },
                ),
              ],
            ),
          ),
        if (_drillLabel == null)
          TabBar(
            controller: _tabCtrl,
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [
              Tab(text: s.t('Tracks', 'المقاطع')),
              Tab(text: s.t('Albums', 'الألبومات')),
              Tab(text: s.t('Artists', 'الفنانون')),
              Tab(text: s.t('Genres', 'التصنيفات')),
              Tab(text: s.t('Folders', 'المجلدات')),
            ],
          ),
        if (_drillLabel != null)
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.all(12),
              itemCount: tracks.length,
              itemBuilder: (context, index) {
                final t = tracks[index];
                return TrackTile(
                  track: t,
                  indexNumber: index + 1,
                  compact: isCompact,
                  isPlayingTrack: snap.currentTrack?.id == t.id,
                  onTapPlay: () => ctrl.playTracks(
                    tracks,
                    startIndex: index,
                    shuffle: false,
                  ),
                );
              },
            ),
          )
        else
          Expanded(
            child: TabBarView(
              controller: _tabCtrl,
              children: [
                // 1. Tracks Tab
                Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
                      child: SizedBox(
                        width: double.infinity,
                        child: Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            for (final f in _LibraryFilter.values)
                              ChoiceChip(
                                key: ValueKey('lib_filter_${f.name}'),
                                label: Text(
                                  switch (f) {
                                    _LibraryFilter.allPlayable =>
                                      s.t('All Playable', 'كل المتاح'),
                                    _LibraryFilter.favorites5 =>
                                      s.t('5★ Favorites', 'مفضلة 5★'),
                                    _LibraryFilter.loved4 =>
                                      s.t('4★ Loved·Overplayed', 'محبوب 4★'),
                                    _LibraryFilter.unrated0 =>
                                      s.t('Unrated 0★', 'غير مقيم'),
                                    _LibraryFilter.disliked1 =>
                                      s.t('1★ Banned', 'مستبعد 1★'),
                                    _LibraryFilter.offline =>
                                      s.t('Offline Ready', 'متاح أوفلاين'),
                                  },
                                ),
                                selected: _filter == f,
                                onSelected: (_) => setState(() => _filter = f),
                              ),
                            const SizedBox(width: 6),
                            DropdownButton<_LibrarySort>(
                              value: _sort,
                              items: [
                                DropdownMenuItem(
                                  value: _LibrarySort.ratingDesc,
                                  child: Text(s.t('Sort: Rating', 'الترتيب: التقييم')),
                                ),
                                DropdownMenuItem(
                                  value: _LibrarySort.playCountDesc,
                                  child: Text(s.t('Sort: Plays', 'الترتيب: التشغيل')),
                                ),
                                DropdownMenuItem(
                                  value: _LibrarySort.title,
                                  child: Text(s.t('Sort: Title', 'الترتيب: العنوان')),
                                ),
                                DropdownMenuItem(
                                  value: _LibrarySort.artist,
                                  child: Text(s.t('Sort: Artist', 'الترتيب: الفنان')),
                                ),
                                DropdownMenuItem(
                                  value: _LibrarySort.recent,
                                  child: Text(s.t('Sort: Added', 'الترتيب: الأحدث')),
                                ),
                              ],
                              onChanged: (v) {
                                if (v != null) setState(() => _sort = v);
                              },
                            ),
                          ],
                        ),
                      ),
                    ),
                    Expanded(
                      child: tracks.isEmpty
                          ? Center(
                              child: Text(
                                s.t('No tracks match this filter.', 'لا توجد مقاطع مطابقة.'),
                                style: TextStyle(color: cs.onSurfaceVariant),
                              ),
                            )
                          : ListView.builder(
                              padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
                              itemCount: tracks.length,
                              itemBuilder: (context, index) {
                                final t = tracks[index];
                                return Row(
                                  children: [
                                    if (_multiSelect)
                                      Checkbox(
                                        value: _selectedIds.contains(t.id),
                                        onChanged: (checked) => setState(() {
                                          if (checked ?? false) {
                                            _selectedIds.add(t.id);
                                          } else {
                                            _selectedIds.remove(t.id);
                                          }
                                        }),
                                      ),
                                    Expanded(
                                      child: TrackTile(
                                        track: t,
                                        indexNumber: index + 1,
                                        compact: isCompact,
                                        isPlayingTrack:
                                            snap.currentTrack?.id == t.id,
                                        onTapPlay: () => ctrl.playTracks(
                                          tracks,
                                          startIndex: index,
                                          shuffle: false,
                                        ),
                                      ),
                                    ),
                                  ],
                                );
                              },
                            ),
                    ),
                  ],
                ),

                // 2. Albums Tab
                _GroupedGridTab(
                  groups: _groupBy(
                    allTracks.where((t) => !t.isDisliked),
                    (t) => t.displayAlbum,
                  ),
                  icon: Icons.album_rounded,
                  onOpenGroup: (label, list) => setState(() {
                    _drillLabel = label;
                    _drillTracks = list;
                  }),
                ),

                // 3. Artists Tab
                _GroupedGridTab(
                  groups: _groupBy(
                    allTracks.where((t) => !t.isDisliked),
                    (t) => t.displayArtist,
                  ),
                  icon: Icons.person_rounded,
                  onOpenGroup: (label, list) => setState(() {
                    _drillLabel = label;
                    _drillTracks = list;
                  }),
                ),

                // 4. Genres Tab
                _GroupedGridTab(
                  groups: _groupBy(
                    allTracks.where((t) => !t.isDisliked),
                    (t) => t.genre.trim().isEmpty
                        ? s.t('Uncategorized', 'بدون تصنيف')
                        : t.genre.trim(),
                  ),
                  icon: Icons.category_rounded,
                  onOpenGroup: (label, list) => setState(() {
                    _drillLabel = label;
                    _drillTracks = list;
                  }),
                ),

                // 5. Folders Tab
                _GroupedGridTab(
                  groups: _groupBy(
                    allTracks.where((t) => !t.isDisliked),
                    (t) {
                      if (t.localPath.isNotEmpty) {
                        return p.dirname(t.localPath);
                      }
                      if (t.remoteKey.isNotEmpty) {
                        return p.dirname(t.remoteKey);
                      }
                      return s.t('Showcase / Cloud Library', 'مكتبة العرض / السحابة');
                    },
                  ),
                  icon: Icons.folder_rounded,
                  onOpenGroup: (label, list) => setState(() {
                    _drillLabel = label;
                    _drillTracks = list;
                  }),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Map<String, List<Track>> _groupBy(
    Iterable<Track> tracks,
    String Function(Track) keyFn,
  ) {
    final map = <String, List<Track>>{};
    for (final t in tracks) {
      map.putIfAbsent(keyFn(t), () => []).add(t);
    }
    return map;
  }
}

class _GroupedGridTab extends StatelessWidget {
  const _GroupedGridTab({
    required this.groups,
    required this.icon,
    required this.onOpenGroup,
  });

  final Map<String, List<Track>> groups;
  final IconData icon;
  final void Function(String label, List<Track> list) onOpenGroup;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final entries = groups.entries.toList()
      ..sort((a, b) => b.value.length.compareTo(a.value.length));
    if (entries.isEmpty) {
      return const Center(child: Text('No groups yet'));
    }
    return GridView.builder(
      padding: const EdgeInsets.all(16),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 250,
        mainAxisExtent: 112,
        crossAxisSpacing: 12,
        mainAxisSpacing: 12,
      ),
      itemCount: entries.length,
      itemBuilder: (context, index) {
        final e = entries[index];
        return Card(
          child: InkWell(
            onTap: () => onOpenGroup(e.key, e.value),
            borderRadius: BorderRadius.circular(16),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  TrackArtworkBox(track: e.value.first, size: 64, borderRadius: 12),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          e.key,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 13.5,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            Icon(icon, size: 13, color: cs.onSurfaceVariant),
                            const SizedBox(width: 4),
                            Text(
                              '${e.value.length} tracks',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
