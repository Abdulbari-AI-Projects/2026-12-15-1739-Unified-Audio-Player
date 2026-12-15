import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' hide RepeatMode;

import '../../core/models/hotkey_config.dart';
import '../../core/models/track.dart';
import '../../state/playback_controller.dart';
import '../../state/providers.dart';
import '../screens/dsp_studio_screen.dart';
import '../screens/home_screen.dart';
import '../screens/library_screen.dart';
import '../screens/playlists_screen.dart';
import '../screens/search_screen.dart';
import '../screens/settings_screen.dart';
import '../screens/stats_screen.dart';
import '../screens/sync_screen.dart';
import '../screens/tools_screen.dart';
import '../theme/sada_theme.dart';
import '../widgets/now_playing_sheet.dart';
import '../widgets/queue_drawer.dart';
import '../widgets/rating_control.dart';
import '../widgets/track_artwork.dart';
import '../widgets/waveform_seekbar.dart';
import 'command_palette.dart';
import 'mini_player_view.dart';

class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key});

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();

  void _openNowPlaying() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => const NowPlayingSheet(),
    );
  }

  void _openCommandPalette() {
    showDialog<void>(
      context: context,
      builder: (_) => const CommandPaletteDialog(),
    );
  }

  void handleHotkeyAction(HotkeyAction action) {
    final services = ref.read(sadaServicesProvider);
    final ctrl = services.playbackController;
    final current = ctrl.state.currentTrack;
    switch (action) {
      case HotkeyAction.rateDislikedSkip:
        if (current != null) ctrl.rateTrack(current.id, SadaRatings.disliked);
      case HotkeyAction.rateLovedOverplayed:
        if (current != null) {
          ctrl.rateTrack(current.id, SadaRatings.lovedOverplayed);
        }
      case HotkeyAction.rateFavorite:
        if (current != null) ctrl.rateTrack(current.id, SadaRatings.favorite);
      case HotkeyAction.playPause:
        ctrl.togglePlayPause();
      case HotkeyAction.nextTrack:
        ctrl.next();
      case HotkeyAction.previousTrack:
        ctrl.previous();
      case HotkeyAction.toggleMiniPlayer:
        ref.read(miniPlayerProvider.notifier).toggle();
      case HotkeyAction.openCommandPalette:
        _openCommandPalette();
    }
  }

  Widget _screenFor(AppNavSection section) => switch (section) {
        AppNavSection.home => const HomeScreen(),
        AppNavSection.library => const LibraryScreen(),
        AppNavSection.playlists => const PlaylistsScreen(),
        AppNavSection.search => const SearchScreen(),
        AppNavSection.dspStudio => const DspStudioScreen(),
        AppNavSection.stats => const StatsScreen(),
        AppNavSection.tools => const ToolsScreen(),
        AppNavSection.sync => const SyncScreen(),
        AppNavSection.settings => SettingsScreen(onHotkeyAction: handleHotkeyAction),
      };

  static IconData _iconFor(AppNavSection section) => switch (section) {
        AppNavSection.home => Icons.home_rounded,
        AppNavSection.library => Icons.library_music_rounded,
        AppNavSection.playlists => Icons.queue_music_rounded,
        AppNavSection.search => Icons.search_rounded,
        AppNavSection.dspStudio => Icons.equalizer_rounded,
        AppNavSection.stats => Icons.insights_rounded,
        AppNavSection.tools => Icons.build_circle_outlined,
        AppNavSection.sync => Icons.cloud_sync_rounded,
        AppNavSection.settings => Icons.settings_rounded,
      };

  void _openMobileMoreSheet(SadaStrings s) {
    const extraSections = [
      AppNavSection.dspStudio,
      AppNavSection.stats,
      AppNavSection.tools,
      AppNavSection.sync,
      AppNavSection.settings,
    ];
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.symmetric(vertical: 8),
          children: [
            for (final sec in extraSections)
              ListTile(
                key: ValueKey('more_nav_${sec.name}'),
                leading: Icon(_iconFor(sec)),
                title: Text(s.navLabel(sec)),
                onTap: () {
                  ref.read(navSectionProvider.notifier).goTo(sec);
                  Navigator.of(ctx).pop();
                },
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isMini = ref.watch(miniPlayerProvider);
    if (isMini) {
      return const MiniPlayerView();
    }

    final s = SadaStrings.of(context);
    final cs = Theme.of(context).colorScheme;
    final services = ref.watch(sadaServicesProvider);
    final section = ref.watch(navSectionProvider);
    final snap = ref.watch(playbackProvider).asData?.value ??
        services.playbackController.state;
    final ctrl = services.playbackController;
    final isDesktop = MediaQuery.sizeOf(context).width >= 840;

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.f8): () =>
            handleHotkeyAction(HotkeyAction.rateDislikedSkip),
        const SingleActivator(LogicalKeyboardKey.f9): () =>
            handleHotkeyAction(HotkeyAction.rateLovedOverplayed),
        const SingleActivator(LogicalKeyboardKey.f10): () =>
            handleHotkeyAction(HotkeyAction.rateFavorite),
        const SingleActivator(LogicalKeyboardKey.keyK, control: true):
            _openCommandPalette,
      },
      child: Scaffold(
        key: _scaffoldKey,
        endDrawer: const QueueDrawer(),
        appBar: PreferredSize(
          preferredSize: const Size.fromHeight(52),
          child: AppBar(
            elevation: 0,
            scrolledUnderElevation: 0,
            titleSpacing: 16,
            title: Row(
              children: [
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [SadaPalette.emerald, SadaPalette.cyanOverplayed],
                    ),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(Icons.graphic_eq_rounded,
                      size: 18, color: Colors.black),
                ),
                const SizedBox(width: 10),
                Flexible(
                  child: Text(
                    '${s.appTitle} · ${s.navLabel(section)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
            actions: [
              IconButton(
                key: const ValueKey('open_palette_btn'),
                tooltip: '${s.t('Command Palette', 'لوحة الأوامر')} (Ctrl+K)',
                icon: const Icon(Icons.terminal_rounded, size: 20),
                onPressed: _openCommandPalette,
              ),
              IconButton(
                key: const ValueKey('shell_lang_toggle'),
                tooltip: s.t('Arabic / English', 'عربي / إنجليزي'),
                icon: const Icon(Icons.translate_rounded, size: 20),
                onPressed: () =>
                    ref.read(localeProvider.notifier).toggleArabicEnglish(),
              ),
              if (isDesktop)
                IconButton(
                  key: const ValueKey('shell_mini_btn'),
                  tooltip: s.t('Mini-Player Mode', 'المشغل المصغر'),
                  icon: const Icon(Icons.picture_in_picture_alt_rounded, size: 20),
                  onPressed: () => ref.read(miniPlayerProvider.notifier).toggle(),
                ),
              IconButton(
                key: const ValueKey('shell_queue_btn'),
                tooltip: s.queueTitle,
                icon: Badge.count(
                  isLabelVisible: snap.queue.isNotEmpty,
                  count: snap.queue.length,
                  child: const Icon(Icons.queue_music_rounded, size: 21),
                ),
                onPressed: () => _scaffoldKey.currentState?.openEndDrawer(),
              ),
              const SizedBox(width: 6),
            ],
          ),
        ),
        body: Stack(
          children: [
            Column(
              children: [
                Expanded(
                  child: Row(
                    children: [
                      if (isDesktop) ...[
                        NavigationRail(
                          extended: MediaQuery.sizeOf(context).width >= 1180,
                          selectedIndex: section.index,
                          onDestinationSelected: (idx) => ref
                              .read(navSectionProvider.notifier)
                              .goTo(AppNavSection.values[idx]),
                          destinations: [
                            for (final sec in AppNavSection.values)
                              NavigationRailDestination(
                                icon: Icon(_iconFor(sec),
                                    key: ValueKey('nav_${sec.name}')),
                                label: Text(s.navLabel(sec)),
                              ),
                          ],
                        ),
                        const VerticalDivider(width: 1),
                      ],
                      Expanded(child: _screenFor(section)),
                    ],
                  ),
                ),
                // Persistent Player Dock (Desktop) or Compact Mini-Bar (Mobile)
                if (isDesktop)
                  _DesktopPlayerDock(
                    snap: snap,
                    onOpenNowPlaying: _openNowPlaying,
                    onOpenQueue: () => _scaffoldKey.currentState?.openEndDrawer(),
                  )
                else
                  _MobileNowPlayingBar(
                    snap: snap,
                    onTapExpand: _openNowPlaying,
                  ),
              ],
            ),

            // Undo 1★ Dislike Toast
            if (snap.undoDislike != null)
              Positioned(
                bottom: isDesktop ? 104 : 74,
                left: 16,
                right: 16,
                child: Center(
                  child: Material(
                    elevation: 6,
                    borderRadius: BorderRadius.circular(14),
                    color: cs.surfaceContainerHighest,
                    child: Container(
                      key: const ValueKey('undo_dislike_toast'),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 10),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                            color: SadaPalette.crimsonDisliked.withValues(alpha: 0.6)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.block_rounded,
                              size: 18, color: SadaPalette.crimsonDisliked),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              s.t(
                                '1★ Disliked & excluded "${snap.undoDislike!.trackTitle}"',
                                'تم استبعاد "${snap.undoDislike!.trackTitle}" (1★)',
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 10),
                          FilledButton(
                            key: const ValueKey('undo_dislike_btn'),
                            onPressed: ctrl.undoLastDislike,
                            child: Text(s.t('Undo', 'تراجع')),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),

            // Transient Status Banner
            if (snap.statusBanner != null && snap.undoDislike == null)
              Positioned(
                top: 8,
                left: 16,
                right: 16,
                child: IgnorePointer(
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 7),
                      decoration: BoxDecoration(
                        color: cs.surfaceContainerHighest.withValues(alpha: 0.94),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: cs.primary.withValues(alpha: 0.5)),
                      ),
                      child: Text(
                        snap.statusBanner!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 12.5, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
        bottomNavigationBar: isDesktop
            ? null
            : NavigationBar(
                selectedIndex: section.index < 4 ? section.index : 4,
                onDestinationSelected: (idx) {
                  if (idx < 4) {
                    ref
                        .read(navSectionProvider.notifier)
                        .goTo(AppNavSection.values[idx]);
                  } else {
                    _openMobileMoreSheet(s);
                  }
                },
                destinations: [
                  NavigationDestination(
                    key: const ValueKey('nav_home'),
                    icon: const Icon(Icons.home_rounded),
                    label: s.navLabel(AppNavSection.home),
                  ),
                  NavigationDestination(
                    key: const ValueKey('nav_library'),
                    icon: const Icon(Icons.library_music_rounded),
                    label: s.navLabel(AppNavSection.library),
                  ),
                  NavigationDestination(
                    key: const ValueKey('nav_playlists'),
                    icon: const Icon(Icons.queue_music_rounded),
                    label: s.navLabel(AppNavSection.playlists),
                  ),
                  NavigationDestination(
                    key: const ValueKey('nav_search'),
                    icon: const Icon(Icons.search_rounded),
                    label: s.navLabel(AppNavSection.search),
                  ),
                  NavigationDestination(
                    key: const ValueKey('nav_more'),
                    icon: const Icon(Icons.apps_rounded),
                    label: s.t('More', 'المزيد'),
                  ),
                ],
              ),
      ),
    );
  }
}

class _DesktopPlayerDock extends ConsumerWidget {
  const _DesktopPlayerDock({
    required this.snap,
    required this.onOpenNowPlaying,
    required this.onOpenQueue,
  });

  final PlaybackSnapshot snap;
  final VoidCallback onOpenNowPlaying;
  final VoidCallback onOpenQueue;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = SadaStrings.of(context);
    final cs = Theme.of(context).colorScheme;
    final ctrl = ref.watch(sadaServicesProvider).playbackController;
    final track = snap.currentTrack;

    return Container(
      height: 88,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        color: cs.surface,
        border: Border(top: BorderSide(color: cs.outline)),
      ),
      child: Row(
        children: [
          // Left: Current Track + Expand
          Expanded(
            flex: 3,
            child: InkWell(
              key: const ValueKey('dock_now_playing_btn'),
              onTap: track == null ? null : onOpenNowPlaying,
              borderRadius: BorderRadius.circular(10),
              child: Row(
                children: [
                  TrackArtworkBox(track: track, size: 54, showCodecBadge: true),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          track?.title ?? s.nothingPlaying,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 13.5,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          track != null
                              ? '${track.displayArtist} · ${track.displayAlbum}'
                              : s.t('Select any track or hit Taste Shuffle',
                                  'اختر أي مقطع أو اضغط خلط الذائقة'),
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
                  if (track != null)
                    RatingTriageBar(
                      track: track,
                      compact: true,
                      onRate: (r) => ctrl.rateTrack(track.id, r),
                    ),
                ],
              ),
            ),
          ),

          // Center: Transport + Waveform Seekbar
          Expanded(
            flex: 4,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        icon: Icon(
                          Icons.shuffle_rounded,
                          size: 18,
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
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.skip_previous_rounded, size: 22),
                        onPressed: ctrl.previous,
                      ),
                      IconButton(
                        key: const ValueKey('dock_play_pause_btn'),
                        visualDensity: VisualDensity.compact,
                        icon: Icon(
                          snap.isPlaying
                              ? Icons.pause_circle_filled_rounded
                              : Icons.play_circle_filled_rounded,
                          size: 32,
                          color: cs.primary,
                        ),
                        onPressed: ctrl.togglePlayPause,
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.skip_next_rounded, size: 22),
                        onPressed: ctrl.next,
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        icon: Icon(
                          snap.repeatMode == RepeatMode.one
                              ? Icons.repeat_one_rounded
                              : Icons.repeat_rounded,
                          size: 18,
                          color: snap.repeatMode == RepeatMode.off
                              ? cs.onSurfaceVariant
                              : cs.primary,
                        ),
                        onPressed: ctrl.cycleRepeatMode,
                      ),
                    ],
                  ),
                  Row(
                    children: [
                      Text(
                        formatDuration(snap.position),
                        style: TextStyle(
                          fontSize: 10.5,
                          color: cs.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: WaveformSeekbar(
                          peaks: snap.waveform.isNotEmpty
                              ? snap.waveform
                              : (track?.waveformPeaks ?? const []),
                          position: snap.position,
                          duration: snap.duration > Duration.zero
                              ? snap.duration
                              : (track?.duration ?? Duration.zero),
                          abLoopA: snap.abLoopA,
                          abLoopB: snap.abLoopB,
                          height: 24,
                          onSeek: ctrl.seek,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        formatDuration(
                          snap.duration > Duration.zero
                              ? snap.duration
                              : (track?.duration ?? Duration.zero),
                        ),
                        style: TextStyle(
                          fontSize: 10.5,
                          color: cs.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),

          // Right: Volume + DSP + Queue
          Expanded(
            flex: 2,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                Icon(
                  snap.volume == 0
                      ? Icons.volume_off_rounded
                      : Icons.volume_up_rounded,
                  size: 18,
                  color: cs.onSurfaceVariant,
                ),
                Flexible(
                  child: Slider(
                    min: 0,
                    max: 100,
                    value: snap.volume.clamp(0, 100),
                    onChanged: ctrl.setVolume,
                  ),
                ),
                IconButton(
                  tooltip: s.t('DSP Studio', 'استوديو الصوت'),
                  icon: const Icon(Icons.equalizer_rounded, size: 19),
                  onPressed: () => ref
                      .read(navSectionProvider.notifier)
                      .goTo(AppNavSection.dspStudio),
                ),
                IconButton(
                  tooltip: s.queueTitle,
                  icon: const Icon(Icons.queue_music_rounded, size: 19),
                  onPressed: onOpenQueue,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MobileNowPlayingBar extends ConsumerWidget {
  const _MobileNowPlayingBar({
    required this.snap,
    required this.onTapExpand,
  });

  final PlaybackSnapshot snap;
  final VoidCallback onTapExpand;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = SadaStrings.of(context);
    final cs = Theme.of(context).colorScheme;
    final ctrl = ref.watch(sadaServicesProvider).playbackController;
    final track = snap.currentTrack;
    if (track == null) return const SizedBox.shrink();

    final totalMs = snap.duration.inMilliseconds > 0
        ? snap.duration.inMilliseconds
        : track.durationMs;
    final progress = totalMs > 0
        ? (snap.position.inMilliseconds / totalMs).clamp(0.0, 1.0)
        : 0.0;

    return InkWell(
      key: const ValueKey('mobile_mini_bar'),
      onTap: onTapExpand,
      child: Container(
        decoration: BoxDecoration(
          color: cs.surface,
          border: Border(top: BorderSide(color: cs.outline)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            LinearProgressIndicator(
              minHeight: 2.5,
              value: progress,
              backgroundColor: cs.surfaceContainerHighest,
              color: cs.primary,
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Row(
                children: [
                  TrackArtworkBox(track: track, size: 40, borderRadius: 8),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          track.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          track.displayArtist,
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
                    tooltip: s.t('1★ Ban', '1★ استبعاد'),
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.thumb_down_rounded,
                        size: 18, color: SadaPalette.crimsonDisliked),
                    onPressed: () =>
                        ctrl.rateTrack(track.id, SadaRatings.disliked),
                  ),
                  IconButton(
                    key: const ValueKey('mobile_play_pause_btn'),
                    visualDensity: VisualDensity.compact,
                    icon: Icon(
                      snap.isPlaying
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                      color: cs.primary,
                    ),
                    onPressed: ctrl.togglePlayPause,
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.skip_next_rounded),
                    onPressed: ctrl.next,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
