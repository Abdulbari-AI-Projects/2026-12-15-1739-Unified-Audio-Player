import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' hide RepeatMode;

import '../../core/audio/lyrics_parser.dart';
import '../../core/models/dsp_settings.dart';
import '../../state/playback_controller.dart';
import '../../state/providers.dart';
import '../theme/sada_theme.dart';
import 'audio_visualizer.dart';
import 'queue_drawer.dart';
import 'rating_control.dart';
import 'tag_editor_dialog.dart';
import 'track_artwork.dart';
import 'waveform_seekbar.dart';

class NowPlayingSheet extends ConsumerStatefulWidget {
  const NowPlayingSheet({super.key});

  @override
  ConsumerState<NowPlayingSheet> createState() => _NowPlayingSheetState();
}

class _NowPlayingSheetState extends ConsumerState<NowPlayingSheet> {
  int _tab = 0; // 0 = Art, 1 = Visualizer, 2 = Synced Lyrics

  @override
  Widget build(BuildContext context) {
    final s = SadaStrings.of(context);
    final cs = Theme.of(context).colorScheme;
    final services = ref.watch(sadaServicesProvider);
    final snap = ref.watch(playbackProvider).asData?.value ??
        services.playbackController.state;
    final ctrl = services.playbackController;
    final track = snap.currentTrack;
    final visMode = ref.watch(visualizerModeProvider);

    final accent = track != null
        ? dynamicAccentForTrack(track.id)
        : SadaPalette.emerald;

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: s.t('Close', 'إغلاق'),
          icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 28),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Column(
          children: [
            Text(
              s.nowPlaying,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
            if (track != null)
              Text(
                '${track.codec.toUpperCase()} · ${track.sampleRate ~/ 1000} kHz · ${track.bitrate} kbps',
                style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
              ),
          ],
        ),
        centerTitle: true,
        actions: [
          if (track != null)
            IconButton(
              tooltip: s.t('Edit Tags & Lyrics', 'تعديل الوسوم والكلمات'),
              icon: const Icon(Icons.edit_outlined),
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => TagEditorDialog(track: track),
              ),
            ),
          IconButton(
            tooltip: s.queueTitle,
            icon: const Icon(Icons.queue_music_rounded),
            onPressed: () => showModalBottomSheet<void>(
              context: context,
              isScrollControlled: true,
              builder: (_) => const SizedBox(height: 520, child: QueueDrawer()),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: track == null
            ? Center(
                child: Text(
                  s.nothingPlaying,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              )
            : SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 760),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        SegmentedButton<int>(
                          segments: [
                            ButtonSegment(
                              value: 0,
                              icon: const Icon(Icons.album_rounded, size: 16),
                              label: Text(s.t('Artwork', 'الغلاف')),
                            ),
                            ButtonSegment(
                              value: 1,
                              icon: const Icon(Icons.graphic_eq_rounded, size: 16),
                              label: Text(s.t('Visualizer', 'الطيف')),
                            ),
                            ButtonSegment(
                              value: 2,
                              icon: const Icon(Icons.lyrics_rounded, size: 16),
                              label: Text(s.t('Lyrics', 'الكلمات')),
                            ),
                          ],
                          selected: {_tab},
                          onSelectionChanged: (sel) =>
                              setState(() => _tab = sel.first),
                        ),
                        const SizedBox(height: 18),
                        if (_tab == 0)
                          Container(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(24),
                              boxShadow: [
                                BoxShadow(
                                  color: accent.withValues(alpha: 0.25),
                                  blurRadius: 36,
                                  spreadRadius: 2,
                                ),
                              ],
                            ),
                            child: TrackArtworkBox(
                              track: track,
                              size: 240,
                              borderRadius: 24,
                              showCodecBadge: true,
                            ),
                          )
                        else if (_tab == 1)
                          Column(
                            children: [
                              AudioVisualizer(
                                fftBands: snap.fftBands,
                                mode: visMode,
                                isPlaying: snap.isPlaying,
                                accent: accent,
                                height: 210,
                              ),
                              const SizedBox(height: 10),
                              Wrap(
                                spacing: 8,
                                children: [
                                  for (final m in VisualizerMode.values)
                                    ChoiceChip(
                                      label: Text(m.name),
                                      selected: visMode == m,
                                      onSelected: (_) => ref
                                          .read(visualizerModeProvider.notifier)
                                          .setMode(m),
                                    ),
                                  Chip(
                                    label: Text(
                                      'LUFS ${snap.loudness.momentaryLufs.toStringAsFixed(1)}',
                                      style: const TextStyle(
                                        fontFeatures: [FontFeature.tabularFigures()],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          )
                        else
                          _LyricsPane(
                            rawLyrics: track.lyricsLrc,
                            positionMs: snap.position.inMilliseconds,
                            onSeek: ctrl.seek,
                          ),
                        const SizedBox(height: 20),
                        Text(
                          track.title,
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                                fontWeight: FontWeight.w800,
                              ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${track.displayArtist} · ${track.displayAlbum}',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: cs.onSurfaceVariant),
                        ),
                        const SizedBox(height: 14),
                        RatingTriageBar(
                          track: track,
                          showFullFiveStars: true,
                          onRate: (r) => ctrl.rateTrack(track.id, r),
                        ),
                        const SizedBox(height: 16),
                        WaveformSeekbar(
                          peaks: snap.waveform.isNotEmpty
                              ? snap.waveform
                              : track.waveformPeaks,
                          position: snap.position,
                          duration: snap.duration > Duration.zero
                              ? snap.duration
                              : track.duration,
                          abLoopA: snap.abLoopA,
                          abLoopB: snap.abLoopB,
                          bookmarks: track.bookmarks,
                          accentColor: accent,
                          height: 48,
                          onSeek: ctrl.seek,
                        ),
                        const SizedBox(height: 4),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              formatDuration(snap.position),
                              style: TextStyle(
                                fontSize: 12,
                                color: cs.onSurfaceVariant,
                                fontFeatures: const [FontFeature.tabularFigures()],
                              ),
                            ),
                            Text(
                              formatDuration(
                                snap.duration > Duration.zero
                                    ? snap.duration
                                    : track.duration,
                              ),
                              style: TextStyle(
                                fontSize: 12,
                                color: cs.onSurfaceVariant,
                                fontFeatures: const [FontFeature.tabularFigures()],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            IconButton(
                              tooltip: s.t('Shuffle', 'تبديل عشوائي'),
                              icon: Icon(
                                Icons.shuffle_rounded,
                                color: snap.shuffleEnabled
                                    ? cs.primary
                                    : cs.onSurfaceVariant,
                              ),
                              onPressed: () => ctrl.setShuffleMode(
                                snap.shuffleMode,
                                enabled: !snap.shuffleEnabled,
                              ),
                            ),
                            IconButton(
                              iconSize: 34,
                              icon: const Icon(Icons.skip_previous_rounded),
                              onPressed: ctrl.previous,
                            ),
                            const SizedBox(width: 8),
                            FilledButton(
                              style: FilledButton.styleFrom(
                                shape: const CircleBorder(),
                                padding: const EdgeInsets.all(18),
                              ),
                              onPressed: ctrl.togglePlayPause,
                              child: Icon(
                                snap.isPlaying
                                    ? Icons.pause_rounded
                                    : Icons.play_arrow_rounded,
                                size: 32,
                              ),
                            ),
                            const SizedBox(width: 8),
                            IconButton(
                              iconSize: 34,
                              icon: const Icon(Icons.skip_next_rounded),
                              onPressed: ctrl.next,
                            ),
                            IconButton(
                              tooltip: s.t('Repeat', 'تكرار'),
                              icon: Icon(
                                snap.repeatMode == RepeatMode.one
                                    ? Icons.repeat_one_rounded
                                    : Icons.repeat_rounded,
                                color: snap.repeatMode == RepeatMode.off
                                    ? cs.onSurfaceVariant
                                    : cs.primary,
                              ),
                              onPressed: ctrl.cycleRepeatMode,
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        // A-B Loop + Bookmark + Sleep Timer controls
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          alignment: WrapAlignment.center,
                          children: [
                            ActionChip(
                              avatar: const Icon(Icons.looks_one_rounded, size: 16),
                              label: Text(
                                snap.abLoopA == null
                                    ? 'Set A'
                                    : 'A: ${formatDuration(snap.abLoopA!)}',
                              ),
                              onPressed: () => ctrl.setAbLoopA(snap.position),
                            ),
                            ActionChip(
                              avatar: const Icon(Icons.looks_two_rounded, size: 16),
                              label: Text(
                                snap.abLoopB == null
                                    ? 'Set B'
                                    : 'B: ${formatDuration(snap.abLoopB!)}',
                              ),
                              onPressed: () => ctrl.setAbLoopB(snap.position),
                            ),
                            if (snap.abLoopA != null || snap.abLoopB != null)
                              ActionChip(
                                avatar: const Icon(Icons.clear_rounded, size: 16),
                                label: Text(s.t('Clear A-B', 'مسح A-B')),
                                onPressed: ctrl.clearAbLoop,
                              ),
                            ActionChip(
                              avatar: const Icon(Icons.bookmark_add_outlined, size: 16),
                              label: Text(s.t('Add Bookmark', 'إضافة علامة')),
                              onPressed: () => ctrl.addBookmarkAtCurrentPosition(),
                            ),
                            PopupMenuButton<Duration>(
                              tooltip: s.t('Sleep Timer', 'مؤقت النوم'),
                              onSelected: (d) => d == Duration.zero
                                  ? ctrl.cancelSleepTimer()
                                  : ctrl.startSleepTimer(d),
                              itemBuilder: (_) => [
                                PopupMenuItem(
                                  value: Duration.zero,
                                  child: Text(s.t('Timer Off', 'إيقاف المؤقت')),
                                ),
                                const PopupMenuItem(
                                  value: Duration(minutes: 15),
                                  child: Text('15 min'),
                                ),
                                const PopupMenuItem(
                                  value: Duration(minutes: 30),
                                  child: Text('30 min'),
                                ),
                                const PopupMenuItem(
                                  value: Duration(minutes: 45),
                                  child: Text('45 min'),
                                ),
                                const PopupMenuItem(
                                  value: Duration(minutes: 60),
                                  child: Text('60 min'),
                                ),
                              ],
                              child: Chip(
                                avatar: const Icon(Icons.bedtime_outlined, size: 16),
                                label: Text(
                                  snap.sleepTimerRemaining != null
                                      ? formatDuration(snap.sleepTimerRemaining!)
                                      : s.t('Sleep Timer', 'مؤقت النوم'),
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (track.bookmarks.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: [
                              for (final bm in track.bookmarks)
                                InputChip(
                                  avatar: const Icon(Icons.bookmark_rounded,
                                      size: 14, color: SadaPalette.amberWarm),
                                  label: Text(
                                    '${bm.label} (${formatDuration(bm.position)})',
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                  onPressed: () => ctrl.seek(bm.position),
                                  onDeleted: () {
                                    final next = track.bookmarks
                                        .where((b) => b.id != bm.id)
                                        .map((b) => b.toJson())
                                        .toList();
                                    services.syncEngine.updateTrackFieldLocal(
                                      track.id,
                                      'bookmarks',
                                      next,
                                    );
                                  },
                                ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
      ),
    );
  }
}

class _LyricsPane extends StatelessWidget {
  const _LyricsPane({
    required this.rawLyrics,
    required this.positionMs,
    required this.onSeek,
  });

  final String rawLyrics;
  final int positionMs;
  final ValueChanged<Duration> onSeek;

  @override
  Widget build(BuildContext context) {
    final s = SadaStrings.of(context);
    final cs = Theme.of(context).colorScheme;
    final parsed = LyricsParser.parse(rawLyrics);
    if (parsed.isEmpty) {
      return Container(
        height: 220,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Text(
          s.t('No lyrics embedded yet. Use Edit Tags to add .lrc lyrics.',
              'لا توجد كلمات مدمجة بعد. استخدم تعديل الوسوم لإضافتها.'),
          textAlign: TextAlign.center,
          style: TextStyle(color: cs.onSurfaceVariant),
        ),
      );
    }

    final activeIdx = parsed.activeIndexAt(positionMs);
    return Container(
      height: 240,
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: cs.outline),
      ),
      child: ListView.builder(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
        itemCount: parsed.lines.length,
        itemBuilder: (context, index) {
          final line = parsed.lines[index];
          final active = index == activeIdx;
          return InkWell(
            onTap: parsed.isSynced ? () => onSeek(line.timestamp) : null,
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 8),
              child: Directionality(
                textDirection:
                    line.isRtl ? TextDirection.rtl : TextDirection.ltr,
                child: Text(
                  line.text,
                  textAlign: line.isRtl ? TextAlign.right : TextAlign.left,
                  style: TextStyle(
                    fontSize: active ? 16 : 14,
                    fontWeight: active ? FontWeight.w800 : FontWeight.w400,
                    color: active ? cs.primary : cs.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
