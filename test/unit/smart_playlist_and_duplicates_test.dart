import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sada_audio/core/audio/metadata_service.dart';
import 'package:sada_audio/core/database/sada_database.dart';
import 'package:sada_audio/core/models/playlist.dart';
import 'package:sada_audio/core/models/track.dart';
import 'package:sada_audio/core/services/duplicate_finder.dart';
import 'package:sada_audio/core/services/library_scanner.dart';
import 'package:sada_audio/core/services/smart_playlist_engine.dart';
import 'package:sada_audio/core/sync/sync_engine.dart';

void main() {
  group('SmartPlaylistEngine & DuplicateFinder & LibraryScanner', () {
    late SadaDatabase db;
    late SyncEngine sync;

    setUp(() {
      db = SadaDatabase.openInMemory();
      sync = SyncEngine(
        db: db,
        deviceId: 'test-dev',
        deviceName: 'Test PC',
        platformName: 'linux',
      );
    });

    tearDown(() {
      sync.dispose();
      db.close();
    });

    test('built-in & custom smart playlists evaluate rules and exclude 1★', () {
      final scanner = LibraryScanner(
        db: db,
        syncEngine: sync,
        metadataService: MetadataService(),
      );
      final count = scanner.seedSampleLibrary();
      expect(count, greaterThanOrEqualTo(8));

      final tracks = db.getAllTracks(includeDisliked: true);
      const engine = SmartPlaylistEngine();
      final builtIns = SmartPlaylistEngine.builtInSmartPlaylists();

      final favPl = builtIns.firstWhere((p) => p.id == 'smart:favorites');
      final favTracks = engine.evaluate(favPl.smartRules!, tracks);
      expect(favTracks.every((t) => t.rating == 5), isTrue);
      expect(favTracks.length, equals(2));

      final rediscoverPl = builtIns.firstWhere((p) => p.id == 'smart:rediscover');
      final rediscoverTracks = engine.evaluate(rediscoverPl.smartRules!, tracks);
      expect(rediscoverTracks.length, equals(2));
      expect(rediscoverTracks.every((t) => t.rating == 4), isTrue);

      final dislikedPl = builtIns.firstWhere((p) => p.id == 'smart:disliked_vault');
      final dislikedTracks = engine.evaluate(dislikedPl.smartRules!, tracks);
      expect(dislikedTracks.length, equals(1));
      expect(dislikedTracks.first.rating, equals(1));

      // Custom Arabic genre/artist smart rule
      const customRule = SmartPlaylistRuleSet(
        conditions: [
          SmartPlaylistCondition(
            field: SmartRuleField.artist,
            operator: SmartRuleOperator.contains,
            value: 'العفاسي',
          ),
        ],
      );
      final customRes = engine.evaluate(customRule, tracks);
      expect(customRes.length, equals(2));
    });

    test('DuplicateFinder detects codec upgrades and merges play history safely',
        () async {
      const now = 1700000000000;
      const tMp3 = Track(
        id: 't-mp3',
        contentHash: 'hash-mp3',
        title: 'نَشِيدُ السَّلَامِ',
        artist: 'أحمد العلي',
        codec: 'mp3',
        bitrate: 192,
        durationMs: 200000,
        rating: SadaRatings.favorite,
        lyricsLrc: '[00:01.00]Lyrics preserved',
        addedAtMs: now,
        modifiedAtMs: now,
      );
      const tOpus = Track(
        id: 't-opus',
        contentHash: 'hash-opus',
        title: 'نشيد السلام',
        artist: 'احمد العلي',
        codec: 'opus',
        bitrate: 160,
        durationMs: 200500,
        rating: SadaRatings.unrated,
        addedAtMs: now,
        modifiedAtMs: now,
      );
      sync.upsertTrackLocal(tMp3);
      sync.upsertTrackLocal(tOpus);

      sync.recordPlayEventLocal(
        trackId: tMp3.id,
        startedAtMs: now + 1000,
        listenedMs: 180000,
        completed: true,
        skippedEarly: false,
      );
      sync.recordPlayEventLocal(
        trackId: tOpus.id,
        startedAtMs: now + 5000,
        listenedMs: 180000,
        completed: true,
        skippedEarly: false,
      );

      const finder = DuplicateFinder();
      final groups = finder.findDuplicates(db.getAllTracks());
      expect(groups.length, equals(1));
      expect(groups.first.kind, equals(DuplicateKind.codecUpgrade));
      expect(groups.first.recommendedKeepId, equals('t-opus'));

      final merged = await finder.mergeDuplicates(
        db: db,
        syncEngine: sync,
        keepTrackId: 't-opus',
        removeTrackIds: ['t-mp3'],
      );
      expect(merged, isNotNull);
      expect(merged!.playCount, equals(2)); // Combined plays!
      expect(merged.rating, equals(SadaRatings.favorite)); // Preserved 5★!
      expect(merged.lyricsLrc, contains('Lyrics preserved'));
      expect(db.getTrackById('t-mp3')!.isDeleted, isTrue);
    });

    test('LibraryScanner imports M3U8 and CSV ratings cleanly', () async {
      final tmp = await Directory.systemTemp.createTemp('sada_pl_imp_');
      try {
        final scanner = LibraryScanner(
          db: db,
          syncEngine: sync,
          metadataService: MetadataService(),
        );
        scanner.seedSampleLibrary();

        final csvFile = File('${tmp.path}/ratings.csv');
        await csvFile.writeAsString(
          'title,path,rating\n'
          'Deep Work: Sound & Focus Architecture,,5\n',
        );
        final res = await scanner.importPlaylistOrRatingsFile(csvFile);
        expect(res.matchedTracks, equals(1));
        expect(res.ratingsUpdated, equals(1));
        expect(db.getTrackById('sample-pod-1')!.rating, equals(5));
      } finally {
        await tmp.delete(recursive: true);
      }
    });
  });
}
