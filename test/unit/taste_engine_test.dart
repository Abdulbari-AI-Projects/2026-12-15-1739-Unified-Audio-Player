import 'package:flutter_test/flutter_test.dart';
import 'package:sada_audio/core/models/dsp_settings.dart';
import 'package:sada_audio/core/models/stats_models.dart';
import 'package:sada_audio/core/models/track.dart';
import 'package:sada_audio/core/services/taste_engine.dart';

void main() {
  group('TasteEngine rating philosophy', () {
    const engine = TasteEngine(overplayedCooldownDays: 14);
    const now = 1700000000000;
    const dayMs = 86400000;

    final tracks = [
      const Track(
        id: 'fav5',
        contentHash: 'h1',
        title: 'Fav Track',
        artist: 'Artist Alpha',
        genre: 'Nasheed',
        rating: SadaRatings.favorite,
        playCount: 10,
        lastPlayedAtMs: now - dayMs,
        addedAtMs: now,
        modifiedAtMs: now,
      ),
      const Track(
        id: 'over4_recent',
        contentHash: 'h2',
        title: 'Overplayed Recent 4★',
        artist: 'Artist Beta',
        genre: 'Acoustic',
        rating: SadaRatings.lovedOverplayed,
        playCount: 30,
        lastPlayedAtMs: now - 1 * dayMs, // just played
        addedAtMs: now,
        modifiedAtMs: now,
      ),
      const Track(
        id: 'over4_cooled',
        contentHash: 'h3',
        title: 'Ready To Rediscover 4★',
        artist: 'Artist Beta',
        genre: 'Acoustic',
        rating: SadaRatings.lovedOverplayed,
        playCount: 25,
        lastPlayedAtMs: now - 25 * dayMs, // past 14d cooldown!
        addedAtMs: now,
        modifiedAtMs: now,
      ),
      const Track(
        id: 'dis1',
        contentHash: 'h4',
        title: 'Disliked 1★',
        artist: 'Artist Gamma',
        genre: 'Noise',
        rating: SadaRatings.disliked,
        playCount: 1,
        addedAtMs: now,
        modifiedAtMs: now,
      ),
    ];

    test('never treats 4★ Loved·Overplayed as disliked and enforces cooldown + rediscovery',
        () {
      // 1★ always excluded from playable & shuffle queues
      final playable = engine.filterPlayable(tracks);
      expect(playable.any((t) => t.id == 'dis1'), isFalse);

      final shuffled = engine.buildQueue(
        tracks,
        mode: ShuffleMode.tasteWeighted,
        seed: 42,
        nowMs: now,
      );
      expect(shuffled.any((t) => t.id == 'dis1'), isFalse);

      // 4★ has strong positive taste contribution (+0.85)
      expect(engine.tasteAffinityContribution(tracks[1]), equals(0.85));
      expect(engine.tasteAffinityContribution(tracks[3]), lessThan(0));

      // Cooled 4★ weighs much more than recently-played 4★
      final wRecent = engine.shuffleWeight(tracks[1], nowMs: now);
      final wCooled = engine.shuffleWeight(tracks[2], nowMs: now);
      expect(wCooled, greaterThan(wRecent * 4));

      // Rediscovery queue finds 4★ past cooldown first
      final rediscover = engine.rediscoveryQueue(
        tracks,
        nowMs: now,
        onlyReadyAfterCooldown: true,
      );
      expect(rediscover.map((t) => t.id), equals(['over4_cooled']));
    });

    test('Taste DNA boosts Artist Beta from 4★ Loved·Overplayed tracks', () {
      final stats = engine.computeStats(
        allTracks: tracks,
        allEvents: [
          const PlayEvent(
            eventId: 'e1',
            trackId: 'over4_cooled',
            deviceId: 'win-1',
            startedAtMs: now - 25 * dayMs,
            listenedMs: 180000,
            completed: true,
            skippedEarly: false,
          ),
          const PlayEvent(
            eventId: 'e2',
            trackId: 'fav5',
            deviceId: 'android-1',
            startedAtMs: now - dayMs,
            listenedMs: 200000,
            completed: true,
            skippedEarly: false,
          ),
        ],
        nowMs: now,
      );

      expect(stats.favoriteTracks, equals(1));
      expect(stats.lovedOverplayedTracks, equals(2));
      expect(stats.dislikedTracks, equals(1));
      expect(stats.topArtists.any((a) => a.name == 'Artist Beta'), isTrue);
      expect(stats.topArtists.any((a) => a.name == 'Artist Gamma'), isFalse);
    });
  });
}
