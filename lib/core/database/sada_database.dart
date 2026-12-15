import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:sqlite3/sqlite3.dart';

import '../models/playlist.dart';
import '../models/stats_models.dart';
import '../models/sync_models.dart';
import '../models/track.dart';
import 'arabic_normalizer.dart';

class SadaDatabase {
  SadaDatabase._(this._db);

  final Database _db;
  final StreamController<Set<String>> _tableChangesController =
      StreamController<Set<String>>.broadcast(sync: true);
  bool _closed = false;

  bool get isClosed => _closed;
  Stream<Set<String>> get tableChanges => _tableChangesController.stream;

  static SadaDatabase openFile(String dbPath) {
    final file = File(dbPath);
    file.parent.createSync(recursive: true);
    final db = sqlite3.open(dbPath);
    final instance = SadaDatabase._(db);
    instance._configureAndMigrate();
    return instance;
  }

  static SadaDatabase openInMemory() {
    final db = sqlite3.openInMemory();
    final instance = SadaDatabase._(db);
    instance._configureAndMigrate();
    return instance;
  }

  void _configureAndMigrate() {
    _db.execute('PRAGMA journal_mode = WAL;');
    _db.execute('PRAGMA foreign_keys = ON;');
    _db.execute('PRAGMA synchronous = NORMAL;');
    _db.execute('PRAGMA busy_timeout = 5000;');

    _db.execute('''
      CREATE TABLE IF NOT EXISTS tracks (
        id TEXT PRIMARY KEY,
        content_hash TEXT NOT NULL,
        title TEXT NOT NULL,
        artist TEXT NOT NULL DEFAULT '',
        album TEXT NOT NULL DEFAULT '',
        album_artist TEXT NOT NULL DEFAULT '',
        genre TEXT NOT NULL DEFAULT '',
        year INTEGER,
        track_number INTEGER,
        disc_number INTEGER,
        duration_ms INTEGER NOT NULL DEFAULT 0,
        file_size INTEGER NOT NULL DEFAULT 0,
        codec TEXT NOT NULL DEFAULT 'opus',
        bitrate INTEGER NOT NULL DEFAULT 0,
        sample_rate INTEGER NOT NULL DEFAULT 48000,
        channels INTEGER NOT NULL DEFAULT 2,
        replaygain_track_db REAL,
        replaygain_album_db REAL,
        rating INTEGER NOT NULL DEFAULT 0,
        rating_hlc TEXT NOT NULL DEFAULT '',
        play_count INTEGER NOT NULL DEFAULT 0,
        skip_count INTEGER NOT NULL DEFAULT 0,
        last_played_at_ms INTEGER,
        added_at_ms INTEGER NOT NULL,
        modified_at_ms INTEGER NOT NULL,
        lyrics_lrc TEXT NOT NULL DEFAULT '',
        art_hash TEXT NOT NULL DEFAULT '',
        source_type TEXT NOT NULL DEFAULT 'local',
        local_path TEXT NOT NULL DEFAULT '',
        remote_key TEXT NOT NULL DEFAULT '',
        remote_drive_id TEXT NOT NULL DEFAULT '',
        is_pinned_offline INTEGER NOT NULL DEFAULT 0,
        is_cached_offline INTEGER NOT NULL DEFAULT 0,
        cache_last_accessed_at_ms INTEGER,
        bookmarks_json TEXT NOT NULL DEFAULT '[]',
        waveform_peaks_json TEXT NOT NULL DEFAULT '[]',
        field_hlcs_json TEXT NOT NULL DEFAULT '{}',
        deleted_at_hlc TEXT NOT NULL DEFAULT '',
        deleted_at_ms INTEGER
      );
    ''');

    _db.execute('''
      CREATE INDEX IF NOT EXISTS idx_tracks_rating
      ON tracks(rating) WHERE deleted_at_hlc = '';
    ''');
    _db.execute('''
      CREATE INDEX IF NOT EXISTS idx_tracks_content_hash
      ON tracks(content_hash);
    ''');
    _db.execute('''
      CREATE INDEX IF NOT EXISTS idx_tracks_local_path
      ON tracks(local_path);
    ''');

    _db.execute('''
      CREATE VIRTUAL TABLE IF NOT EXISTS tracks_fts USING fts5(
        track_id UNINDEXED,
        title_norm,
        artist_norm,
        album_norm,
        genre_norm,
        lyrics_norm,
        path_norm,
        tokenize = 'unicode61'
      );
    ''');

    _db.execute('''
      CREATE TABLE IF NOT EXISTS playlists (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        description TEXT NOT NULL DEFAULT '',
        kind TEXT NOT NULL DEFAULT 'manual',
        smart_rules_json TEXT,
        cover_art_hash TEXT NOT NULL DEFAULT '',
        created_at_ms INTEGER NOT NULL,
        modified_at_ms INTEGER NOT NULL,
        hlc TEXT NOT NULL DEFAULT '',
        deleted_at_hlc TEXT NOT NULL DEFAULT '',
        is_system_smart INTEGER NOT NULL DEFAULT 0
      );
    ''');

    _db.execute('''
      CREATE TABLE IF NOT EXISTS playlist_items (
        id TEXT PRIMARY KEY,
        playlist_id TEXT NOT NULL,
        track_id TEXT NOT NULL,
        lexorank TEXT NOT NULL,
        added_at_ms INTEGER NOT NULL,
        hlc TEXT NOT NULL DEFAULT '',
        deleted_at_hlc TEXT NOT NULL DEFAULT ''
      );
    ''');
    _db.execute('''
      CREATE INDEX IF NOT EXISTS idx_playlist_items_playlist
      ON playlist_items(playlist_id, lexorank);
    ''');

    _db.execute('''
      CREATE TABLE IF NOT EXISTS play_events (
        event_id TEXT PRIMARY KEY,
        track_id TEXT NOT NULL,
        device_id TEXT NOT NULL,
        started_at_ms INTEGER NOT NULL,
        listened_ms INTEGER NOT NULL,
        completed INTEGER NOT NULL DEFAULT 0,
        skipped_early INTEGER NOT NULL DEFAULT 0,
        synced INTEGER NOT NULL DEFAULT 0
      );
    ''');
    _db.execute('''
      CREATE INDEX IF NOT EXISTS idx_play_events_track
      ON play_events(track_id, started_at_ms);
    ''');
    _db.execute('''
      CREATE INDEX IF NOT EXISTS idx_play_events_started
      ON play_events(started_at_ms);
    ''');

    _db.execute('''
      CREATE TABLE IF NOT EXISTS sync_ops_outbox (
        op_id TEXT PRIMARY KEY,
        hlc TEXT NOT NULL,
        device_id TEXT NOT NULL,
        entity_type TEXT NOT NULL,
        entity_id TEXT NOT NULL,
        op_type TEXT NOT NULL,
        payload_json TEXT NOT NULL,
        pushed INTEGER NOT NULL DEFAULT 0
      );
    ''');
    _db.execute('''
      CREATE INDEX IF NOT EXISTS idx_sync_outbox_pushed
      ON sync_ops_outbox(pushed, hlc);
    ''');

    _db.execute('''
      CREATE TABLE IF NOT EXISTS sync_applied_ops (
        op_id TEXT PRIMARY KEY,
        hlc TEXT NOT NULL,
        device_id TEXT NOT NULL,
        applied_at_ms INTEGER NOT NULL
      );
    ''');

    _db.execute('''
      CREATE TABLE IF NOT EXISTS sync_conflicts (
        conflict_id TEXT PRIMARY KEY,
        entity_type TEXT NOT NULL,
        entity_id TEXT NOT NULL,
        field_name TEXT NOT NULL,
        local_value TEXT NOT NULL,
        remote_value TEXT NOT NULL,
        local_hlc TEXT NOT NULL,
        remote_hlc TEXT NOT NULL,
        resolution TEXT NOT NULL,
        created_at_ms INTEGER NOT NULL
      );
    ''');

    _db.execute('''
      CREATE TABLE IF NOT EXISTS sync_devices (
        device_id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        platform TEXT NOT NULL,
        last_sync_ms INTEGER NOT NULL,
        last_hlc TEXT NOT NULL
      );
    ''');

    _db.execute('''
      CREATE TABLE IF NOT EXISTS sync_state (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      );
    ''');

    _db.execute('''
      CREATE TABLE IF NOT EXISTS app_settings (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      );
    ''');

    _db.execute('''
      CREATE TABLE IF NOT EXISTS pins (
        pin_id TEXT PRIMARY KEY,
        target_type TEXT NOT NULL,
        target_id TEXT NOT NULL,
        created_at_ms INTEGER NOT NULL
      );
    ''');
  }

  void _notify(Set<String> tables) {
    if (!_closed && !_tableChangesController.isClosed) {
      _tableChangesController.add(tables);
    }
  }

  void notifyTables(Set<String> tables) => _notify(tables);

  int _txDepth = 0;

  T transaction<T>(T Function() action) {
    final depth = _txDepth;
    if (depth == 0) {
      _db.execute('BEGIN IMMEDIATE;');
    } else {
      _db.execute('SAVEPOINT sp_$depth;');
    }
    _txDepth = depth + 1;
    try {
      final result = action();
      _txDepth = depth;
      if (depth == 0) {
        _db.execute('COMMIT;');
      } else {
        _db.execute('RELEASE SAVEPOINT sp_$depth;');
      }
      return result;
    } catch (_) {
      _txDepth = depth;
      if (depth == 0) {
        _db.execute('ROLLBACK;');
      } else {
        _db.execute('ROLLBACK TO SAVEPOINT sp_$depth;');
        _db.execute('RELEASE SAVEPOINT sp_$depth;');
      }
      rethrow;
    }
  }

  // ── Tracks ────────────────────────────────────────────────────────────────

  void upsertTrack(Track track, {bool notify = true}) {
    _db.execute(
      '''
      INSERT INTO tracks (
        id, content_hash, title, artist, album, album_artist, genre, year,
        track_number, disc_number, duration_ms, file_size, codec, bitrate,
        sample_rate, channels, replaygain_track_db, replaygain_album_db,
        rating, rating_hlc, play_count, skip_count, last_played_at_ms,
        added_at_ms, modified_at_ms, lyrics_lrc, art_hash, source_type,
        local_path, remote_key, remote_drive_id, is_pinned_offline,
        is_cached_offline, cache_last_accessed_at_ms, bookmarks_json,
        waveform_peaks_json, field_hlcs_json, deleted_at_hlc, deleted_at_ms
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT(id) DO UPDATE SET
        content_hash = excluded.content_hash,
        title = excluded.title,
        artist = excluded.artist,
        album = excluded.album,
        album_artist = excluded.album_artist,
        genre = excluded.genre,
        year = excluded.year,
        track_number = excluded.track_number,
        disc_number = excluded.disc_number,
        duration_ms = excluded.duration_ms,
        file_size = excluded.file_size,
        codec = excluded.codec,
        bitrate = excluded.bitrate,
        sample_rate = excluded.sample_rate,
        channels = excluded.channels,
        replaygain_track_db = excluded.replaygain_track_db,
        replaygain_album_db = excluded.replaygain_album_db,
        rating = excluded.rating,
        rating_hlc = excluded.rating_hlc,
        play_count = excluded.play_count,
        skip_count = excluded.skip_count,
        last_played_at_ms = excluded.last_played_at_ms,
        added_at_ms = excluded.added_at_ms,
        modified_at_ms = excluded.modified_at_ms,
        lyrics_lrc = excluded.lyrics_lrc,
        art_hash = excluded.art_hash,
        source_type = excluded.source_type,
        local_path = excluded.local_path,
        remote_key = excluded.remote_key,
        remote_drive_id = excluded.remote_drive_id,
        is_pinned_offline = excluded.is_pinned_offline,
        is_cached_offline = excluded.is_cached_offline,
        cache_last_accessed_at_ms = excluded.cache_last_accessed_at_ms,
        bookmarks_json = excluded.bookmarks_json,
        waveform_peaks_json = excluded.waveform_peaks_json,
        field_hlcs_json = excluded.field_hlcs_json,
        deleted_at_hlc = excluded.deleted_at_hlc,
        deleted_at_ms = excluded.deleted_at_ms;
      ''',
      [
        track.id,
        track.contentHash,
        track.title,
        track.artist,
        track.album,
        track.albumArtist,
        track.genre,
        track.year,
        track.trackNumber,
        track.discNumber,
        track.durationMs,
        track.fileSize,
        track.codec,
        track.bitrate,
        track.sampleRate,
        track.channels,
        track.replayGainTrackDb,
        track.replayGainAlbumDb,
        track.rating,
        track.ratingHlc,
        track.playCount,
        track.skipCount,
        track.lastPlayedAtMs,
        track.addedAtMs,
        track.modifiedAtMs,
        track.lyricsLrc,
        track.artHash,
        track.sourceType.name,
        track.localPath,
        track.remoteKey,
        track.remoteDriveId,
        track.isPinnedOffline ? 1 : 0,
        track.isCachedOffline ? 1 : 0,
        track.cacheLastAccessedAtMs,
        AudioBookmark.encodeList(track.bookmarks),
        jsonEncode(track.waveformPeaks),
        jsonEncode(track.fieldHlcs),
        track.deletedAtHlc,
        track.deletedAtMs,
      ],
    );
    _updateFtsForTrack(track);
    if (notify) _notify({'tracks'});
  }

  void _updateFtsForTrack(Track track) {
    _db.execute('DELETE FROM tracks_fts WHERE track_id = ?;', [track.id]);
    if (track.isDeleted) return;
    _db.execute(
      '''
      INSERT INTO tracks_fts (
        track_id, title_norm, artist_norm, album_norm, genre_norm, lyrics_norm, path_norm
      ) VALUES (?, ?, ?, ?, ?, ?, ?);
      ''',
      [
        track.id,
        ArabicNormalizer.normalize(track.title),
        ArabicNormalizer.normalize('${track.artist} ${track.albumArtist}'),
        ArabicNormalizer.normalize(track.album),
        ArabicNormalizer.normalize(track.genre),
        ArabicNormalizer.normalize(track.lyricsLrc),
        ArabicNormalizer.normalize(track.localPath),
      ],
    );
  }

  void upsertTracksBatch(List<Track> tracks) {
    if (tracks.isEmpty) return;
    transaction(() {
      for (final track in tracks) {
        upsertTrack(track, notify: false);
      }
    });
    _notify({'tracks'});
  }

  Track? getTrackById(String id) {
    final rows = _db.select('SELECT * FROM tracks WHERE id = ? LIMIT 1;', [id]);
    if (rows.isEmpty) return null;
    return _rowToTrack(rows.first);
  }

  Track? getTrackByLocalPath(String localPath) {
    if (localPath.isEmpty) return null;
    final rows = _db.select(
      'SELECT * FROM tracks WHERE local_path = ? AND deleted_at_hlc = "" LIMIT 1;',
      [localPath],
    );
    if (rows.isEmpty) return null;
    return _rowToTrack(rows.first);
  }

  Track? getTrackByContentHash(String contentHash) {
    if (contentHash.isEmpty) return null;
    final rows = _db.select(
      'SELECT * FROM tracks WHERE content_hash = ? AND deleted_at_hlc = "" LIMIT 1;',
      [contentHash],
    );
    if (rows.isEmpty) return null;
    return _rowToTrack(rows.first);
  }

  List<Track> getAllTracks({
    bool includeDeleted = false,
    bool includeDisliked = true,
  }) {
    final conditions = <String>[];
    if (!includeDeleted) conditions.add("deleted_at_hlc = ''");
    if (!includeDisliked) conditions.add('rating != 1');
    final where =
        conditions.isEmpty ? '' : 'WHERE ${conditions.join(' AND ')}';
    final rows = _db.select(
      'SELECT * FROM tracks $where ORDER BY added_at_ms DESC, title ASC;',
    );
    return rows.map(_rowToTrack).toList();
  }

  List<Track> searchTracks(
    String rawQuery, {
    bool includeDisliked = false,
    int? ratingFilter,
    String? codecFilter,
    bool onlyCachedOffline = false,
    int limit = 200,
  }) {
    final ftsQuery = ArabicNormalizer.buildFtsQuery(rawQuery);
    if (ftsQuery.isEmpty) {
      return getAllTracks(includeDisliked: includeDisliked).where((t) {
        if (ratingFilter != null && t.rating != ratingFilter) return false;
        if (codecFilter != null &&
            codecFilter.isNotEmpty &&
            t.codec.toLowerCase() != codecFilter.toLowerCase()) {
          return false;
        }
        if (onlyCachedOffline && !t.isAvailableOffline) return false;
        return true;
      }).take(limit).toList();
    }

    final extraWhere = <String>["t.deleted_at_hlc = ''"];
    final params = <Object?>[ftsQuery];
    if (!includeDisliked) {
      extraWhere.add('t.rating != 1');
    }
    if (ratingFilter != null) {
      extraWhere.add('t.rating = ?');
      params.add(ratingFilter);
    }
    if (codecFilter != null && codecFilter.isNotEmpty) {
      extraWhere.add('LOWER(t.codec) = LOWER(?)');
      params.add(codecFilter);
    }
    if (onlyCachedOffline) {
      extraWhere.add(
        "(t.local_path != '' OR t.is_cached_offline = 1 OR t.source_type = 'sample')",
      );
    }
    params.add(limit);

    try {
      final rows = _db.select(
        '''
        SELECT t.* FROM tracks t
        JOIN tracks_fts f ON t.id = f.track_id
        WHERE tracks_fts MATCH ? AND ${extraWhere.join(' AND ')}
        ORDER BY bm25(tracks_fts, 10.0, 6.0, 4.0, 2.0, 1.5, 1.0), t.rating DESC
        LIMIT ?;
        ''',
        params,
      );
      return rows.map(_rowToTrack).toList();
    } catch (_) {
      // Fallback substring filter if unusual characters appear.
      final needle = ArabicNormalizer.normalize(rawQuery);
      return getAllTracks(includeDisliked: includeDisliked)
          .where((t) {
            final hay = ArabicNormalizer.normalize(
              '${t.title} ${t.artist} ${t.album} ${t.genre} ${t.lyricsLrc}',
            );
            return hay.contains(needle);
          })
          .take(limit)
          .toList();
    }
  }

  Track _rowToTrack(Row row) {
    Map<String, String> fieldHlcs = const {};
    final rawHlcs = row['field_hlcs_json'] as String? ?? '{}';
    try {
      final decoded = jsonDecode(rawHlcs) as Map<String, dynamic>;
      fieldHlcs = decoded.map((k, v) => MapEntry(k, v.toString()));
    } catch (_) {}

    List<double> peaks = const [];
    final rawPeaks = row['waveform_peaks_json'] as String? ?? '[]';
    try {
      final decoded = jsonDecode(rawPeaks) as List<dynamic>;
      peaks = decoded.map((e) => (e as num).toDouble()).toList();
    } catch (_) {}

    return Track(
      id: row['id'] as String,
      contentHash: row['content_hash'] as String? ?? '',
      title: row['title'] as String? ?? '',
      artist: row['artist'] as String? ?? '',
      album: row['album'] as String? ?? '',
      albumArtist: row['album_artist'] as String? ?? '',
      genre: row['genre'] as String? ?? '',
      year: row['year'] as int?,
      trackNumber: row['track_number'] as int?,
      discNumber: row['disc_number'] as int?,
      durationMs: row['duration_ms'] as int? ?? 0,
      fileSize: row['file_size'] as int? ?? 0,
      codec: row['codec'] as String? ?? 'opus',
      bitrate: row['bitrate'] as int? ?? 0,
      sampleRate: row['sample_rate'] as int? ?? 48000,
      channels: row['channels'] as int? ?? 2,
      replayGainTrackDb: (row['replaygain_track_db'] as num?)?.toDouble(),
      replayGainAlbumDb: (row['replaygain_album_db'] as num?)?.toDouble(),
      rating: row['rating'] as int? ?? 0,
      ratingHlc: row['rating_hlc'] as String? ?? '',
      playCount: row['play_count'] as int? ?? 0,
      skipCount: row['skip_count'] as int? ?? 0,
      lastPlayedAtMs: row['last_played_at_ms'] as int?,
      addedAtMs: row['added_at_ms'] as int? ?? 0,
      modifiedAtMs: row['modified_at_ms'] as int? ?? 0,
      lyricsLrc: row['lyrics_lrc'] as String? ?? '',
      artHash: row['art_hash'] as String? ?? '',
      sourceType: TrackSourceType.fromString(row['source_type'] as String?),
      localPath: row['local_path'] as String? ?? '',
      remoteKey: row['remote_key'] as String? ?? '',
      remoteDriveId: row['remote_drive_id'] as String? ?? '',
      isPinnedOffline: (row['is_pinned_offline'] as int? ?? 0) == 1,
      isCachedOffline: (row['is_cached_offline'] as int? ?? 0) == 1,
      cacheLastAccessedAtMs: row['cache_last_accessed_at_ms'] as int?,
      bookmarks: AudioBookmark.decodeList(row['bookmarks_json'] as String?),
      waveformPeaks: peaks,
      fieldHlcs: fieldHlcs,
      deletedAtHlc: row['deleted_at_hlc'] as String? ?? '',
      deletedAtMs: row['deleted_at_ms'] as int?,
    );
  }

  // ── Playlists ─────────────────────────────────────────────────────────────

  void upsertPlaylist(SadaPlaylist playlist, {bool notify = true}) {
    _db.execute(
      '''
      INSERT INTO playlists (
        id, name, description, kind, smart_rules_json, cover_art_hash,
        created_at_ms, modified_at_ms, hlc, deleted_at_hlc, is_system_smart
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT(id) DO UPDATE SET
        name = excluded.name,
        description = excluded.description,
        kind = excluded.kind,
        smart_rules_json = excluded.smart_rules_json,
        cover_art_hash = excluded.cover_art_hash,
        created_at_ms = excluded.created_at_ms,
        modified_at_ms = excluded.modified_at_ms,
        hlc = excluded.hlc,
        deleted_at_hlc = excluded.deleted_at_hlc,
        is_system_smart = excluded.is_system_smart;
      ''',
      [
        playlist.id,
        playlist.name,
        playlist.description,
        playlist.kind.name,
        playlist.smartRules?.encode(),
        playlist.coverArtHash,
        playlist.createdAtMs,
        playlist.modifiedAtMs,
        playlist.hlc,
        playlist.deletedAtHlc,
        playlist.isSystemSmart ? 1 : 0,
      ],
    );
    if (notify) _notify({'playlists'});
  }

  SadaPlaylist? getPlaylistById(String id) {
    final rows =
        _db.select('SELECT * FROM playlists WHERE id = ? LIMIT 1;', [id]);
    if (rows.isEmpty) return null;
    return _rowToPlaylist(rows.first);
  }

  List<SadaPlaylist> getAllPlaylists({bool includeDeleted = false}) {
    final where = includeDeleted ? '' : "WHERE deleted_at_hlc = ''";
    final rows = _db.select(
      'SELECT * FROM playlists $where ORDER BY is_system_smart DESC, created_at_ms ASC;',
    );
    return rows.map(_rowToPlaylist).toList();
  }

  SadaPlaylist _rowToPlaylist(Row row) => SadaPlaylist(
        id: row['id'] as String,
        name: row['name'] as String,
        description: row['description'] as String? ?? '',
        kind: PlaylistKind.fromString(row['kind'] as String?),
        smartRules:
            SmartPlaylistRuleSet.decode(row['smart_rules_json'] as String?),
        coverArtHash: row['cover_art_hash'] as String? ?? '',
        createdAtMs: row['created_at_ms'] as int? ?? 0,
        modifiedAtMs: row['modified_at_ms'] as int? ?? 0,
        hlc: row['hlc'] as String? ?? '',
        deletedAtHlc: row['deleted_at_hlc'] as String? ?? '',
        isSystemSmart: (row['is_system_smart'] as int? ?? 0) == 1,
      );

  void upsertPlaylistItem(PlaylistEntry entry, {bool notify = true}) {
    _db.execute(
      '''
      INSERT INTO playlist_items (
        id, playlist_id, track_id, lexorank, added_at_ms, hlc, deleted_at_hlc
      ) VALUES (?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT(id) DO UPDATE SET
        playlist_id = excluded.playlist_id,
        track_id = excluded.track_id,
        lexorank = excluded.lexorank,
        added_at_ms = excluded.added_at_ms,
        hlc = excluded.hlc,
        deleted_at_hlc = excluded.deleted_at_hlc;
      ''',
      [
        entry.id,
        entry.playlistId,
        entry.trackId,
        entry.lexoRank,
        entry.addedAtMs,
        entry.hlc,
        entry.deletedAtHlc,
      ],
    );
    if (notify) _notify({'playlists'});
  }

  PlaylistEntry? getPlaylistItemById(String id) {
    final rows =
        _db.select('SELECT * FROM playlist_items WHERE id = ? LIMIT 1;', [id]);
    if (rows.isEmpty) return null;
    return _rowToPlaylistEntry(rows.first);
  }

  List<PlaylistEntry> getPlaylistItems(
    String playlistId, {
    bool includeDeleted = false,
  }) {
    final extra = includeDeleted ? '' : "AND deleted_at_hlc = ''";
    final rows = _db.select(
      'SELECT * FROM playlist_items WHERE playlist_id = ? $extra ORDER BY lexorank ASC, id ASC;',
      [playlistId],
    );
    return rows.map(_rowToPlaylistEntry).toList();
  }

  List<PlaylistEntry> getAllPlaylistItems({bool includeDeleted = false}) {
    final where = includeDeleted ? '' : "WHERE deleted_at_hlc = ''";
    final rows = _db.select(
      'SELECT * FROM playlist_items $where ORDER BY playlist_id, lexorank ASC, id ASC;',
    );
    return rows.map(_rowToPlaylistEntry).toList();
  }

  PlaylistEntry _rowToPlaylistEntry(Row row) => PlaylistEntry(
        id: row['id'] as String,
        playlistId: row['playlist_id'] as String,
        trackId: row['track_id'] as String,
        lexoRank: row['lexorank'] as String,
        addedAtMs: row['added_at_ms'] as int? ?? 0,
        hlc: row['hlc'] as String? ?? '',
        deletedAtHlc: row['deleted_at_hlc'] as String? ?? '',
      );

  // ── Play Events (Grow-Only Set) ───────────────────────────────────────────

  /// Inserts a [PlayEvent] if `eventId` is not already present, and atomically
  /// updates the track's combined `play_count` / `skip_count` / `last_played_at_ms`.
  /// Returns `true` if newly inserted (idempotent on repeated sync replay).
  bool insertPlayEventIfNew(PlayEvent event, {bool notify = true}) {
    return transaction(() {
      final existing = _db.select(
        'SELECT 1 FROM play_events WHERE event_id = ? LIMIT 1;',
        [event.eventId],
      );
      if (existing.isNotEmpty) return false;

      _db.execute(
        '''
        INSERT INTO play_events (
          event_id, track_id, device_id, started_at_ms, listened_ms,
          completed, skipped_early, synced
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?);
        ''',
        [
          event.eventId,
          event.trackId,
          event.deviceId,
          event.startedAtMs,
          event.listenedMs,
          event.completed ? 1 : 0,
          event.skippedEarly ? 1 : 0,
          event.synced ? 1 : 0,
        ],
      );

      final playInc = (event.completed || event.listenedMs >= 15000) ? 1 : 0;
      final skipInc = event.skippedEarly ? 1 : 0;
      _db.execute(
        '''
        UPDATE tracks SET
          play_count = play_count + ?,
          skip_count = skip_count + ?,
          last_played_at_ms = MAX(COALESCE(last_played_at_ms, 0), ?)
        WHERE id = ?;
        ''',
        [playInc, skipInc, event.startedAtMs, event.trackId],
      );
      if (notify) _notify({'play_events', 'tracks'});
      return true;
    });
  }

  List<PlayEvent> getAllPlayEvents({int? sinceMs, String? deviceId}) {
    final conds = <String>[];
    final args = <Object?>[];
    if (sinceMs != null) {
      conds.add('started_at_ms >= ?');
      args.add(sinceMs);
    }
    if (deviceId != null && deviceId.isNotEmpty) {
      conds.add('device_id = ?');
      args.add(deviceId);
    }
    final where = conds.isEmpty ? '' : 'WHERE ${conds.join(' AND ')}';
    final rows = _db.select(
      'SELECT * FROM play_events $where ORDER BY started_at_ms DESC;',
      args,
    );
    return rows.map(_rowToPlayEvent).toList();
  }

  void reassignTrackReferences(String oldTrackId, String newTrackId) {
    transaction(() {
      _db.execute(
        'UPDATE play_events SET track_id = ? WHERE track_id = ?;',
        [newTrackId, oldTrackId],
      );
      _db.execute(
        'UPDATE playlist_items SET track_id = ? WHERE track_id = ?;',
        [newTrackId, oldTrackId],
      );
      recomputeTrackCounts(newTrackId, notify: false);
    });
    _notify({'tracks', 'play_events', 'playlists'});
  }

  void recomputeTrackCounts(String trackId, {bool notify = true}) {
    final row = _db.select(
      '''
      SELECT
        COALESCE(SUM(CASE WHEN completed = 1 OR listened_ms >= 15000 THEN 1 ELSE 0 END), 0) AS plays,
        COALESCE(SUM(CASE WHEN skipped_early = 1 THEN 1 ELSE 0 END), 0) AS skips,
        MAX(started_at_ms) AS last_ms
      FROM play_events
      WHERE track_id = ?;
      ''',
      [trackId],
    ).first;
    _db.execute(
      '''
      UPDATE tracks SET
        play_count = ?,
        skip_count = ?,
        last_played_at_ms = COALESCE(?, last_played_at_ms)
      WHERE id = ?;
      ''',
      [
        row['plays'] as int,
        row['skips'] as int,
        row['last_ms'] as int?,
        trackId,
      ],
    );
    if (notify) _notify({'tracks'});
  }

  PlayEvent _rowToPlayEvent(Row row) => PlayEvent(
        eventId: row['event_id'] as String,
        trackId: row['track_id'] as String,
        deviceId: row['device_id'] as String,
        startedAtMs: row['started_at_ms'] as int,
        listenedMs: row['listened_ms'] as int,
        completed: (row['completed'] as int? ?? 0) == 1,
        skippedEarly: (row['skipped_early'] as int? ?? 0) == 1,
        synced: (row['synced'] as int? ?? 0) == 1,
      );

  // ── Sync Outbox / Applied Ops / Conflicts / Devices / State ──────────────

  void enqueueOutboxOp(SyncOp op, {bool notify = true}) {
    _db.execute(
      '''
      INSERT OR REPLACE INTO sync_ops_outbox (
        op_id, hlc, device_id, entity_type, entity_id, op_type, payload_json, pushed
      ) VALUES (?, ?, ?, ?, ?, ?, ?, 0);
      ''',
      [
        op.opId,
        op.hlc,
        op.deviceId,
        op.entityType,
        op.entityId,
        op.opType.name,
        jsonEncode(op.payload),
      ],
    );
    if (notify) _notify({'sync_outbox'});
  }

  List<SyncOp> getPendingOutboxOps({int limit = 500}) {
    final rows = _db.select(
      'SELECT * FROM sync_ops_outbox WHERE pushed = 0 ORDER BY hlc ASC LIMIT ?;',
      [limit],
    );
    return rows.map((r) {
      Map<String, dynamic> payload = const {};
      try {
        payload =
            jsonDecode(r['payload_json'] as String) as Map<String, dynamic>;
      } catch (_) {}
      return SyncOp(
        opId: r['op_id'] as String,
        hlc: r['hlc'] as String,
        deviceId: r['device_id'] as String,
        entityType: r['entity_type'] as String,
        entityId: r['entity_id'] as String,
        opType: SyncOpType.values.firstWhere(
          (v) => v.name == r['op_type'],
          orElse: () => SyncOpType.setTrackField,
        ),
        payload: payload,
      );
    }).toList();
  }

  int getPendingOutboxCount() {
    final rows = _db.select(
      'SELECT COUNT(*) AS cnt FROM sync_ops_outbox WHERE pushed = 0;',
    );
    return rows.first['cnt'] as int? ?? 0;
  }

  void markOutboxOpsPushed(List<String> opIds) {
    if (opIds.isEmpty) return;
    transaction(() {
      for (final id in opIds) {
        _db.execute(
          'UPDATE sync_ops_outbox SET pushed = 1 WHERE op_id = ?;',
          [id],
        );
      }
    });
    _notify({'sync_outbox'});
  }

  bool hasAppliedOp(String opId) {
    final rows = _db.select(
      'SELECT 1 FROM sync_applied_ops WHERE op_id = ? LIMIT 1;',
      [opId],
    );
    return rows.isNotEmpty;
  }

  void markAppliedOp(String opId, String hlc, String deviceId, int appliedAtMs) {
    _db.execute(
      '''
      INSERT OR IGNORE INTO sync_applied_ops (op_id, hlc, device_id, applied_at_ms)
      VALUES (?, ?, ?, ?);
      ''',
      [opId, hlc, deviceId, appliedAtMs],
    );
  }

  void insertSyncConflict(SyncConflict conflict, {bool notify = true}) {
    _db.execute(
      '''
      INSERT OR REPLACE INTO sync_conflicts (
        conflict_id, entity_type, entity_id, field_name, local_value,
        remote_value, local_hlc, remote_hlc, resolution, created_at_ms
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
      ''',
      [
        conflict.conflictId,
        conflict.entityType,
        conflict.entityId,
        conflict.fieldName,
        conflict.localValue,
        conflict.remoteValue,
        conflict.localHlc,
        conflict.remoteHlc,
        conflict.resolution.name,
        conflict.createdAtMs,
      ],
    );
    if (notify) _notify({'sync_conflicts'});
  }

  void updateSyncConflictResolution(
    String conflictId,
    ConflictResolution resolution,
  ) {
    _db.execute(
      'UPDATE sync_conflicts SET resolution = ? WHERE conflict_id = ?;',
      [resolution.name, conflictId],
    );
    _notify({'sync_conflicts'});
  }

  List<SyncConflict> getSyncConflicts({int limit = 100}) {
    final rows = _db.select(
      'SELECT * FROM sync_conflicts ORDER BY created_at_ms DESC LIMIT ?;',
      [limit],
    );
    return rows
        .map(
          (r) => SyncConflict(
            conflictId: r['conflict_id'] as String,
            entityType: r['entity_type'] as String,
            entityId: r['entity_id'] as String,
            fieldName: r['field_name'] as String,
            localValue: r['local_value'] as String,
            remoteValue: r['remote_value'] as String,
            localHlc: r['local_hlc'] as String,
            remoteHlc: r['remote_hlc'] as String,
            resolution: ConflictResolution.values.firstWhere(
              (v) => v.name == r['resolution'],
              orElse: () => ConflictResolution.autoRemoteWon,
            ),
            createdAtMs: r['created_at_ms'] as int,
          ),
        )
        .toList();
  }

  void upsertSyncDevice(SyncDevice device) {
    _db.execute(
      '''
      INSERT OR REPLACE INTO sync_devices (device_id, name, platform, last_sync_ms, last_hlc)
      VALUES (?, ?, ?, ?, ?);
      ''',
      [
        device.deviceId,
        device.name,
        device.platform,
        device.lastSyncMs,
        device.lastHlc,
      ],
    );
    _notify({'sync_devices'});
  }

  List<SyncDevice> getSyncDevices() {
    final rows = _db.select(
      'SELECT * FROM sync_devices ORDER BY last_sync_ms DESC;',
    );
    return rows
        .map(
          (r) => SyncDevice(
            deviceId: r['device_id'] as String,
            name: r['name'] as String,
            platform: r['platform'] as String,
            lastSyncMs: r['last_sync_ms'] as int,
            lastHlc: r['last_hlc'] as String,
          ),
        )
        .toList();
  }

  String? getSyncState(String key) {
    final rows = _db.select(
      'SELECT value FROM sync_state WHERE key = ? LIMIT 1;',
      [key],
    );
    return rows.isEmpty ? null : rows.first['value'] as String?;
  }

  void setSyncState(String key, String value) {
    _db.execute(
      'INSERT OR REPLACE INTO sync_state (key, value) VALUES (?, ?);',
      [key, value],
    );
  }

  // ── Settings & Pins ───────────────────────────────────────────────────────

  String? getSetting(String key) {
    final rows = _db.select(
      'SELECT value FROM app_settings WHERE key = ? LIMIT 1;',
      [key],
    );
    return rows.isEmpty ? null : rows.first['value'] as String?;
  }

  void setSetting(String key, String value, {bool notify = true}) {
    _db.execute(
      'INSERT OR REPLACE INTO app_settings (key, value) VALUES (?, ?);',
      [key, value],
    );
    if (notify) _notify({'settings'});
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _tableChangesController.close();
    _db.close();
  }
}
