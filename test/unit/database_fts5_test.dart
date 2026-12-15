import 'package:flutter_test/flutter_test.dart';
import 'package:sada_audio/core/database/sada_database.dart';
import 'package:sada_audio/core/models/stats_models.dart';
import 'package:sada_audio/core/models/track.dart';

void main() {
  group('SadaDatabase & FTS5', () {
    late SadaDatabase db;

    setUp(() {
      db = SadaDatabase.openInMemory();
    });

    tearDown(() {
      db.close();
    });

    test('Arabic tashkeel-insensitive and Latin diacritic-insensitive FTS5 search',
        () {
      const now = 1700000000000;
      db.upsertTracksBatch([
        const Track(
          id: 't1',
          contentHash: 'h1',
          title: 'تِلَاوَةُ الْفَجْرِ',
          artist: 'مَشَارِي رَاشِد',
          album: 'روائع الصباح',
          genre: 'Quran',
          rating: SadaRatings.favorite,
          addedAtMs: now,
          modifiedAtMs: now,
        ),
        const Track(
          id: 't2',
          contentHash: 'h2',
          title: 'Café Acoustic Reverie',
          artist: 'Étude Ensemble',
          album: 'Night Sessions',
          genre: 'Instrumental',
          rating: SadaRatings.lovedOverplayed,
          addedAtMs: now,
          modifiedAtMs: now,
        ),
        const Track(
          id: 't3',
          contentHash: 'h3',
          title: 'Disliked Noise',
          artist: 'Noise',
          rating: SadaRatings.disliked,
          addedAtMs: now,
          modifiedAtMs: now,
        ),
      ]);

      // Search without tashkeel & with Alef variants
      final arRes = db.searchTracks('تلاوة الفجر');
      expect(arRes.map((t) => t.id), equals(['t1']));

      final artistRes = db.searchTracks('مشاري');
      expect(artistRes.map((t) => t.id), equals(['t1']));

      // Latin folded search
      final latinRes = db.searchTracks('cafe etude');
      expect(latinRes.map((t) => t.id), equals(['t2']));

      // Disliked tracks excluded by default, visible when requested
      expect(db.searchTracks('Disliked'), isEmpty);
      expect(
        db.searchTracks('Disliked', includeDisliked: true).map((t) => t.id),
        equals(['t3']),
      );
    });

    test('insertPlayEventIfNew is idempotent and aggregates counts', () {
      const now = 1700000000000;
      db.upsertTrack(
        const Track(
          id: 't1',
          contentHash: 'h1',
          title: 'Song A',
          addedAtMs: now,
          modifiedAtMs: now,
        ),
      );

      const ev1 = PlayEvent(
        eventId: 'ev-1',
        trackId: 't1',
        deviceId: 'win-1',
        startedAtMs: now + 1000,
        listenedMs: 120000,
        completed: true,
        skippedEarly: false,
      );
      const ev2 = PlayEvent(
        eventId: 'ev-2',
        trackId: 't1',
        deviceId: 'android-1',
        startedAtMs: now + 5000,
        listenedMs: 90000,
        completed: true,
        skippedEarly: false,
      );

      expect(db.insertPlayEventIfNew(ev1), isTrue);
      expect(db.insertPlayEventIfNew(ev1), isFalse); // duplicate ignored
      expect(db.insertPlayEventIfNew(ev2), isTrue);

      final track = db.getTrackById('t1')!;
      expect(track.playCount, equals(2));
      expect(track.lastPlayedAtMs, equals(now + 5000));
    });
  });
}
