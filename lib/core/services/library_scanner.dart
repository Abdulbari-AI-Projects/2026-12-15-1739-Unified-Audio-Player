import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';
import 'package:xml/xml.dart';

import '../audio/metadata_service.dart';
import '../audio/waveform_service.dart';
import '../database/arabic_normalizer.dart';
import '../database/sada_database.dart';
import '../models/playlist.dart';
import '../models/stats_models.dart';
import '../models/track.dart';
import '../sync/sync_engine.dart';

class ScanProgress {
  const ScanProgress({
    required this.scannedCount,
    required this.importedCount,
    required this.skippedCount,
    required this.currentPath,
  });

  final int scannedCount;
  final int importedCount;
  final int skippedCount;
  final String currentPath;
}

class PlaylistImportResult {
  const PlaylistImportResult({
    required this.playlistName,
    required this.matchedTracks,
    required this.unmatchedEntries,
    required this.ratingsUpdated,
  });

  final String playlistName;
  final int matchedTracks;
  final int unmatchedEntries;
  final int ratingsUpdated;
}

class LibraryScanner {
  LibraryScanner({
    required this.db,
    required this.syncEngine,
    required this.metadataService,
  });

  final SadaDatabase db;
  final SyncEngine syncEngine;
  final MetadataService metadataService;
  static const _uuid = Uuid();

  static const String defaultGoogleDriveAudioNoMusicPath =
      r'G:\My Drive\All my files Google 2\Audio\Audio_No_Music';

  Future<int> scanDirectory(
    Directory root, {
    void Function(ScanProgress progress)? onProgress,
  }) async {
    if (!await root.exists()) return 0;
    var scanned = 0;
    var imported = 0;
    var skipped = 0;

    await for (final entity in root.list(recursive: true, followLinks: false)) {
      if (entity is! File) continue;
      if (!MetadataService.isSupportedAudioFile(entity.path)) continue;
      scanned++;
      onProgress?.call(
        ScanProgress(
          scannedCount: scanned,
          importedCount: imported,
          skippedCount: skipped,
          currentPath: entity.path,
        ),
      );

      final existingByPath = db.getTrackByLocalPath(entity.path);
      final stat = await entity.stat();
      if (existingByPath != null &&
          existingByPath.modifiedAtMs == stat.modified.millisecondsSinceEpoch &&
          existingByPath.fileSize == stat.size) {
        skipped++;
        continue;
      }

      try {
        final extracted = await metadataService.extractFromFile(
          entity,
          existingId: existingByPath?.id,
        );
        final peaks = WaveformService.generateDeterministicPeaks(
          extracted.track.contentHash,
        );
        final track = extracted.track.copyWith(
          waveformPeaks: peaks,
          rating: existingByPath != null && existingByPath.rating > 0
              ? existingByPath.rating
              : extracted.track.rating,
        );
        syncEngine.upsertTrackLocal(track);
        imported++;
      } catch (_) {
        skipped++;
      }
    }
    return imported;
  }

  /// Imports `.m3u` / `.m3u8` / `.xspf` / MusicBee/iTunes `.xml` / `.csv` ratings & playlists.
  Future<PlaylistImportResult> importPlaylistOrRatingsFile(File file) async {
    final ext = p.extension(file.path).toLowerCase();
    final content = await file.readAsString();
    final allTracks = db.getAllTracks(includeDeleted: false, includeDisliked: true);
    final byPath = {
      for (final t in allTracks)
        if (t.localPath.isNotEmpty) p.normalize(t.localPath).toLowerCase(): t,
    };
    final byFileName = {
      for (final t in allTracks)
        if (t.localPath.isNotEmpty) p.basename(t.localPath).toLowerCase(): t,
    };
    final byNormTitle = {
      for (final t in allTracks) ArabicNormalizer.normalize(t.title): t,
    };

    Track? matchRef(String ref, {String? titleHint}) {
      final normPath = p.normalize(ref).toLowerCase();
      if (byPath.containsKey(normPath)) return byPath[normPath];
      final base = p.basename(ref).toLowerCase();
      if (byFileName.containsKey(base)) return byFileName[base];
      if (titleHint != null && titleHint.isNotEmpty) {
        final normT = ArabicNormalizer.normalize(titleHint);
        if (byNormTitle.containsKey(normT)) return byNormTitle[normT];
      }
      final noExt = ArabicNormalizer.normalize(p.basenameWithoutExtension(ref));
      return byNormTitle[noExt];
    }

    final playlistName = p.basenameWithoutExtension(file.path);
    final now = DateTime.now().millisecondsSinceEpoch;
    final playlistId = _uuid.v4();
    var matched = 0;
    var unmatched = 0;
    var ratingsUpdated = 0;
    final matchedTrackIds = <String>[];

    if (ext == '.m3u' || ext == '.m3u8') {
      String? pendingTitle;
      for (final rawLine in content.split(RegExp(r'\r?\n'))) {
        final line = rawLine.trim();
        if (line.isEmpty) continue;
        if (line.startsWith('#EXTINF:')) {
          final comma = line.indexOf(',');
          pendingTitle = comma >= 0 ? line.substring(comma + 1).trim() : null;
          continue;
        }
        if (line.startsWith('#')) continue;
        final m = matchRef(line, titleHint: pendingTitle);
        pendingTitle = null;
        if (m != null) {
          matchedTrackIds.add(m.id);
          matched++;
        } else {
          unmatched++;
        }
      }
    } else if (ext == '.xspf') {
      final doc = XmlDocument.parse(content);
      for (final tr in doc.findAllElements('track')) {
        final loc = tr.getElement('location')?.innerText ?? '';
        final title = tr.getElement('title')?.innerText ?? '';
        final decodedLoc = Uri.tryParse(loc)?.toFilePath() ?? loc;
        final m = matchRef(decodedLoc, titleHint: title);
        if (m != null) {
          matchedTrackIds.add(m.id);
          matched++;
        } else {
          unmatched++;
        }
      }
    } else if (ext == '.csv' || ext == '.json') {
      if (ext == '.json') {
        final decoded = jsonDecode(content);
        if (decoded is List) {
          for (final item in decoded.whereType<Map<String, dynamic>>()) {
            final pathStr = item['path']?.toString() ?? '';
            final title = item['title']?.toString() ?? '';
            final rating = (item['rating'] as num?)?.toInt();
            final m = matchRef(pathStr, titleHint: title);
            if (m != null) {
              matchedTrackIds.add(m.id);
              matched++;
              if (rating != null && rating >= 0 && rating <= 5) {
                syncEngine.updateTrackRatingLocal(m.id, rating);
                ratingsUpdated++;
              }
            } else {
              unmatched++;
            }
          }
        }
      } else {
        final lines = content.split(RegExp(r'\r?\n'));
        for (var i = 0; i < lines.length; i++) {
          final cols = lines[i].split(',').map((s) => s.trim()).toList();
          if (cols.length < 2) continue;
          if (i == 0 && cols[0].toLowerCase().contains('title')) continue;
          final title = cols[0];
          final rating = int.tryParse(cols.last);
          final pathHint = cols.length >= 3 ? cols[1] : '';
          final m = matchRef(pathHint, titleHint: title);
          if (m != null) {
            matchedTrackIds.add(m.id);
            matched++;
            if (rating != null && rating >= 0 && rating <= 5) {
              syncEngine.updateTrackRatingLocal(m.id, rating);
              ratingsUpdated++;
            }
          } else {
            unmatched++;
          }
        }
      }
    } else if (ext == '.xml') {
      // MusicBee / iTunes XML track dictionary parsing
      final doc = XmlDocument.parse(content);
      for (final el in doc.findAllElements('Track')) {
        final pathStr = el.getAttribute('Location') ??
            el.getElement('Location')?.innerText ??
            '';
        final title =
            el.getAttribute('Name') ?? el.getElement('Name')?.innerText ?? '';
        final ratingRaw = int.tryParse(
          el.getAttribute('Rating') ??
              el.getElement('Rating')?.innerText ??
              '',
        );
        final m = matchRef(pathStr, titleHint: title);
        if (m != null) {
          matchedTrackIds.add(m.id);
          matched++;
          if (ratingRaw != null) {
            final stars = ratingRaw > 5 ? (ratingRaw / 20).round() : ratingRaw;
            syncEngine.updateTrackRatingLocal(m.id, stars.clamp(0, 5));
            ratingsUpdated++;
          }
        } else {
          unmatched++;
        }
      }
    }

    if (matchedTrackIds.isNotEmpty) {
      syncEngine.upsertPlaylistLocal(
        SadaPlaylist(
          id: playlistId,
          name: playlistName,
          description: 'Imported from ${p.basename(file.path)}',
          createdAtMs: now,
          modifiedAtMs: now,
        ),
      );
      for (final tid in matchedTrackIds) {
        syncEngine.addTrackToPlaylistLocal(playlistId, tid);
      }
    }

    return PlaylistImportResult(
      playlistName: playlistName,
      matchedTracks: matched,
      unmatchedEntries: unmatched,
      ratingsUpdated: ratingsUpdated,
    );
  }

  String exportPlaylistToM3u8(SadaPlaylist playlist, List<Track> tracks) {
    final buf = StringBuffer()..writeln('#EXTM3U');
    buf.writeln('#PLAYLIST:${playlist.name}');
    for (final t in tracks) {
      final secs = (t.durationMs / 1000).round();
      buf.writeln('#EXTINF:$secs,${t.displayArtist} - ${t.title}');
      buf.writeln(t.localPath.isNotEmpty ? t.localPath : t.remoteKey);
    }
    return buf.toString();
  }

  /// Seeds a curated bilingual Arabic + English audiophile showcase library so
  /// first-run users and automated tests can explore every Sada feature immediately.
  int seedSampleLibrary({int? nowMs}) {
    final existing = db.getAllTracks(includeDeleted: true, includeDisliked: true);
    if (existing.isNotEmpty) return 0;

    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final dayMs = 86400000;

    final samples = <Track>[
      Track(
        id: 'sample-ar-1',
        contentHash: 'sample-hash-ar-1',
        title: 'نَشِيدُ الْفَجْرِ الصَّافِي',
        artist: 'مشاري راشد العفاسي',
        album: 'إشراقة روح',
        genre: 'Nasheed',
        year: 2024,
        trackNumber: 1,
        durationMs: 224000,
        fileSize: 3584000,
        codec: 'opus',
        bitrate: 128,
        sampleRate: 48000,
        rating: SadaRatings.favorite,
        isPinnedOffline: true,
        isCachedOffline: true,
        sourceType: TrackSourceType.sample,
        addedAtMs: now - 30 * dayMs,
        modifiedAtMs: now - 2 * dayMs,
        lastPlayedAtMs: now - 1 * dayMs,
        replayGainTrackDb: -2.4,
        lyricsLrc:
            '[00:01.00]أَشْرَقَ النُّورُ فِي السَّمَاءِ وَغَنَّى الطَّيْرُ\n'
            '[00:05.50]فَجْرُ السَّلَامِ يُنِيرُ الدُّرُوبَ\n'
            '[00:10.00]Golden light rises across the quiet dunes',
        bookmarks: [
          AudioBookmark(
            id: 'bm-1',
            positionMs: 42000,
            label: 'المقطع الهادئ',
            createdAtMs: now - dayMs,
          ),
        ],
        waveformPeaks: WaveformService.generateDeterministicPeaks('sample-ar-1'),
      ),
      Track(
        id: 'sample-en-1',
        contentHash: 'sample-hash-en-1',
        title: 'Horizon of Stillness',
        artist: 'Kareem Al-Mansoor',
        album: 'Obsidian Sessions',
        genre: 'Ambient Acoustic',
        year: 2025,
        trackNumber: 2,
        durationMs: 248000,
        fileSize: 3968000,
        codec: 'opus',
        bitrate: 128,
        sampleRate: 48000,
        rating: SadaRatings.favorite,
        isPinnedOffline: true,
        isCachedOffline: true,
        sourceType: TrackSourceType.sample,
        addedAtMs: now - 28 * dayMs,
        modifiedAtMs: now - 3 * dayMs,
        lastPlayedAtMs: now - 2 * dayMs,
        replayGainTrackDb: -1.8,
        lyricsLrc:
            '[00:00.80]Soft echoes across obsidian glass\n'
            '[00:04.20]Every frequency breathes in space\n'
            '[00:08.50]Stillness carries the melody home',
        waveformPeaks: WaveformService.generateDeterministicPeaks('sample-en-1'),
      ),
      Track(
        id: 'sample-4star-old',
        contentHash: 'sample-hash-4star-old',
        title: 'رِحْلَةُ السَّحَرِ',
        artist: 'أحمد بوخاطر',
        album: 'نسائم',
        genre: 'Nasheed',
        year: 2021,
        trackNumber: 3,
        durationMs: 210000,
        fileSize: 3360000,
        codec: 'opus',
        bitrate: 128,
        sampleRate: 48000,
        rating: SadaRatings.lovedOverplayed, // 4★ past 14-day cooldown -> Rediscover!
        isCachedOffline: true,
        sourceType: TrackSourceType.sample,
        addedAtMs: now - 60 * dayMs,
        modifiedAtMs: now - 25 * dayMs,
        lastPlayedAtMs: now - 24 * dayMs,
        replayGainTrackDb: -3.1,
        lyricsLrc:
            '[00:01.20]نَسَائِمُ اللَّيْلِ تَحْكِي حِكَايَةَ الصَّفَاءِ\n'
            '[00:06.00]ذِكْرَيَاتٌ جَمِيلَةٌ تَعُودُ مِنْ جَدِيدٍ',
        waveformPeaks:
            WaveformService.generateDeterministicPeaks('sample-4star-old'),
      ),
      Track(
        id: 'sample-4star-fresh',
        contentHash: 'sample-hash-4star-fresh',
        title: 'Desert Rain Echoes',
        artist: 'Kareem Al-Mansoor',
        album: 'Obsidian Sessions',
        genre: 'Ambient Acoustic',
        year: 2024,
        trackNumber: 4,
        durationMs: 196000,
        fileSize: 3136000,
        codec: 'opus',
        bitrate: 128,
        sampleRate: 48000,
        rating: SadaRatings.lovedOverplayed, // 4★ played recently -> on cooldown
        isCachedOffline: true,
        sourceType: TrackSourceType.sample,
        addedAtMs: now - 20 * dayMs,
        modifiedAtMs: now - 1 * dayMs,
        lastPlayedAtMs: now - 1 * dayMs,
        replayGainTrackDb: -2.0,
        waveformPeaks:
            WaveformService.generateDeterministicPeaks('sample-4star-fresh'),
      ),
      Track(
        id: 'sample-ar-2',
        contentHash: 'sample-hash-ar-2',
        title: 'تَأَمُّلَاتُ الْمَسَاءِ',
        artist: 'مشاري راشد العفاسي',
        album: 'سكينة',
        genre: 'Spoken & Poetry',
        year: 2023,
        trackNumber: 1,
        durationMs: 265000,
        fileSize: 4240000,
        codec: 'flac',
        bitrate: 890,
        sampleRate: 48000,
        rating: SadaRatings.lovedOverplayed, // 4★ ready for rediscovery (19d ago)
        isCachedOffline: true,
        sourceType: TrackSourceType.sample,
        addedAtMs: now - 45 * dayMs,
        modifiedAtMs: now - 19 * dayMs,
        lastPlayedAtMs: now - 19 * dayMs,
        waveformPeaks: WaveformService.generateDeterministicPeaks('sample-ar-2'),
      ),
      Track(
        id: 'sample-pod-1',
        contentHash: 'sample-hash-pod-1',
        title: 'Deep Work: Sound & Focus Architecture',
        artist: 'Dr. Tariq Al-Nasser',
        album: 'Mindful Engineering',
        genre: 'Podcast',
        year: 2026,
        trackNumber: 1,
        durationMs: 420000,
        fileSize: 5040000,
        codec: 'opus',
        bitrate: 96,
        sampleRate: 48000,
        rating: SadaRatings.good,
        isCachedOffline: true,
        sourceType: TrackSourceType.sample,
        addedAtMs: now - 10 * dayMs,
        modifiedAtMs: now - 5 * dayMs,
        lastPlayedAtMs: now - 4 * dayMs,
        waveformPeaks: WaveformService.generateDeterministicPeaks('sample-pod-1'),
      ),
      Track(
        id: 'sample-unrated-1',
        contentHash: 'sample-hash-unrated-1',
        title: 'قِصَّةُ ضِيَاءٍ',
        artist: 'سلمان العتيبي',
        album: 'محطات',
        genre: 'Spoken & Poetry',
        year: 2025,
        trackNumber: 2,
        durationMs: 185000,
        fileSize: 2960000,
        codec: 'opus',
        bitrate: 128,
        sampleRate: 48000,
        rating: SadaRatings.unrated,
        isCachedOffline: true,
        sourceType: TrackSourceType.sample,
        addedAtMs: now - 2 * dayMs,
        modifiedAtMs: now - 2 * dayMs,
        waveformPeaks:
            WaveformService.generateDeterministicPeaks('sample-unrated-1'),
      ),
      Track(
        id: 'sample-unrated-2',
        contentHash: 'sample-hash-unrated-2',
        title: 'Northern Resonance (24-bit Master)',
        artist: 'Tariq Soundworks',
        album: 'Acoustic Geometry',
        genre: 'Ambient Acoustic',
        year: 2026,
        trackNumber: 5,
        durationMs: 232000,
        fileSize: 18560000,
        codec: 'flac',
        bitrate: 960,
        sampleRate: 96000,
        rating: SadaRatings.unrated,
        isCachedOffline: false,
        sourceType: TrackSourceType.sample,
        addedAtMs: now - 1 * dayMs,
        modifiedAtMs: now - 1 * dayMs,
        waveformPeaks:
            WaveformService.generateDeterministicPeaks('sample-unrated-2'),
      ),
      Track(
        id: 'sample-disliked-1',
        contentHash: 'sample-hash-disliked-1',
        title: 'Harsh Static Test Tone',
        artist: 'Archive Misc',
        album: 'Raw Captures',
        genre: 'Archive',
        year: 2020,
        durationMs: 120000,
        fileSize: 1920000,
        codec: 'mp3',
        bitrate: 128,
        sampleRate: 44100,
        rating: SadaRatings.disliked,
        sourceType: TrackSourceType.sample,
        addedAtMs: now - 50 * dayMs,
        modifiedAtMs: now - 40 * dayMs,
        waveformPeaks:
            WaveformService.generateDeterministicPeaks('sample-disliked-1'),
      ),
    ];

    for (final t in samples) {
      syncEngine.upsertTrackLocal(t);
    }

    // Seed cross-device Windows + Android listening history for realistic combined stats.
    final events = <PlayEvent>[
      PlayEvent(
        eventId: 'seed-ev-1',
        trackId: 'sample-ar-1',
        deviceId: 'win-desktop',
        startedAtMs: now - 3 * dayMs,
        listenedMs: 224000,
        completed: true,
        skippedEarly: false,
      ),
      PlayEvent(
        eventId: 'seed-ev-2',
        trackId: 'sample-ar-1',
        deviceId: 'android-phone',
        startedAtMs: now - 1 * dayMs,
        listenedMs: 220000,
        completed: true,
        skippedEarly: false,
      ),
      PlayEvent(
        eventId: 'seed-ev-3',
        trackId: 'sample-en-1',
        deviceId: 'win-desktop',
        startedAtMs: now - 2 * dayMs,
        listenedMs: 248000,
        completed: true,
        skippedEarly: false,
      ),
      PlayEvent(
        eventId: 'seed-ev-4',
        trackId: 'sample-4star-old',
        deviceId: 'android-phone',
        startedAtMs: now - 24 * dayMs,
        listenedMs: 210000,
        completed: true,
        skippedEarly: false,
      ),
      PlayEvent(
        eventId: 'seed-ev-5',
        trackId: 'sample-4star-fresh',
        deviceId: 'win-desktop',
        startedAtMs: now - 1 * dayMs,
        listenedMs: 195000,
        completed: true,
        skippedEarly: false,
      ),
      PlayEvent(
        eventId: 'seed-ev-6',
        trackId: 'sample-pod-1',
        deviceId: 'android-phone',
        startedAtMs: now - 4 * dayMs,
        listenedMs: 390000,
        completed: true,
        skippedEarly: false,
      ),
      PlayEvent(
        eventId: 'seed-ev-7',
        trackId: 'sample-en-1',
        deviceId: 'android-phone',
        startedAtMs: now - 3600000,
        listenedMs: 240000,
        completed: true,
        skippedEarly: false,
      ),
    ];
    for (final ev in events) {
      db.insertPlayEventIfNew(ev, notify: false);
    }

    // Seed one curated manual playlist.
    final manualPl = SadaPlaylist(
      id: 'pl-evening-focus',
      name: 'Evening Focus Mix',
      description: 'Hand-picked bilingual calm acoustics & reflections',
      createdAtMs: now - 5 * dayMs,
      modifiedAtMs: now - 1 * dayMs,
    );
    syncEngine.upsertPlaylistLocal(manualPl);
    syncEngine.addTrackToPlaylistLocal(manualPl.id, 'sample-ar-1');
    syncEngine.addTrackToPlaylistLocal(manualPl.id, 'sample-en-1');
    syncEngine.addTrackToPlaylistLocal(manualPl.id, 'sample-4star-old');

    db.notifyTables({'tracks', 'playlists', 'play_events'});
    return samples.length;
  }
}
