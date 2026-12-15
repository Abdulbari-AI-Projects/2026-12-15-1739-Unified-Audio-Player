import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../core/audio/audio_converter_service.dart';
import '../../core/services/duplicate_finder.dart';
import '../../core/services/library_scanner.dart';
import '../../state/providers.dart';
import '../theme/sada_theme.dart';

class ToolsScreen extends ConsumerStatefulWidget {
  const ToolsScreen({super.key});

  @override
  ConsumerState<ToolsScreen> createState() => _ToolsScreenState();
}

class _ToolsScreenState extends ConsumerState<ToolsScreen> {
  final TextEditingController _folderCtrl = TextEditingController(
    text: LibraryScanner.defaultGoogleDriveAudioNoMusicPath,
  );
  bool _scanning = false;
  ScanProgress? _scanProgress;
  String _toolStatus = '';
  List<DuplicateGroup> _duplicates = const [];
  bool _ffmpegAvailable = false;
  TargetAudioCodec _targetCodec = TargetAudioCodec.opus;
  int _targetBitrate = 128;
  ConversionProgress? _convProgress;
  bool _converting = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final services = ref.read(sadaServicesProvider);
      final avail = await services.converterService.isFfmpegAvailable();
      if (mounted) setState(() => _ffmpegAvailable = avail);
    });
  }

  @override
  void dispose() {
    _folderCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickFolder() async {
    final uri = await FilePicker.pickDirectory();
    if (uri == null) return;
    setState(() {
      _folderCtrl.text = uri.scheme == 'file' ? uri.toFilePath() : uri.toString();
    });
  }

  Future<void> _scanFolder() async {
    final s = SadaStrings.of(context);
    final path = _folderCtrl.text.trim();
    if (path.isEmpty) return;
    setState(() {
      _scanning = true;
      _scanProgress = null;
    });
    final services = ref.read(sadaServicesProvider);
    final imported = await services.scanner.scanDirectory(
      Directory(path),
      onProgress: (prog) {
        if (mounted) setState(() => _scanProgress = prog);
      },
    );
    if (mounted) {
      setState(() {
        _scanning = false;
        _toolStatus = s.t(
          'Scanned "$path": imported/updated $imported audio files.',
          'تم فحص "$path": استيراد $imported ملف صوتي.',
        );
      });
    }
  }

  Future<void> _importPlaylistsAndRatings() async {
    final s = SadaStrings.of(context);
    final picked = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['m3u', 'm3u8', 'xspf', 'csv', 'xml'],
    );
    if (picked?.path == null) return;
    final services = ref.read(sadaServicesProvider);
    final res = await services.scanner.importPlaylistOrRatingsFile(
      File(picked!.path!),
    );
    setState(() {
      _toolStatus = s.t(
        'Imported "${res.playlistName}": ${res.matchedTracks} matched, ${res.unmatchedEntries} unmatched, ${res.ratingsUpdated} ratings applied.',
        'تم استيراد "${res.playlistName}": ${res.matchedTracks} متطابق، ${res.ratingsUpdated} تقييم.',
      );
    });
  }

  void _scanDuplicates() {
    final s = SadaStrings.of(context);
    final services = ref.read(sadaServicesProvider);
    final all = ref.read(allTracksProvider);
    final found = services.duplicateFinder.findDuplicates(all);
    setState(() {
      _duplicates = found;
      _toolStatus = s.t(
        'Found ${found.length} duplicate groups across ${all.length} tracks.',
        'تم العثور على ${found.length} مجموعة مكررة.',
      );
    });
  }

  Future<void> _mergeGroup(DuplicateGroup group) async {
    final s = SadaStrings.of(context);
    final services = ref.read(sadaServicesProvider);
    final removeIds = group.tracks
        .where((t) => t.id != group.recommendedKeepId)
        .map((t) => t.id)
        .toList();
    await services.duplicateFinder.mergeDuplicates(
      db: services.db,
      syncEngine: services.syncEngine,
      keepTrackId: group.recommendedKeepId,
      removeTrackIds: removeIds,
    );
    _scanDuplicates();
    setState(() {
      _toolStatus = s.t(
        'Merged ${removeIds.length} duplicate(s) safely while preserving play history & playlists.',
        'تم دمج ${removeIds.length} نسخة مكررة مع الحفاظ على سجل الاستماع والقوائم.',
      );
    });
  }

  Future<void> _convertPlayableLocal() async {
    final s = SadaStrings.of(context);
    final services = ref.read(sadaServicesProvider);
    final locals = ref
        .read(playableTracksProvider)
        .where((t) => t.hasLocalPlayableFile && File(t.localPath).existsSync())
        .toList();
    if (locals.isEmpty) {
      setState(() {
        _toolStatus = s.t(
          'No local audio files found in library to convert.',
          'لا توجد ملفات صوتية محلية للتحويل.',
        );
      });
      return;
    }
    setState(() {
      _converting = true;
      _convProgress = null;
    });
    final outDir = Directory(p.join(services.dataDir.path, 'converted'));
    final outputs = await services.converterService.convertBatch(
      tracks: locals,
      outputDir: outDir,
      targetCodec: _targetCodec,
      bitrateKbps: _targetBitrate,
      onProgress: (p) {
        if (mounted) setState(() => _convProgress = p);
      },
    );
    if (mounted) {
      setState(() {
        _converting = false;
        _toolStatus = s.t(
          'Converted ${outputs.length} file(s) to ${_targetCodec.label} in ${outDir.path}',
          'تم تحويل ${outputs.length} ملف إلى ${_targetCodec.label}',
        );
      });
    }
  }

  Future<void> _exportJsonBackup() async {
    final s = SadaStrings.of(context);
    final services = ref.read(sadaServicesProvider);
    final payload = {
      'exportedAtMs': DateTime.now().millisecondsSinceEpoch,
      'tracks': services.db
          .getAllTracks(includeDeleted: false, includeDisliked: true)
          .map((t) => t.toSyncMetadataMap())
          .toList(),
      'playlists': services.db
          .getAllPlaylists(includeDeleted: false)
          .map((pl) => {
                'id': pl.id,
                'name': pl.name,
                'kind': pl.kind.name,
                'smartRules': pl.smartRules?.toJson(),
              })
          .toList(),
      'playEvents': services.db
          .getAllPlayEvents()
          .map((e) => e.toJson())
          .toList(),
    };
    final file = File(p.join(services.dataDir.path, 'sada_backup.json'));
    await file.writeAsString(const JsonEncoder.withIndent('  ').convert(payload));
    setState(() {
      _toolStatus = s.t(
        'Saved library JSON backup to ${file.path}',
        'تم حفظ نسخة احتياطية JSON في ${file.path}',
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = SadaStrings.of(context);
    final cs = Theme.of(context).colorScheme;
    final services = ref.watch(sadaServicesProvider);

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
      children: [
        Text(
          s.t('Library Scanner, Importer & Audiophile Tools',
              'أدوات المكتبة والفحص والاستيراد والتحويل'),
          style: Theme.of(context)
              .textTheme
              .titleLarge
              ?.copyWith(fontWeight: FontWeight.w800),
        ),
        if (_toolStatus.isNotEmpty) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: cs.primary.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: cs.primary.withValues(alpha: 0.4)),
            ),
            child: Text(_toolStatus, style: const TextStyle(fontWeight: FontWeight.w600)),
          ),
        ],
        const SizedBox(height: 16),

        // Folder Scanner & Drive Import
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  s.t('Scan Local or Google Drive Audio Folder',
                      'فحص مجلد صوتي محلي أو مجلد Google Drive'),
                  style: Theme.of(context)
                      .textTheme
                      .titleSmall
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 6),
                Text(
                  s.t(
                    r'Pre-configured for your library at G:\My Drive\All my files Google 2\Audio\Audio_No_Music (~4.1 GB .opus) or any local folder.',
                    'مهيأ لمجلدك الشخصي على Google Drive أو أي مجلد محلي.',
                  ),
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _folderCtrl,
                  decoration: InputDecoration(
                    labelText: s.t('Audio Folder Path', 'مسار المجلد'),
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: _pickFolder,
                      icon: const Icon(Icons.folder_open_rounded, size: 18),
                      label: Text(s.t('Browse', 'استعراض')),
                    ),
                    FilledButton.icon(
                      key: const ValueKey('tools_scan_folder_btn'),
                      onPressed: _scanning ? null : _scanFolder,
                      icon: const Icon(Icons.radar_rounded, size: 18),
                      label: Text(_scanning
                          ? s.t('Scanning...', 'جاري الفحص...')
                          : s.t('Scan', 'فحص')),
                    ),
                  ],
                ),
                if (_scanProgress != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    'Scanned ${_scanProgress!.scannedCount} · Imported ${_scanProgress!.importedCount} · ${_scanProgress!.currentPath}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant),
                  ),
                ],
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: _importPlaylistsAndRatings,
                      icon: const Icon(Icons.playlist_add_check_rounded, size: 18),
                      label: Text(
                        s.t('Import M3U / XSPF / CSV / XML Ratings',
                            'استيراد القوائم والتقييمات'),
                      ),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('tools_backup_btn'),
                      onPressed: _exportJsonBackup,
                      icon: const Icon(Icons.save_alt_rounded, size: 18),
                      label: Text(
                        s.t('Export JSON Library Backup',
                            'تصدير نسخة احتياطية JSON'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),

        // Duplicate Finder & Merger
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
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
                            s.t('Duplicate Finder & History-Safe Merger',
                                'مكتشف التكرارات والدمج الآمن'),
                            style: Theme.of(context)
                                .textTheme
                                .titleSmall
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                          Text(
                            s.t(
                              'Detects exact SHA-256 copies and codec upgrades (keeps FLAC/Opus over MP3 without losing plays or playlists).',
                              'يكتشف التطابق التام أو النسخ ذات الصيغة الأعلى دون خسارة عدد مرات التشغيل أو القوائم.',
                            ),
                            style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                    FilledButton.tonalIcon(
                      key: const ValueKey('tools_find_dupes_btn'),
                      onPressed: _scanDuplicates,
                      icon: const Icon(Icons.find_replace_rounded, size: 18),
                      label: Text(s.t('Scan Duplicates', 'فحص التكرارات')),
                    ),
                  ],
                ),
                if (_duplicates.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  for (final group in _duplicates)
                    Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: cs.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  group.reason,
                                  style: const TextStyle(fontWeight: FontWeight.w700),
                                ),
                              ),
                              FilledButton(
                                key: ValueKey('merge_dupe_${group.groupId}'),
                                onPressed: () => _mergeGroup(group),
                                child: Text(s.t('Merge & Keep Best', 'دمج وحفظ الأفضل')),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          for (final t in group.tracks)
                            Text(
                              '${t.id == group.recommendedKeepId ? '★ KEEP' : '• Merge'} · ${t.title} (${t.codec.toUpperCase()} ${t.bitrate}k · ${t.rating}★ · ${t.playCount} plays)',
                              style: TextStyle(
                                fontSize: 12,
                                color: t.id == group.recommendedKeepId
                                    ? cs.primary
                                    : cs.onSurfaceVariant,
                              ),
                            ),
                        ],
                      ),
                    ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),

        // Batch Audio Converter
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        s.t('Batch Audio Transcoder (FFmpeg)',
                            'محول الصيغ الدفعي (FFmpeg)'),
                        style: Theme.of(context)
                            .textTheme
                            .titleSmall
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                    ),
                    Chip(
                      label: Text(
                        _ffmpegAvailable
                            ? s.t('FFmpeg Ready', 'FFmpeg جاهز')
                            : s.t('FFmpeg Not Found', 'FFmpeg غير مثبت'),
                        style: TextStyle(
                          fontSize: 11,
                          color: _ffmpegAvailable
                              ? SadaPalette.emerald
                              : SadaPalette.amberWarm,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    DropdownButton<TargetAudioCodec>(
                      value: _targetCodec,
                      items: [
                        for (final c in TargetAudioCodec.values)
                          DropdownMenuItem(value: c, child: Text(c.label)),
                      ],
                      onChanged: (v) {
                        if (v != null) {
                          setState(() {
                            _targetCodec = v;
                            if (v.defaultBitrateKbps > 0) {
                              _targetBitrate = v.defaultBitrateKbps;
                            }
                          });
                        }
                      },
                    ),
                    if (_targetCodec != TargetAudioCodec.flac)
                      DropdownButton<int>(
                        value: _targetBitrate,
                        items: const [
                          DropdownMenuItem(value: 96, child: Text('96 kbps')),
                          DropdownMenuItem(value: 128, child: Text('128 kbps')),
                          DropdownMenuItem(value: 192, child: Text('192 kbps')),
                          DropdownMenuItem(value: 256, child: Text('256 kbps')),
                          DropdownMenuItem(value: 320, child: Text('320 kbps')),
                        ],
                        onChanged: (v) {
                          if (v != null) setState(() => _targetBitrate = v);
                        },
                      ),
                    FilledButton.icon(
                      onPressed: (!_ffmpegAvailable || _converting)
                          ? null
                          : _convertPlayableLocal,
                      icon: const Icon(Icons.transform_rounded, size: 18),
                      label: Text(s.t('Convert Local Library', 'تحويل المكتبة المحلية')),
                    ),
                    if (_converting)
                      TextButton(
                        onPressed: () => services.converterService.cancel(),
                        child: Text(s.t('Cancel', 'إلغاء')),
                      ),
                  ],
                ),
                if (_convProgress != null) ...[
                  const SizedBox(height: 10),
                  LinearProgressIndicator(value: _convProgress!.fraction),
                  const SizedBox(height: 4),
                  Text(
                    '${_convProgress!.completedCount}/${_convProgress!.totalCount} · ${_convProgress!.currentTitle}',
                    style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}
