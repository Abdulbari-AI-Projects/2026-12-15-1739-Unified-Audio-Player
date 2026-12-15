import 'dart:math' as math;

import '../models/dsp_settings.dart';
import '../models/stats_models.dart';
import '../models/track.dart';

/// Core personalization & analytics engine honoring Sada's rating philosophy:
/// - `5★`: Favorites — strongest positive taste signal (+1.0) & highest shuffle weight (2.6).
/// - `4★`: Loved · Overplayed — ALWAYS a strong positive taste signal (+0.85), NEVER disliked!
///         Applies a temporal recency cooldown in Smart Shuffle so overplayed gems get breathing
///         room immediately after playback and smoothly rise in priority again as days pass.
/// - `3★`: Good — positive (+0.30, weight 1.0).
/// - `2★`: Meh — low rotation (+0.05, weight 0.45).
/// - `0★`: Unrated — slight discovery boost (1.25).
/// - `1★`: Disliked — strictly excluded from normal playback, queues, shuffle, and radio.
class TasteEngine {
  const TasteEngine({this.overplayedCooldownDays = 14});

  final int overplayedCooldownDays;

  List<Track> filterPlayable(List<Track> tracks) =>
      tracks.where((t) => !t.isDeleted && !t.isDisliked).toList();

  /// Computes a track's taste-weighted shuffle score at [nowMs].
  double shuffleWeight(Track track, {required int nowMs}) {
    if (track.isDeleted || track.isDisliked) return 0.0;
    return switch (track.rating) {
      SadaRatings.favorite => 2.6,
      SadaRatings.lovedOverplayed => _overplayedWeight(track, nowMs),
      SadaRatings.good => 1.0,
      SadaRatings.meh => 0.45,
      _ => 1.25, // Unrated discovery
    };
  }

  double _overplayedWeight(Track track, int nowMs) {
    final last = track.lastPlayedAtMs;
    if (last == null || last <= 0) return 2.1; // Never played yet -> ready!
    final daysSince = math.max(0.0, (nowMs - last) / 86400000.0);
    final cooldown = math.max(1, overplayedCooldownDays).toDouble();
    final recovery = (daysSince / cooldown).clamp(0.0, 1.0);
    // Ranges smoothly from 0.25 (just played) up to 2.15 (fully cooled down).
    return 0.25 + 1.90 * recovery;
  }

  /// Positive affinity contribution used for Artist/Genre Taste DNA.
  /// Crucially treats BOTH 5★ and 4★ (Loved·Overplayed) as strong positive signals!
  double tasteAffinityContribution(Track track) {
    if (track.isDeleted) return 0.0;
    return switch (track.rating) {
      SadaRatings.favorite => 1.0,
      SadaRatings.lovedOverplayed => 0.85,
      SadaRatings.good => 0.30,
      SadaRatings.meh => 0.05,
      SadaRatings.disliked => -0.75,
      _ => 0.15,
    };
  }

  /// Returns 4★ Loved·Overplayed tracks sorted by staleness (longest unplayed first),
  /// prioritizing tracks whose cooldown period has elapsed.
  List<Track> rediscoveryQueue(
    List<Track> tracks, {
    int? nowMs,
    bool onlyReadyAfterCooldown = false,
  }) {
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final cutoffMs = overplayedCooldownDays * 86400000;
    final candidates = tracks
        .where(
          (t) =>
              !t.isDeleted &&
              t.rating == SadaRatings.lovedOverplayed &&
              (!onlyReadyAfterCooldown ||
                  t.lastPlayedAtMs == null ||
                  (now - t.lastPlayedAtMs!) >= cutoffMs),
        )
        .toList();
    candidates.sort((a, b) {
      final la = a.lastPlayedAtMs ?? 0;
      final lb = b.lastPlayedAtMs ?? 0;
      return la.compareTo(lb);
    });
    return candidates;
  }

  /// Builds a shuffled queue according to [mode], always strictly excluding 1★.
  List<Track> buildQueue(
    List<Track> sourceTracks, {
    required ShuffleMode mode,
    int? seed,
    int? nowMs,
  }) {
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final rng = math.Random(seed);
    final playable = filterPlayable(sourceTracks);
    if (playable.isEmpty) return const [];

    switch (mode) {
      case ShuffleMode.standard:
        final copy = List<Track>.from(playable)..shuffle(rng);
        return copy;

      case ShuffleMode.rediscoverOverplayed:
        final red = rediscoveryQueue(playable, nowMs: now);
        if (red.isNotEmpty) return red;
        // Fallback to positive taste tracks if user hasn't tagged 4★ yet.
        final pos = playable.where((t) => t.rating >= 4).toList()..shuffle(rng);
        return pos.isNotEmpty ? pos : (List<Track>.from(playable)..shuffle(rng));

      case ShuffleMode.discovery:
        final unrated = playable.where((t) => t.rating == 0).toList()
          ..shuffle(rng);
        final rest = playable.where((t) => t.rating != 0).toList()..shuffle(rng);
        return [...unrated, ...rest];

      case ShuffleMode.tasteWeighted:
        // Efraimidis-Spirakis weighted random permutation (exact weighted shuffle).
        final keyed = <(double key, Track track)>[];
        for (final t in playable) {
          final w = shuffleWeight(t, nowMs: now);
          if (w <= 0) continue;
          final u = rng.nextDouble().clamp(1e-9, 1.0);
          final k = math.pow(u, 1.0 / w).toDouble();
          keyed.add((k, t));
        }
        keyed.sort((a, b) => b.$1.compareTo(a.$1));
        return keyed.map((e) => e.$2).toList();
    }
  }

  /// Computes cross-device stats & Taste DNA summary.
  StatsSnapshot computeStats({
    required List<Track> allTracks,
    required List<PlayEvent> allEvents,
    StatsTimeRange range = StatsTimeRange.allTime,
    String? deviceFilter,
    int? nowMs,
  }) {
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final minStartMs = switch (range) {
      StatsTimeRange.allTime => 0,
      StatsTimeRange.last90Days => now - 90 * 86400000,
      StatsTimeRange.last30Days => now - 30 * 86400000,
      StatsTimeRange.last7Days => now - 7 * 86400000,
    };

    final active = allTracks.where((t) => !t.isDeleted).toList();
    final filteredEvents = allEvents.where((e) {
      if (e.startedAtMs < minStartMs) return false;
      if (deviceFilter != null &&
          deviceFilter.isNotEmpty &&
          e.deviceId != deviceFilter) {
        return false;
      }
      return true;
    }).toList();

    final ratingCounts = <int, int>{0: 0, 1: 0, 2: 0, 3: 0, 4: 0, 5: 0};
    var totalBytes = 0;
    var cachedBytes = 0;
    final codecCounts = <String, int>{};
    final codecBytes = <String, int>{};

    for (final t in active) {
      ratingCounts[t.rating] = (ratingCounts[t.rating] ?? 0) + 1;
      totalBytes += t.fileSize;
      if (t.isAvailableOffline) cachedBytes += t.fileSize;
      final c = t.codec.toUpperCase();
      codecCounts[c] = (codecCounts[c] ?? 0) + 1;
      codecBytes[c] = (codecBytes[c] ?? 0) + t.fileSize;
    }

    var totalListenedMs = 0;
    var totalPlays = 0;
    final dailyMs = <String, int>{};
    final dailyPlays = <String, int>{};
    final deviceIds = <String>{};
    final eventPlaysByTrack = <String, int>{};

    for (final ev in filteredEvents) {
      deviceIds.add(ev.deviceId);
      totalListenedMs += ev.listenedMs;
      final isPlay = ev.completed || ev.listenedMs >= 15000;
      if (isPlay) {
        totalPlays++;
        eventPlaysByTrack[ev.trackId] =
            (eventPlaysByTrack[ev.trackId] ?? 0) + 1;
      }
      final day = _dayKey(ev.startedAtMs);
      dailyMs[day] = (dailyMs[day] ?? 0) + ev.listenedMs;
      if (isPlay) {
        dailyPlays[day] = (dailyPlays[day] ?? 0) + 1;
      }
    }

    // Build last 14 days series cleanly.
    final series = <DailyListenStat>[];
    for (var i = 13; i >= 0; i--) {
      final d = _dayKey(now - i * 86400000);
      series.add(
        DailyListenStat(
          dayKey: d,
          listenedMinutes: (dailyMs[d] ?? 0) / 60000.0,
          playCount: dailyPlays[d] ?? 0,
        ),
      );
    }

    // Listening streak (consecutive days ending today or yesterday).
    var streak = 0;
    var checkDayMs = now;
    if ((dailyMs[_dayKey(now)] ?? 0) == 0) {
      checkDayMs -= 86400000;
    }
    while ((dailyMs[_dayKey(checkDayMs)] ?? 0) > 0 && streak < 365) {
      streak++;
      checkDayMs -= 86400000;
    }

    // Artist & Genre Taste DNA (explicitly counts 4★ Loved·Overplayed positively!).
    final artistStats = <String, _TasteAcc>{};
    final genreStats = <String, _TasteAcc>{};

    for (final t in active) {
      final baseAff = tasteAffinityContribution(t);
      final plays = (range == StatsTimeRange.allTime &&
              (deviceFilter == null || deviceFilter.isEmpty))
          ? math.max(t.playCount, eventPlaysByTrack[t.id] ?? 0)
          : (eventPlaysByTrack[t.id] ?? 0);
      final weighted = baseAff * (1.0 + math.log(1 + plays) * 0.45);

      if (t.displayArtist.isNotEmpty && t.displayArtist != 'Unknown Artist') {
        final acc = artistStats.putIfAbsent(t.displayArtist, _TasteAcc.new);
        acc.score += weighted;
        acc.plays += plays;
        if (t.rating >= 4) acc.positiveCount++;
        if (t.rating == 4) acc.lovedOverplayedCount++;
        if (t.rating == 5) acc.favoriteCount++;
      }

      if (t.genre.trim().isNotEmpty) {
        for (final rawG in t.genre.split(',')) {
          final g = rawG.trim();
          if (g.isEmpty) continue;
          final acc = genreStats.putIfAbsent(g, _TasteAcc.new);
          acc.score += weighted;
          acc.plays += plays;
          if (t.rating >= 4) acc.positiveCount++;
          if (t.rating == 4) acc.lovedOverplayedCount++;
          if (t.rating == 5) acc.favoriteCount++;
        }
      }
    }

    List<AffinityItem> topFrom(Map<String, _TasteAcc> map) {
      final list = map.entries
          .where((e) => e.value.score > 0)
          .map(
            (e) => AffinityItem(
              name: e.key,
              score: e.value.score,
              playCount: e.value.plays,
              positiveTracksCount: e.value.positiveCount,
              lovedOverplayedCount: e.value.lovedOverplayedCount,
              favoriteCount: e.value.favoriteCount,
            ),
          )
          .toList()
        ..sort((a, b) => b.score.compareTo(a.score));
      return list.take(8).toList();
    }

    final codecs = codecCounts.entries
        .map(
          (e) => CodecStat(
            codec: e.key,
            count: e.value,
            totalBytes: codecBytes[e.key] ?? 0,
          ),
        )
        .toList()
      ..sort((a, b) => b.count.compareTo(a.count));

    return StatsSnapshot(
      totalTracks: active.length,
      activeTracks: active.where((t) => !t.isDisliked).length,
      dislikedTracks: ratingCounts[1] ?? 0,
      lovedOverplayedTracks: ratingCounts[4] ?? 0,
      favoriteTracks: ratingCounts[5] ?? 0,
      totalPlays: totalPlays,
      totalListenedMs: totalListenedMs,
      totalStorageBytes: totalBytes,
      offlineCachedBytes: cachedBytes,
      streakDays: streak,
      dailySeries: series,
      topArtists: topFrom(artistStats),
      topGenres: topFrom(genreStats),
      ratingBreakdown: ratingCounts,
      codecBreakdown: codecs,
      deviceIds: deviceIds.toList()..sort(),
    );
  }

  static String _dayKey(int ms) {
    final dt = DateTime.fromMillisecondsSinceEpoch(ms);
    return '${dt.year.toString().padLeft(4, '0')}-'
        '${dt.month.toString().padLeft(2, '0')}-'
        '${dt.day.toString().padLeft(2, '0')}';
  }
}

class _TasteAcc {
  double score = 0;
  int plays = 0;
  int positiveCount = 0;
  int lovedOverplayedCount = 0;
  int favoriteCount = 0;
}
