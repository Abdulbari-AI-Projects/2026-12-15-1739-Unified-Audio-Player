class PlayEvent {
  const PlayEvent({
    required this.eventId,
    required this.trackId,
    required this.deviceId,
    required this.startedAtMs,
    required this.listenedMs,
    required this.completed,
    required this.skippedEarly,
    this.synced = false,
  });

  final String eventId;
  final String trackId;
  final String deviceId;
  final int startedAtMs;
  final int listenedMs;
  final bool completed;
  final bool skippedEarly;
  final bool synced;

  Map<String, dynamic> toJson() => {
        'eventId': eventId,
        'trackId': trackId,
        'deviceId': deviceId,
        'startedAtMs': startedAtMs,
        'listenedMs': listenedMs,
        'completed': completed,
        'skippedEarly': skippedEarly,
      };

  factory PlayEvent.fromJson(Map<String, dynamic> json) => PlayEvent(
        eventId: json['eventId'] as String,
        trackId: json['trackId'] as String,
        deviceId: json['deviceId'] as String,
        startedAtMs: (json['startedAtMs'] as num).toInt(),
        listenedMs: (json['listenedMs'] as num).toInt(),
        completed: json['completed'] as bool? ?? false,
        skippedEarly: json['skippedEarly'] as bool? ?? false,
        synced: true,
      );
}

enum StatsTimeRange { allTime, last90Days, last30Days, last7Days }

class DailyListenStat {
  const DailyListenStat({
    required this.dayKey,
    required this.listenedMinutes,
    required this.playCount,
  });

  final String dayKey; // YYYY-MM-DD
  final double listenedMinutes;
  final int playCount;
}

class AffinityItem {
  const AffinityItem({
    required this.name,
    required this.score,
    required this.playCount,
    required this.positiveTracksCount,
    required this.lovedOverplayedCount,
    required this.favoriteCount,
  });

  final String name;
  final double score;
  final int playCount;
  final int positiveTracksCount;
  final int lovedOverplayedCount;
  final int favoriteCount;
}

class CodecStat {
  const CodecStat({
    required this.codec,
    required this.count,
    required this.totalBytes,
  });

  final String codec;
  final int count;
  final int totalBytes;
}

class StatsSnapshot {
  const StatsSnapshot({
    required this.totalTracks,
    required this.activeTracks,
    required this.dislikedTracks,
    required this.lovedOverplayedTracks,
    required this.favoriteTracks,
    required this.totalPlays,
    required this.totalListenedMs,
    required this.totalStorageBytes,
    required this.offlineCachedBytes,
    required this.streakDays,
    required this.dailySeries,
    required this.topArtists,
    required this.topGenres,
    required this.ratingBreakdown,
    required this.codecBreakdown,
    required this.deviceIds,
  });

  final int totalTracks;
  final int activeTracks;
  final int dislikedTracks;
  final int lovedOverplayedTracks;
  final int favoriteTracks;
  final int totalPlays;
  final int totalListenedMs;
  final int totalStorageBytes;
  final int offlineCachedBytes;
  final int streakDays;
  final List<DailyListenStat> dailySeries;
  final List<AffinityItem> topArtists;
  final List<AffinityItem> topGenres;
  final Map<int, int> ratingBreakdown;
  final List<CodecStat> codecBreakdown;
  final List<String> deviceIds;

  double get totalHours => totalListenedMs / 3600000.0;
}
