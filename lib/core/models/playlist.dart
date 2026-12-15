import 'dart:convert';

enum PlaylistKind {
  manual,
  smart;

  static PlaylistKind fromString(String? raw) => PlaylistKind.values.firstWhere(
        (v) => v.name == raw,
        orElse: () => PlaylistKind.manual,
      );
}

enum SmartRuleField {
  rating,
  genre,
  artist,
  album,
  title,
  codec,
  playCount,
  lastPlayedDaysAgo,
  addedDaysAgo,
  durationSeconds,
  isPinnedOffline,
  hasLyrics,
}

enum SmartRuleOperator {
  equals,
  notEquals,
  greaterThanOrEqual,
  lessThanOrEqual,
  contains,
  notContains,
  isTrue,
  isFalse,
}

enum SmartMatchMode { all, any }

enum SmartSortBy {
  ratingDesc,
  playCountDesc,
  recentlyAdded,
  oldestPlayedFirst,
  titleAsc,
  randomTasteWeighted,
}

class SmartPlaylistCondition {
  const SmartPlaylistCondition({
    required this.field,
    required this.operator,
    this.value = '',
  });

  final SmartRuleField field;
  final SmartRuleOperator operator;
  final String value;

  Map<String, dynamic> toJson() => {
        'field': field.name,
        'operator': operator.name,
        'value': value,
      };

  factory SmartPlaylistCondition.fromJson(Map<String, dynamic> json) =>
      SmartPlaylistCondition(
        field: SmartRuleField.values.firstWhere(
          (f) => f.name == json['field'],
          orElse: () => SmartRuleField.rating,
        ),
        operator: SmartRuleOperator.values.firstWhere(
          (o) => o.name == json['operator'],
          orElse: () => SmartRuleOperator.equals,
        ),
        value: json['value']?.toString() ?? '',
      );
}

class SmartPlaylistRuleSet {
  const SmartPlaylistRuleSet({
    this.matchMode = SmartMatchMode.all,
    this.conditions = const [],
    this.sortBy = SmartSortBy.ratingDesc,
    this.limit,
    this.excludeDisliked = true,
  });

  final SmartMatchMode matchMode;
  final List<SmartPlaylistCondition> conditions;
  final SmartSortBy sortBy;
  final int? limit;
  final bool excludeDisliked;

  Map<String, dynamic> toJson() => {
        'matchMode': matchMode.name,
        'conditions': conditions.map((c) => c.toJson()).toList(),
        'sortBy': sortBy.name,
        'limit': limit,
        'excludeDisliked': excludeDisliked,
      };

  factory SmartPlaylistRuleSet.fromJson(Map<String, dynamic> json) {
    final rawConds = json['conditions'] as List<dynamic>? ?? const [];
    return SmartPlaylistRuleSet(
      matchMode: SmartMatchMode.values.firstWhere(
        (m) => m.name == json['matchMode'],
        orElse: () => SmartMatchMode.all,
      ),
      conditions: rawConds
          .whereType<Map<String, dynamic>>()
          .map(SmartPlaylistCondition.fromJson)
          .toList(),
      sortBy: SmartSortBy.values.firstWhere(
        (s) => s.name == json['sortBy'],
        orElse: () => SmartSortBy.ratingDesc,
      ),
      limit: (json['limit'] as num?)?.toInt(),
      excludeDisliked: json['excludeDisliked'] as bool? ?? true,
    );
  }

  static SmartPlaylistRuleSet? decode(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      return SmartPlaylistRuleSet.fromJson(
        jsonDecode(raw) as Map<String, dynamic>,
      );
    } catch (_) {
      return null;
    }
  }

  String encode() => jsonEncode(toJson());
}

class PlaylistEntry {
  const PlaylistEntry({
    required this.id,
    required this.playlistId,
    required this.trackId,
    required this.lexoRank,
    required this.addedAtMs,
    this.hlc = '',
    this.deletedAtHlc = '',
  });

  final String id;
  final String playlistId;
  final String trackId;
  final String lexoRank;
  final int addedAtMs;
  final String hlc;
  final String deletedAtHlc;

  bool get isDeleted => deletedAtHlc.isNotEmpty;

  PlaylistEntry copyWith({
    String? id,
    String? playlistId,
    String? trackId,
    String? lexoRank,
    int? addedAtMs,
    String? hlc,
    String? deletedAtHlc,
  }) =>
      PlaylistEntry(
        id: id ?? this.id,
        playlistId: playlistId ?? this.playlistId,
        trackId: trackId ?? this.trackId,
        lexoRank: lexoRank ?? this.lexoRank,
        addedAtMs: addedAtMs ?? this.addedAtMs,
        hlc: hlc ?? this.hlc,
        deletedAtHlc: deletedAtHlc ?? this.deletedAtHlc,
      );
}

class SadaPlaylist {
  const SadaPlaylist({
    required this.id,
    required this.name,
    this.description = '',
    this.kind = PlaylistKind.manual,
    this.smartRules,
    this.coverArtHash = '',
    required this.createdAtMs,
    required this.modifiedAtMs,
    this.hlc = '',
    this.deletedAtHlc = '',
    this.isSystemSmart = false,
  });

  final String id;
  final String name;
  final String description;
  final PlaylistKind kind;
  final SmartPlaylistRuleSet? smartRules;
  final String coverArtHash;
  final int createdAtMs;
  final int modifiedAtMs;
  final String hlc;
  final String deletedAtHlc;
  final bool isSystemSmart;

  bool get isSmart => kind == PlaylistKind.smart;
  bool get isDeleted => deletedAtHlc.isNotEmpty;

  SadaPlaylist copyWith({
    String? id,
    String? name,
    String? description,
    PlaylistKind? kind,
    SmartPlaylistRuleSet? smartRules,
    String? coverArtHash,
    int? createdAtMs,
    int? modifiedAtMs,
    String? hlc,
    String? deletedAtHlc,
    bool? isSystemSmart,
  }) =>
      SadaPlaylist(
        id: id ?? this.id,
        name: name ?? this.name,
        description: description ?? this.description,
        kind: kind ?? this.kind,
        smartRules: smartRules ?? this.smartRules,
        coverArtHash: coverArtHash ?? this.coverArtHash,
        createdAtMs: createdAtMs ?? this.createdAtMs,
        modifiedAtMs: modifiedAtMs ?? this.modifiedAtMs,
        hlc: hlc ?? this.hlc,
        deletedAtHlc: deletedAtHlc ?? this.deletedAtHlc,
        isSystemSmart: isSystemSmart ?? this.isSystemSmart,
      );
}
