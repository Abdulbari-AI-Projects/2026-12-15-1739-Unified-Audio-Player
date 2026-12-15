import 'dart:convert';
import 'dart:typed_data';

/// Canonical rating semantics in Sada (صدى).
///
/// Crucially:
/// - `5★` = Favorite (strong positive taste signal + boosted rotation).
/// - `4★` = Loved · Overplayed (ALWAYS a strong positive taste signal! Applies a
///          configurable temporal recency cooldown in Smart Shuffle so it does
///          not fatigue the listener, and surfaces in "Ready to Rediscover").
/// - `1★` = Disliked / Auto-Excluded from all normal playback & queues.
abstract final class SadaRatings {
  static const int unrated = 0;
  static const int disliked = 1;
  static const int meh = 2;
  static const int good = 3;
  static const int lovedOverplayed = 4;
  static const int favorite = 5;

  static bool isPositiveSignal(int rating) => rating >= 4;
  static bool isExcluded(int rating) => rating == disliked;

  static String label(int rating, {bool arabic = false}) {
    if (arabic) {
      return switch (rating) {
        5 => 'مفضل (5★)',
        4 => 'محبوب · مُشبَع (4★)',
        3 => 'جيد (3★)',
        2 => 'عادي (2★)',
        1 => 'مستبعد (1★)',
        _ => 'غير مُقيَّم',
      };
    }
    return switch (rating) {
      5 => 'Favorite (5★)',
      4 => 'Loved · Overplayed (4★)',
      3 => 'Good (3★)',
      2 => 'Meh (2★)',
      1 => 'Disliked (1★)',
      _ => 'Unrated',
    };
  }
}

enum TrackSourceType {
  local,
  r2,
  googleDrive,
  sample;

  static TrackSourceType fromString(String? raw) {
    return TrackSourceType.values.firstWhere(
      (v) => v.name == raw,
      orElse: () => TrackSourceType.local,
    );
  }
}

class AudioBookmark {
  const AudioBookmark({
    required this.id,
    required this.positionMs,
    required this.label,
    required this.createdAtMs,
  });

  final String id;
  final int positionMs;
  final String label;
  final int createdAtMs;

  Duration get position => Duration(milliseconds: positionMs);

  Map<String, dynamic> toJson() => {
        'id': id,
        'positionMs': positionMs,
        'label': label,
        'createdAtMs': createdAtMs,
      };

  factory AudioBookmark.fromJson(Map<String, dynamic> json) => AudioBookmark(
        id: json['id'] as String? ?? '',
        positionMs: (json['positionMs'] as num?)?.toInt() ?? 0,
        label: json['label'] as String? ?? 'Bookmark',
        createdAtMs: (json['createdAtMs'] as num?)?.toInt() ?? 0,
      );

  static List<AudioBookmark> decodeList(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw) as List<dynamic>;
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(AudioBookmark.fromJson)
          .toList()
        ..sort((a, b) => a.positionMs.compareTo(b.positionMs));
    } catch (_) {
      return const [];
    }
  }

  static String encodeList(List<AudioBookmark> list) =>
      jsonEncode(list.map((b) => b.toJson()).toList());
}

class Track {
  const Track({
    required this.id,
    required this.contentHash,
    required this.title,
    this.artist = 'Unknown Artist',
    this.album = 'Unknown Album',
    this.albumArtist = '',
    this.genre = '',
    this.year,
    this.trackNumber,
    this.discNumber,
    this.durationMs = 0,
    this.fileSize = 0,
    this.codec = 'opus',
    this.bitrate = 0,
    this.sampleRate = 48000,
    this.channels = 2,
    this.replayGainTrackDb,
    this.replayGainAlbumDb,
    this.rating = SadaRatings.unrated,
    this.ratingHlc = '',
    this.playCount = 0,
    this.skipCount = 0,
    this.lastPlayedAtMs,
    required this.addedAtMs,
    required this.modifiedAtMs,
    this.lyricsLrc = '',
    this.artHash = '',
    this.sourceType = TrackSourceType.local,
    this.localPath = '',
    this.remoteKey = '',
    this.remoteDriveId = '',
    this.isPinnedOffline = false,
    this.isCachedOffline = false,
    this.cacheLastAccessedAtMs,
    this.bookmarks = const [],
    this.waveformPeaks = const [],
    this.fieldHlcs = const {},
    this.deletedAtHlc = '',
    this.deletedAtMs,
  });

  final String id;
  final String contentHash;
  final String title;
  final String artist;
  final String album;
  final String albumArtist;
  final String genre;
  final int? year;
  final int? trackNumber;
  final int? discNumber;
  final int durationMs;
  final int fileSize;
  final String codec;
  final int bitrate;
  final int sampleRate;
  final int channels;
  final double? replayGainTrackDb;
  final double? replayGainAlbumDb;
  final int rating;
  final String ratingHlc;
  final int playCount;
  final int skipCount;
  final int? lastPlayedAtMs;
  final int addedAtMs;
  final int modifiedAtMs;
  final String lyricsLrc;
  final String artHash;
  final TrackSourceType sourceType;
  final String localPath;
  final String remoteKey;
  final String remoteDriveId;
  final bool isPinnedOffline;
  final bool isCachedOffline;
  final int? cacheLastAccessedAtMs;
  final List<AudioBookmark> bookmarks;
  final List<double> waveformPeaks;
  final Map<String, String> fieldHlcs;
  final String deletedAtHlc;
  final int? deletedAtMs;

  Duration get duration => Duration(milliseconds: durationMs);
  bool get isDeleted => deletedAtHlc.isNotEmpty;
  bool get isDisliked => rating == SadaRatings.disliked;
  bool get isLovedOverplayed => rating == SadaRatings.lovedOverplayed;
  bool get isFavorite => rating == SadaRatings.favorite;
  bool get isPositiveTaste => SadaRatings.isPositiveSignal(rating);
  bool get hasLocalPlayableFile => localPath.isNotEmpty;
  bool get isAvailableOffline =>
      hasLocalPlayableFile || isCachedOffline || sourceType == TrackSourceType.sample;

  String get displayArtist => artist.trim().isEmpty ? 'Unknown Artist' : artist;
  String get displayAlbum => album.trim().isEmpty ? 'Unknown Album' : album;

  Track copyWith({
    String? id,
    String? contentHash,
    String? title,
    String? artist,
    String? album,
    String? albumArtist,
    String? genre,
    int? year,
    bool clearYear = false,
    int? trackNumber,
    bool clearTrackNumber = false,
    int? discNumber,
    bool clearDiscNumber = false,
    int? durationMs,
    int? fileSize,
    String? codec,
    int? bitrate,
    int? sampleRate,
    int? channels,
    double? replayGainTrackDb,
    bool clearReplayGainTrackDb = false,
    double? replayGainAlbumDb,
    bool clearReplayGainAlbumDb = false,
    int? rating,
    String? ratingHlc,
    int? playCount,
    int? skipCount,
    int? lastPlayedAtMs,
    int? addedAtMs,
    int? modifiedAtMs,
    String? lyricsLrc,
    String? artHash,
    TrackSourceType? sourceType,
    String? localPath,
    String? remoteKey,
    String? remoteDriveId,
    bool? isPinnedOffline,
    bool? isCachedOffline,
    int? cacheLastAccessedAtMs,
    List<AudioBookmark>? bookmarks,
    List<double>? waveformPeaks,
    Map<String, String>? fieldHlcs,
    String? deletedAtHlc,
    int? deletedAtMs,
    bool clearDeleted = false,
  }) {
    return Track(
      id: id ?? this.id,
      contentHash: contentHash ?? this.contentHash,
      title: title ?? this.title,
      artist: artist ?? this.artist,
      album: album ?? this.album,
      albumArtist: albumArtist ?? this.albumArtist,
      genre: genre ?? this.genre,
      year: clearYear ? null : (year ?? this.year),
      trackNumber: clearTrackNumber ? null : (trackNumber ?? this.trackNumber),
      discNumber: clearDiscNumber ? null : (discNumber ?? this.discNumber),
      durationMs: durationMs ?? this.durationMs,
      fileSize: fileSize ?? this.fileSize,
      codec: codec ?? this.codec,
      bitrate: bitrate ?? this.bitrate,
      sampleRate: sampleRate ?? this.sampleRate,
      channels: channels ?? this.channels,
      replayGainTrackDb: clearReplayGainTrackDb
          ? null
          : (replayGainTrackDb ?? this.replayGainTrackDb),
      replayGainAlbumDb: clearReplayGainAlbumDb
          ? null
          : (replayGainAlbumDb ?? this.replayGainAlbumDb),
      rating: rating ?? this.rating,
      ratingHlc: ratingHlc ?? this.ratingHlc,
      playCount: playCount ?? this.playCount,
      skipCount: skipCount ?? this.skipCount,
      lastPlayedAtMs: lastPlayedAtMs ?? this.lastPlayedAtMs,
      addedAtMs: addedAtMs ?? this.addedAtMs,
      modifiedAtMs: modifiedAtMs ?? this.modifiedAtMs,
      lyricsLrc: lyricsLrc ?? this.lyricsLrc,
      artHash: artHash ?? this.artHash,
      sourceType: sourceType ?? this.sourceType,
      localPath: localPath ?? this.localPath,
      remoteKey: remoteKey ?? this.remoteKey,
      remoteDriveId: remoteDriveId ?? this.remoteDriveId,
      isPinnedOffline: isPinnedOffline ?? this.isPinnedOffline,
      isCachedOffline: isCachedOffline ?? this.isCachedOffline,
      cacheLastAccessedAtMs:
          cacheLastAccessedAtMs ?? this.cacheLastAccessedAtMs,
      bookmarks: bookmarks ?? this.bookmarks,
      waveformPeaks: waveformPeaks ?? this.waveformPeaks,
      fieldHlcs: fieldHlcs ?? this.fieldHlcs,
      deletedAtHlc: clearDeleted ? '' : (deletedAtHlc ?? this.deletedAtHlc),
      deletedAtMs: clearDeleted ? null : (deletedAtMs ?? this.deletedAtMs),
    );
  }

  /// Metadata fields synchronized across devices via field-level LWW CRDT.
  Map<String, dynamic> toSyncMetadataMap() => {
        'id': id,
        'contentHash': contentHash,
        'title': title,
        'artist': artist,
        'album': album,
        'albumArtist': albumArtist,
        'genre': genre,
        'year': year,
        'trackNumber': trackNumber,
        'discNumber': discNumber,
        'durationMs': durationMs,
        'fileSize': fileSize,
        'codec': codec,
        'bitrate': bitrate,
        'sampleRate': sampleRate,
        'channels': channels,
        'replayGainTrackDb': replayGainTrackDb,
        'replayGainAlbumDb': replayGainAlbumDb,
        'rating': rating,
        'ratingHlc': ratingHlc,
        'lyricsLrc': lyricsLrc,
        'artHash': artHash,
        'remoteKey': remoteKey,
        'remoteDriveId': remoteDriveId,
        'bookmarks': bookmarks.map((b) => b.toJson()).toList(),
        'addedAtMs': addedAtMs,
        'modifiedAtMs': modifiedAtMs,
        'fieldHlcs': fieldHlcs,
        'deletedAtHlc': deletedAtHlc,
        'deletedAtMs': deletedAtMs,
      };
}

class EmbeddedArtwork {
  const EmbeddedArtwork({
    required this.hash,
    required this.bytes,
    required this.mimeType,
  });

  final String hash;
  final Uint8List bytes;
  final String mimeType;
}
