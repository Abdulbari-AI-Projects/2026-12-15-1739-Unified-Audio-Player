import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../../core/models/dsp_settings.dart';
import '../../core/models/playlist.dart';
import '../../core/models/track.dart';
import '../../state/providers.dart';
import '../theme/sada_theme.dart';
import '../widgets/smart_playlist_dialog.dart';
import '../widgets/track_tile.dart';

class PlaylistsScreen extends ConsumerStatefulWidget {
  const PlaylistsScreen({super.key});

  @override
  ConsumerState<PlaylistsScreen> createState() => _PlaylistsScreenState();
}

class _PlaylistsScreenState extends ConsumerState<PlaylistsScreen> {
  String _selectedId = 'smart:favorites';

  Future<void> _createManualPlaylist() async {
    final s = SadaStrings.of(context);
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.t('New Manual Playlist', 'قائمة تشغيل جديدة')),
        content: TextField(
          key: const ValueKey('manual_pl_name_field'),
          controller: controller,
          autofocus: true,
          decoration: InputDecoration(
            labelText: s.t('Playlist Name', 'اسم القائمة'),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(s.t('Cancel', 'إلغاء')),
          ),
          FilledButton(
            key: const ValueKey('manual_pl_create_btn'),
            onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
            child: Text(s.t('Create', 'إنشاء')),
          ),
        ],
      ),
    );
    controller.dispose();
    if (name == null || name.isEmpty) return;
    final services = ref.read(sadaServicesProvider);
    final now = DateTime.now().millisecondsSinceEpoch;
    final created = SadaPlaylist(
      id: const Uuid().v4(),
      name: name,
      kind: PlaylistKind.manual,
      createdAtMs: now,
      modifiedAtMs: now,
    );
    services.syncEngine.upsertPlaylistLocal(created);
    setState(() => _selectedId = created.id);
  }

  Future<void> _importPlaylistFile() async {
    final s = SadaStrings.of(context);
    final services = ref.read(sadaServicesProvider);
    final picked = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['m3u', 'm3u8', 'xspf', 'csv', 'xml'],
    );
    if (picked?.path == null) return;
    final res = await services.scanner.importPlaylistOrRatingsFile(
      File(picked!.path!),
    );
    services.playbackController.showBanner(
      s.t(
        'Imported "${res.playlistName}": ${res.matchedTracks} matched, ${res.ratingsUpdated} ratings',
        'تم استيراد "${res.playlistName}": ${res.matchedTracks} مقطع',
      ),
    );
  }

  Future<void> _exportPlaylist(SadaPlaylist pl, List<Track> tracks) async {
    final s = SadaStrings.of(context);
    final services = ref.read(sadaServicesProvider);
    final m3u = services.scanner.exportPlaylistToM3u8(pl, tracks);
    final outFile = File(p.join(services.dataDir.path, '${pl.name}.m3u8'));
    await outFile.writeAsString(m3u);
    services.playbackController.showBanner(
      s.t('Exported M3U8 to ${outFile.path}', 'تم تصدير M3U8 إلى ${outFile.path}'),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = SadaStrings.of(context);
    final cs = Theme.of(context).colorScheme;
    final services = ref.watch(sadaServicesProvider);
    final playlists = ref.watch(playlistsProvider);
    final allTracks = ref.watch(allTracksProvider);
    final snap = ref.watch(playbackProvider).asData?.value ??
        services.playbackController.state;
    final ctrl = services.playbackController;

    final selected = playlists.firstWhere(
      (pl) => pl.id == _selectedId,
      orElse: () => playlists.first,
    );

    final isSmart = selected.kind == PlaylistKind.smart;
    final items = isSmart
        ? const <PlaylistEntry>[]
        : services.db.getPlaylistItems(selected.id);
    final trackMap = {for (final t in allTracks) t.id: t};
    final List<Track> tracks = isSmart && selected.smartRules != null
        ? services.smartPlaylistEngine.evaluate(selected.smartRules!, allTracks)
        : [
            for (final item in items)
              if (trackMap[item.trackId] != null &&
                  !trackMap[item.trackId]!.isDisliked)
                trackMap[item.trackId]!,
          ];

    final isWide = MediaQuery.sizeOf(context).width >= 820;

    final listPane = ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.tonalIcon(
              key: const ValueKey('pl_new_smart_btn'),
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => const SmartPlaylistDialog(),
              ),
              icon: const Icon(Icons.auto_fix_high_rounded, size: 16),
              label: Text(s.t('New Smart', 'ذكية جديدة')),
            ),
            OutlinedButton.icon(
              key: const ValueKey('pl_new_manual_btn'),
              onPressed: _createManualPlaylist,
              icon: const Icon(Icons.playlist_add_rounded, size: 16),
              label: Text(s.t('New Manual', 'يدوية جديدة')),
            ),
            IconButton(
              tooltip: s.t('Import M3U8 / XSPF / CSV', 'استيراد قائمة'),
              icon: const Icon(Icons.file_upload_outlined),
              onPressed: _importPlaylistFile,
            ),
          ],
        ),
        const SizedBox(height: 10),
        for (final pl in playlists)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: ListTile(
              key: ValueKey('pl_item_${pl.id}'),
              selected: pl.id == selected.id,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              leading: Icon(
                pl.kind == PlaylistKind.smart
                    ? Icons.auto_fix_high_rounded
                    : Icons.queue_music_rounded,
                color: pl.id == selected.id ? cs.primary : cs.onSurfaceVariant,
              ),
              title: Text(
                pl.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
              ),
              subtitle: Text(
                pl.isSystemSmart
                    ? s.t('System Smart', 'ذكية مدمجة')
                    : pl.kind == PlaylistKind.smart
                        ? s.t('Custom Smart', 'ذكية مخصصة')
                        : s.t('Manual · Reorderable', 'يدوية'),
                style: const TextStyle(fontSize: 11),
              ),
              onTap: () => setState(() => _selectedId = pl.id),
            ),
          ),
      ],
    );

    final detailPane = Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
          child: SizedBox(
            width: double.infinity,
            child: Wrap(
              spacing: 12,
              runSpacing: 8,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      selected.name,
                      style: Theme.of(context)
                          .textTheme
                          .headlineSmall
                          ?.copyWith(fontWeight: FontWeight.w800),
                    ),
                    if (selected.description.isNotEmpty)
                      Text(
                        selected.description,
                        style:
                            TextStyle(color: cs.onSurfaceVariant, fontSize: 12.5),
                      ),
                  ],
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    FilledButton.icon(
                      key: const ValueKey('pl_play_btn'),
                      onPressed: tracks.isEmpty
                          ? null
                          : () => ctrl.playTracks(tracks, shuffle: false),
                      icon: const Icon(Icons.play_arrow_rounded, size: 18),
                      label: Text('${s.playAll} (${tracks.length})'),
                    ),
                    OutlinedButton.icon(
                      onPressed: tracks.isEmpty
                          ? null
                          : () => ctrl.playTracks(
                                tracks,
                                shuffle: true,
                                shuffleMode: ShuffleMode.tasteWeighted,
                              ),
                      icon: const Icon(Icons.shuffle_rounded, size: 18),
                      label: Text(s.smartShuffle),
                    ),
                    IconButton(
                      tooltip: s.t('Export M3U8', 'تصدير M3U8'),
                      icon: const Icon(Icons.download_outlined),
                      onPressed: tracks.isEmpty
                          ? null
                          : () => _exportPlaylist(selected, tracks),
                    ),
                    if (!selected.isSystemSmart &&
                        selected.kind == PlaylistKind.smart)
                      IconButton(
                        tooltip: s.t('Edit Rules', 'تعديل القواعد'),
                        icon: const Icon(Icons.tune_rounded),
                        onPressed: () => showDialog<void>(
                          context: context,
                          builder: (_) => SmartPlaylistDialog(existing: selected),
                        ),
                      ),
                    if (!selected.isSystemSmart)
                      IconButton(
                        tooltip: s.t('Delete Playlist', 'حذف القائمة'),
                        icon: const Icon(Icons.delete_outline_rounded,
                            color: SadaPalette.crimsonDisliked),
                        onPressed: () {
                          services.syncEngine.deletePlaylistLocal(selected.id);
                          setState(() => _selectedId = 'smart:favorites');
                        },
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: tracks.isEmpty
              ? Center(
                  child: Text(
                    s.t('No tracks in this playlist yet.', 'لا توجد مقاطع في هذه القائمة.'),
                    style: TextStyle(color: cs.onSurfaceVariant),
                  ),
                )
              : isSmart
                  ? ListView.builder(
                      padding: const EdgeInsets.all(12),
                      itemCount: tracks.length,
                      itemBuilder: (context, index) {
                        final t = tracks[index];
                        return TrackTile(
                          track: t,
                          indexNumber: index + 1,
                          isPlayingTrack: snap.currentTrack?.id == t.id,
                          onTapPlay: () => ctrl.playTracks(
                            tracks,
                            startIndex: index,
                            shuffle: false,
                          ),
                        );
                      },
                    )
                  : ReorderableListView.builder(
                      padding: const EdgeInsets.all(12),
                      buildDefaultDragHandles: false,
                      itemCount: items.length,
                      onReorderItem: (oldIndex, newIndex) {
                        services.syncEngine.reorderPlaylistItemLocal(
                          selected.id,
                          oldIndex,
                          newIndex,
                        );
                      },
                      itemBuilder: (context, index) {
                        final item = items[index];
                        final t = trackMap[item.trackId];
                        if (t == null) {
                          return SizedBox.shrink(key: ValueKey('empty_${item.id}'));
                        }
                        return Row(
                          key: ValueKey('pl_entry_${item.id}'),
                          children: [
                            ReorderableDragStartListener(
                              index: index,
                              child: Icon(Icons.drag_handle_rounded,
                                  color: cs.onSurfaceVariant),
                            ),
                            Expanded(
                              child: TrackTile(
                                track: t,
                                indexNumber: index + 1,
                                isPlayingTrack: snap.currentTrack?.id == t.id,
                                onTapPlay: () => ctrl.playTracks(
                                  tracks,
                                  startIndex: index,
                                  shuffle: false,
                                ),
                                trailingExtra: IconButton(
                                  icon: const Icon(Icons.remove_circle_outline,
                                      size: 18),
                                  onPressed: () => services.syncEngine
                                      .removePlaylistItemLocal(item.id),
                                ),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
        ),
      ],
    );

    if (isWide) {
      return Row(
        children: [
          SizedBox(width: 290, child: listPane),
          const VerticalDivider(width: 1),
          Expanded(child: detailPane),
        ],
      );
    }
    return Column(
      children: [
        SizedBox(height: 190, child: listPane),
        const Divider(height: 1),
        Expanded(child: detailPane),
      ],
    );
  }
}
