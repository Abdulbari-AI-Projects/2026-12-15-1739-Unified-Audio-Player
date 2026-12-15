import '../database/arabic_normalizer.dart';
import '../models/dsp_settings.dart';
import '../models/playlist.dart';
import '../models/track.dart';
import 'taste_engine.dart';

class SmartPlaylistEngine {
  const SmartPlaylistEngine({this.tasteEngine = const TasteEngine()});

  final TasteEngine tasteEngine;

  static List<SadaPlaylist> builtInSmartPlaylists() {
    const t = 1700000000000;
    return const [
      SadaPlaylist(
        id: 'smart:favorites',
        name: 'Favorites (5★)',
        description: 'Top-rated 5★ tracks — automatically pinned for offline.',
        kind: PlaylistKind.smart,
        isSystemSmart: true,
        createdAtMs: t,
        modifiedAtMs: t,
        smartRules: SmartPlaylistRuleSet(
          conditions: [
            SmartPlaylistCondition(
              field: SmartRuleField.rating,
              operator: SmartRuleOperator.equals,
              value: '5',
            ),
          ],
          sortBy: SmartSortBy.playCountDesc,
        ),
      ),
      SadaPlaylist(
        id: 'smart:loved_overplayed',
        name: 'Loved · Overplayed (4★)',
        description:
            'Tracks you love & enjoy the style of, currently resting on rotation cooldown.',
        kind: PlaylistKind.smart,
        isSystemSmart: true,
        createdAtMs: t + 1,
        modifiedAtMs: t + 1,
        smartRules: SmartPlaylistRuleSet(
          conditions: [
            SmartPlaylistCondition(
              field: SmartRuleField.rating,
              operator: SmartRuleOperator.equals,
              value: '4',
            ),
          ],
          sortBy: SmartSortBy.oldestPlayedFirst,
        ),
      ),
      SadaPlaylist(
        id: 'smart:rediscover',
        name: 'Ready to Rediscover',
        description:
            '4★ Loved·Overplayed gems rested past cooldown & fresh again.',
        kind: PlaylistKind.smart,
        isSystemSmart: true,
        createdAtMs: t + 2,
        modifiedAtMs: t + 2,
        smartRules: SmartPlaylistRuleSet(
          conditions: [
            SmartPlaylistCondition(
              field: SmartRuleField.rating,
              operator: SmartRuleOperator.equals,
              value: '4',
            ),
            SmartPlaylistCondition(
              field: SmartRuleField.lastPlayedDaysAgo,
              operator: SmartRuleOperator.greaterThanOrEqual,
              value: '14',
            ),
          ],
          sortBy: SmartSortBy.oldestPlayedFirst,
        ),
      ),
      SadaPlaylist(
        id: 'smart:unrated',
        name: 'Unrated Discovery (0★)',
        description: 'Fresh tracks waiting for your F8 / F9 / F10 rating.',
        kind: PlaylistKind.smart,
        isSystemSmart: true,
        createdAtMs: t + 3,
        modifiedAtMs: t + 3,
        smartRules: SmartPlaylistRuleSet(
          conditions: [
            SmartPlaylistCondition(
              field: SmartRuleField.rating,
              operator: SmartRuleOperator.equals,
              value: '0',
            ),
          ],
          sortBy: SmartSortBy.recentlyAdded,
        ),
      ),
      SadaPlaylist(
        id: 'smart:most_played',
        name: 'Most Played All-Time',
        description: 'Combined listening counts across Windows & Android.',
        kind: PlaylistKind.smart,
        isSystemSmart: true,
        createdAtMs: t + 4,
        modifiedAtMs: t + 4,
        smartRules: SmartPlaylistRuleSet(
          conditions: [
            SmartPlaylistCondition(
              field: SmartRuleField.playCount,
              operator: SmartRuleOperator.greaterThanOrEqual,
              value: '1',
            ),
          ],
          sortBy: SmartSortBy.playCountDesc,
          limit: 50,
        ),
      ),
      SadaPlaylist(
        id: 'smart:with_lyrics',
        name: 'Synced Lyrics Showcase',
        description: 'Tracks with embedded or sidecar LRC lyrics.',
        kind: PlaylistKind.smart,
        isSystemSmart: true,
        createdAtMs: t + 5,
        modifiedAtMs: t + 5,
        smartRules: SmartPlaylistRuleSet(
          conditions: [
            SmartPlaylistCondition(
              field: SmartRuleField.hasLyrics,
              operator: SmartRuleOperator.isTrue,
            ),
          ],
          sortBy: SmartSortBy.ratingDesc,
        ),
      ),
      SadaPlaylist(
        id: 'smart:disliked_vault',
        name: 'Disliked Vault (1★)',
        description:
            'Excluded from normal playback, shuffle & radio. Tap to review or un-ban.',
        kind: PlaylistKind.smart,
        isSystemSmart: true,
        createdAtMs: t + 6,
        modifiedAtMs: t + 6,
        smartRules: SmartPlaylistRuleSet(
          excludeDisliked: false,
          conditions: [
            SmartPlaylistCondition(
              field: SmartRuleField.rating,
              operator: SmartRuleOperator.equals,
              value: '1',
            ),
          ],
          sortBy: SmartSortBy.recentlyAdded,
        ),
      ),
    ];
  }

  List<Track> evaluate(
    SmartPlaylistRuleSet ruleSet,
    List<Track> allTracks, {
    int? nowMs,
  }) {
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final filtered = allTracks.where((track) {
      if (track.isDeleted) return false;
      if (ruleSet.excludeDisliked && track.isDisliked) return false;
      if (ruleSet.conditions.isEmpty) return true;

      if (ruleSet.matchMode == SmartMatchMode.all) {
        return ruleSet.conditions.every((c) => _matches(c, track, now));
      } else {
        return ruleSet.conditions.any((c) => _matches(c, track, now));
      }
    }).toList();

    switch (ruleSet.sortBy) {
      case SmartSortBy.ratingDesc:
        filtered.sort((a, b) {
          final cmp = b.rating.compareTo(a.rating);
          return cmp != 0 ? cmp : b.playCount.compareTo(a.playCount);
        });
      case SmartSortBy.playCountDesc:
        filtered.sort((a, b) => b.playCount.compareTo(a.playCount));
      case SmartSortBy.recentlyAdded:
        filtered.sort((a, b) => b.addedAtMs.compareTo(a.addedAtMs));
      case SmartSortBy.oldestPlayedFirst:
        filtered.sort((a, b) =>
            (a.lastPlayedAtMs ?? 0).compareTo(b.lastPlayedAtMs ?? 0));
      case SmartSortBy.titleAsc:
        filtered.sort((a, b) => a.title.compareTo(b.title));
      case SmartSortBy.randomTasteWeighted:
        final ordered = tasteEngine.buildQueue(
          filtered,
          mode: ruleSet.excludeDisliked
              ? ShuffleMode.tasteWeighted
              : ShuffleMode.standard,
          nowMs: now,
        );
        return ruleSet.limit != null
            ? ordered.take(ruleSet.limit!).toList()
            : ordered;
    }

    if (ruleSet.limit != null && filtered.length > ruleSet.limit!) {
      return filtered.take(ruleSet.limit!).toList();
    }
    return filtered;
  }

  bool _matches(SmartPlaylistCondition c, Track t, int nowMs) {
    switch (c.field) {
      case SmartRuleField.rating:
        return _compareNumber(t.rating.toDouble(), c.operator, c.value);
      case SmartRuleField.playCount:
        return _compareNumber(t.playCount.toDouble(), c.operator, c.value);
      case SmartRuleField.durationSeconds:
        return _compareNumber(t.durationMs / 1000.0, c.operator, c.value);
      case SmartRuleField.lastPlayedDaysAgo:
        final days = t.lastPlayedAtMs == null
            ? 99999.0
            : (nowMs - t.lastPlayedAtMs!) / 86400000.0;
        return _compareNumber(days, c.operator, c.value);
      case SmartRuleField.addedDaysAgo:
        final days = (nowMs - t.addedAtMs) / 86400000.0;
        return _compareNumber(days, c.operator, c.value);
      case SmartRuleField.genre:
        return _compareText(t.genre, c.operator, c.value);
      case SmartRuleField.artist:
        return _compareText(t.artist, c.operator, c.value);
      case SmartRuleField.album:
        return _compareText(t.album, c.operator, c.value);
      case SmartRuleField.title:
        return _compareText(t.title, c.operator, c.value);
      case SmartRuleField.codec:
        return _compareText(t.codec, c.operator, c.value);
      case SmartRuleField.isPinnedOffline:
        return c.operator == SmartRuleOperator.isFalse
            ? !t.isPinnedOffline
            : t.isPinnedOffline;
      case SmartRuleField.hasLyrics:
        final has = t.lyricsLrc.trim().isNotEmpty;
        return c.operator == SmartRuleOperator.isFalse ? !has : has;
    }
  }

  bool _compareNumber(double actual, SmartRuleOperator op, String rawTarget) {
    final target = double.tryParse(rawTarget.trim()) ?? 0.0;
    return switch (op) {
      SmartRuleOperator.equals => (actual - target).abs() < 0.0001,
      SmartRuleOperator.notEquals => (actual - target).abs() >= 0.0001,
      SmartRuleOperator.greaterThanOrEqual => actual >= target,
      SmartRuleOperator.lessThanOrEqual => actual <= target,
      _ => actual == target,
    };
  }

  bool _compareText(String actual, SmartRuleOperator op, String rawTarget) {
    final a = ArabicNormalizer.normalize(actual);
    final b = ArabicNormalizer.normalize(rawTarget);
    return switch (op) {
      SmartRuleOperator.equals => a == b,
      SmartRuleOperator.notEquals => a != b,
      SmartRuleOperator.contains => a.contains(b),
      SmartRuleOperator.notContains => !a.contains(b),
      _ => a.contains(b),
    };
  }
}
