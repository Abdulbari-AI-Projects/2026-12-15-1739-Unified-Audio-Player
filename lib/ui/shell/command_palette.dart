import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' hide RepeatMode;

import '../../core/models/dsp_settings.dart';
import '../../state/providers.dart';
import '../theme/sada_theme.dart';
import '../widgets/now_playing_sheet.dart';
import '../widgets/smart_playlist_dialog.dart';

class CommandPaletteDialog extends ConsumerStatefulWidget {
  const CommandPaletteDialog({super.key});

  @override
  ConsumerState<CommandPaletteDialog> createState() =>
      _CommandPaletteDialogState();
}

class _CommandPaletteDialogState extends ConsumerState<CommandPaletteDialog> {
  final TextEditingController _query = TextEditingController();

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = SadaStrings.of(context);
    final cs = Theme.of(context).colorScheme;
    final services = ref.watch(sadaServicesProvider);
    final ctrl = services.playbackController;
    final playable = ref.watch(playableTracksProvider);

    final q = _query.text.trim().toLowerCase();
    final actions = <_PaletteEntry>[
      for (final section in AppNavSection.values)
        _PaletteEntry(
          icon: Icons.arrow_forward_rounded,
          title: s.t('Go to ${s.navLabel(section)}',
              'الانتقال إلى ${s.navLabel(section)}'),
          subtitle: s.t('Navigation', 'التنقل'),
          onRun: () {
            ref.read(navSectionProvider.notifier).goTo(section);
            Navigator.of(context).pop();
          },
        ),
      _PaletteEntry(
        icon: Icons.play_arrow_rounded,
        title: s.t('Toggle Play / Pause', 'تشغيل / إيقاف مؤقت'),
        subtitle: s.t('Playback', 'التشغيل'),
        onRun: () {
          ctrl.togglePlayPause();
          Navigator.of(context).pop();
        },
      ),
      _PaletteEntry(
        icon: Icons.auto_awesome_rounded,
        title: s.t('Start Taste-Weighted Shuffle (4★ Cooldown)',
            'بدء خلط الذائقة (راحت 4★)'),
        subtitle: s.t('Smart Shuffle', 'الخلط الذكي'),
        onRun: () {
          if (playable.isNotEmpty) {
            ctrl.playTracks(
              playable,
              shuffle: true,
              shuffleMode: ShuffleMode.tasteWeighted,
            );
          }
          Navigator.of(context).pop();
        },
      ),
      _PaletteEntry(
        icon: Icons.open_in_full_rounded,
        title: s.t('Open Now Playing & Lyrics', 'فتح شاشة التشغيل والكلمات'),
        subtitle: s.t('Player', 'المشغل'),
        onRun: () {
          Navigator.of(context).pop();
          showModalBottomSheet<void>(
            context: context,
            isScrollControlled: true,
            useSafeArea: true,
            builder: (_) => const NowPlayingSheet(),
          );
        },
      ),
      _PaletteEntry(
        icon: Icons.auto_fix_high_rounded,
        title: s.t('Create Smart Playlist', 'إنشاء قائمة ذكية'),
        subtitle: s.t('Playlists', 'القوائم'),
        onRun: () {
          Navigator.of(context).pop();
          showDialog<void>(
            context: context,
            builder: (_) => const SmartPlaylistDialog(),
          );
        },
      ),
      _PaletteEntry(
        icon: Icons.translate_rounded,
        title: s.t('Toggle Arabic RTL / English LTR',
            'تبديل اللغة العربية / الإنجليزية'),
        subtitle: s.t('Interface', 'الواجهة'),
        onRun: () {
          ref.read(localeProvider.notifier).toggleArabicEnglish();
          Navigator.of(context).pop();
        },
      ),
      _PaletteEntry(
        icon: Icons.sync_rounded,
        title: s.t('Sync Library Now', 'مزامنة المكتبة الآن'),
        subtitle: s.t('Cloud CRDT Sync', 'المزامنة السحابية'),
        onRun: () {
          services.syncEngine.syncNow();
          Navigator.of(context).pop();
        },
      ),
    ];

    final filteredActions = q.isEmpty
        ? actions.take(6).toList()
        : actions
            .where((a) =>
                a.title.toLowerCase().contains(q) ||
                a.subtitle.toLowerCase().contains(q))
            .toList();

    final matchingTracks = services.db.searchTracks(
      _query.text,
      includeDisliked: false,
      limit: 8,
    );

    return AlertDialog(
      key: const ValueKey('command_palette_dialog'),
      contentPadding: const EdgeInsets.all(14),
      content: SizedBox(
        width: 520,
        height: 410,
        child: Column(
          children: [
            TextField(
              key: const ValueKey('command_palette_input'),
              controller: _query,
              autofocus: true,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.terminal_rounded),
                hintText: s.t(
                  'Type an action or search any Arabic/English track...',
                  'اكتب أمراً أو ابحث عن أي مقطع صوتي...',
                ),
              ),
            ),
            const SizedBox(height: 10),
            Expanded(
              child: ListView(
                children: [
                  if (filteredActions.isNotEmpty) ...[
                    Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 4),
                      child: Text(
                        s.t('Quick Actions', 'إجراءات سريعة'),
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: cs.primary,
                        ),
                      ),
                    ),
                    for (final act in filteredActions)
                      ListTile(
                        dense: true,
                        leading: Icon(act.icon, size: 18),
                        title: Text(act.title),
                        subtitle: Text(act.subtitle,
                            style: const TextStyle(fontSize: 11)),
                        onTap: act.onRun,
                      ),
                  ],
                  if (matchingTracks.isNotEmpty) ...[
                    Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 6),
                      child: Text(
                        s.t('Tracks', 'المقاطع'),
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: SadaPalette.cyanOverplayed,
                        ),
                      ),
                    ),
                    for (final t in matchingTracks)
                      ListTile(
                        dense: true,
                        leading: const Icon(Icons.music_note_rounded, size: 18),
                        title: Text(t.title,
                            maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text('${t.displayArtist} · ${t.displayAlbum}',
                            maxLines: 1, overflow: TextOverflow.ellipsis),
                        trailing: Text('${t.rating}★'),
                        onTap: () {
                          ctrl.playTracks([t], shuffle: false);
                          Navigator.of(context).pop();
                        },
                      ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PaletteEntry {
  const _PaletteEntry({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onRun,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onRun;
}
