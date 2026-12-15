import 'dart:math' as math;

import '../database/arabic_normalizer.dart';
import '../database/sada_database.dart';
import '../models/track.dart';
import '../sync/sync_engine.dart';

enum DuplicateKind {
  exactHash,
  metadataAndDuration,
  codecUpgrade,
}

class DuplicateGroup {
  const DuplicateGroup({
    required this.groupId,
    required this.kind,
    required this.tracks,
    required this.recommendedKeepId,
    required this.reason,
  });

  final String groupId;
  final DuplicateKind kind;
  final List<Track> tracks;
  final String recommendedKeepId;
  final String reason;
}

class DuplicateFinder {
  const DuplicateFinder();

  static const Map<String, int> _codecPriority = {
    'flac': 100,
    'wav': 95,
    'alac': 92,
    'wv': 90,
    'ape': 88,
    'opus': 80,
    'm4a': 65,
    'aac': 60,
    'ogg': 55,
    'mp3': 45,
  };

  List<DuplicateGroup> findDuplicates(List<Track> allTracks) {
    final active = allTracks.where((t) => !t.isDeleted).toList();
    final groups = <DuplicateGroup>[];
    final assignedTrackIds = <String>{};

    // 1. Exact content SHA-256 duplicates.
    final byHash = <String, List<Track>>{};
    for (final t in active) {
      if (t.contentHash.isEmpty) continue;
      byHash.putIfAbsent(t.contentHash, () => []).add(t);
    }
    for (final entry in byHash.entries) {
      if (entry.value.length < 2) continue;
      final list = List<Track>.from(entry.value)
        ..sort((a, b) => _qualityScore(b).compareTo(_qualityScore(a)));
      for (final t in list) {
        assignedTrackIds.add(t.id);
      }
      groups.add(
        DuplicateGroup(
          groupId: 'hash:${entry.key}',
          kind: DuplicateKind.exactHash,
          tracks: list,
          recommendedKeepId: list.first.id,
          reason: 'Identical audio SHA-256 checksum (${list.length} copies)',
        ),
      );
    }

    // 2. Normalized Arabic/Latin Title + Artist + Duration (±3s) duplicates & codec upgrades.
    final byMetaKey = <String, List<Track>>{};
    for (final t in active) {
      if (assignedTrackIds.contains(t.id)) continue;
      final normTitle = ArabicNormalizer.normalizeForDedup(t.title);
      final normArtist = ArabicNormalizer.normalizeForDedup(t.displayArtist);
      if (normTitle.isEmpty) continue;
      final key = '$normTitle::$normArtist';
      byMetaKey.putIfAbsent(key, () => []).add(t);
    }

    for (final entry in byMetaKey.entries) {
      final list = entry.value;
      if (list.length < 2) continue;
      // Cluster by duration within 3000ms.
      final buckets = <List<Track>>[];
      for (final t in list) {
        var placed = false;
        for (final bucket in buckets) {
          final refDur = bucket.first.durationMs;
          if (refDur == 0 ||
              t.durationMs == 0 ||
              (refDur - t.durationMs).abs() <= 3000) {
            bucket.add(t);
            placed = true;
            break;
          }
        }
        if (!placed) buckets.add([t]);
      }

      for (var i = 0; i < buckets.length; i++) {
        final bucket = buckets[i];
        if (bucket.length < 2) continue;
        bucket.sort((a, b) => _qualityScore(b).compareTo(_qualityScore(a)));
        final codecs = bucket.map((t) => t.codec.toLowerCase()).toSet();
        final isCodecUpgrade = codecs.length > 1;
        groups.add(
          DuplicateGroup(
            groupId: 'meta:${entry.key}:$i',
            kind: isCodecUpgrade
                ? DuplicateKind.codecUpgrade
                : DuplicateKind.metadataAndDuration,
            tracks: bucket,
            recommendedKeepId: bucket.first.id,
            reason: isCodecUpgrade
                ? 'Multiple formats detected (${codecs.join(', ').toUpperCase()}) — keep ${bucket.first.codec.toUpperCase()}'
                : 'Matching title, artist, and duration',
          ),
        );
      }
    }

    return groups;
  }

  int _qualityScore(Track t) {
    final codecRank = _codecPriority[t.codec.toLowerCase()] ?? 30;
    final bitrateBonus = math.min(50, t.bitrate ~/ 20);
    final ratingBonus = t.rating * 5;
    final pinBonus = t.isPinnedOffline ? 20 : 0;
    return codecRank * 10 + bitrateBonus + ratingBonus + pinBonus;
  }

  /// Merges [removeTrackIds] into [keepTrackId] without losing play history,
  /// playlist entries, bookmarks, lyrics, or positive ratings.
  Future<Track?> mergeDuplicates({
    required SadaDatabase db,
    required SyncEngine syncEngine,
    required String keepTrackId,
    required List<String> removeTrackIds,
  }) async {
    final keeper = db.getTrackById(keepTrackId);
    if (keeper == null) return null;

    var bestRating = keeper.rating;
    var bestLyrics = keeper.lyricsLrc;
    var bestArt = keeper.artHash;
    var bestGenre = keeper.genre;
    final bookmarkMap = {for (final b in keeper.bookmarks) b.id: b};

    for (final rmId in removeTrackIds) {
      if (rmId == keepTrackId) continue;
      final dupe = db.getTrackById(rmId);
      if (dupe == null) continue;

      // Preserve highest positive rating (5★ > 4★ > 3★ > 2★ > 0★), while keeping
      // 1★ only if keeper itself was 1★ or unrated.
      if (dupe.rating > bestRating &&
          !(dupe.rating == SadaRatings.disliked && bestRating > 1)) {
        bestRating = dupe.rating;
      }
      if (bestLyrics.isEmpty && dupe.lyricsLrc.isNotEmpty) {
        bestLyrics = dupe.lyricsLrc;
      }
      if (bestArt.isEmpty && dupe.artHash.isNotEmpty) {
        bestArt = dupe.artHash;
      }
      if (bestGenre.isEmpty && dupe.genre.isNotEmpty) {
        bestGenre = dupe.genre;
      }
      for (final b in dupe.bookmarks) {
        bookmarkMap.putIfAbsent(b.id, () => b);
      }

      db.reassignTrackReferences(rmId, keepTrackId);
      syncEngine.softDeleteTrackLocal(rmId);
    }

    final merged = keeper.copyWith(
      rating: bestRating,
      lyricsLrc: bestLyrics,
      artHash: bestArt,
      genre: bestGenre,
      bookmarks: bookmarkMap.values.toList()
        ..sort((a, b) => a.positionMs.compareTo(b.positionMs)),
    );
    syncEngine.upsertTrackLocal(merged);
    db.recomputeTrackCounts(keepTrackId);
    return db.getTrackById(keepTrackId);
  }
}
