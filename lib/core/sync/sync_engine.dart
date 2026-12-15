import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../database/sada_database.dart';
import '../models/playlist.dart';
import '../models/stats_models.dart';
import '../models/sync_models.dart';
import '../models/track.dart';
import 'hlc.dart';
import 'lexorank.dart';
import 'sync_backend.dart';

/// Offline-first CRDT replication engine:
/// - Tracks & Ratings: Field-level LWW-Element-Map + Tombstones + Conflict Audit
/// - Play Events & Listening History: Grow-Only Set (G-Set)
/// - Playlists: OR-Set + LexoRank fractional ordering
/// - Audio Blobs & Cover Art: Content-addressed SHA-256 deduplicated storage
class SyncEngine {
  SyncEngine({
    required this.db,
    required this.deviceId,
    required this.deviceName,
    required this.platformName,
    this.artworkCacheDir,
    this.audioCacheDir,
    SyncBackend? backend,
    int Function()? nowMsProvider,
  })  : _nowMs = nowMsProvider ?? (() => DateTime.now().millisecondsSinceEpoch),
        clock = HlcClock(
          deviceId: deviceId,
          initialHlc: db.getSyncState('hlc_cursor'),
          nowMsProvider: nowMsProvider,
        ) {
    _backend = backend;
  }

  final SadaDatabase db;
  final String deviceId;
  final String deviceName;
  final String platformName;
  final Directory? artworkCacheDir;
  final Directory? audioCacheDir;
  final int Function() _nowMs;
  final HlcClock clock;

  SyncBackend? _backend;
  static const _uuid = Uuid();
  bool _syncing = false;

  final StreamController<SyncStatusSnapshot> _statusController =
      StreamController<SyncStatusSnapshot>.broadcast(sync: true);
  SyncStatusSnapshot _status = const SyncStatusSnapshot();

  SyncStatusSnapshot get status => _status;
  Stream<SyncStatusSnapshot> get statusStream => _statusController.stream;

  void setBackend(SyncBackend? backend) {
    _backend = backend;
    _emitStatus(
      _status.copyWith(
        backendType: backend?.type ?? SyncBackendType.none,
        pendingOutboxCount: db.getPendingOutboxCount(),
      ),
    );
  }

  SyncBackend? get backend => _backend;

  void _emitStatus(SyncStatusSnapshot next) {
    _status = next;
    if (!_statusController.isClosed) {
      _statusController.add(next);
    }
  }

  HlcTimestamp _nextTick() {
    final ts = clock.tick();
    db.setSyncState('hlc_cursor', ts.encode());
    return ts;
  }

  // ── Local CRDT Mutations ──────────────────────────────────────────────────

  Track upsertTrackLocal(Track track) {
    final hlc = _nextTick().encode();
    final now = _nowMs();
    final hlcs = Map<String, String>.from(track.fieldHlcs);
    for (final field in const [
      'title',
      'artist',
      'album',
      'albumArtist',
      'genre',
      'year',
      'trackNumber',
      'discNumber',
      'rating',
      'lyricsLrc',
      'artHash',
      'bookmarks',
      'replayGainTrackDb',
      'replayGainAlbumDb',
    ]) {
      hlcs[field] = hlc;
    }
    final stamped = track.copyWith(
      modifiedAtMs: now,
      ratingHlc: track.ratingHlc.isEmpty ? hlc : track.ratingHlc,
      fieldHlcs: hlcs,
    );

    db.transaction(() {
      db.upsertTrack(stamped);
      final op = SyncOp(
        opId: _uuid.v4(),
        hlc: hlc,
        deviceId: deviceId,
        entityType: 'track',
        entityId: stamped.id,
        opType: SyncOpType.upsertTrack,
        payload: stamped.toSyncMetadataMap(),
      );
      db.enqueueOutboxOp(op);
      db.markAppliedOp(op.opId, hlc, deviceId, now);
    });
    _refreshPendingCount();
    return stamped;
  }

  Track? updateTrackFieldLocal(
    String trackId,
    String fieldName,
    Object? value,
  ) {
    final existing = db.getTrackById(trackId);
    if (existing == null) return null;
    final hlc = _nextTick().encode();
    final now = _nowMs();
    final next = _applyFieldToTrack(existing, fieldName, value, hlc, now);

    db.transaction(() {
      db.upsertTrack(next);
      final op = SyncOp(
        opId: _uuid.v4(),
        hlc: hlc,
        deviceId: deviceId,
        entityType: 'track',
        entityId: trackId,
        opType: SyncOpType.setTrackField,
        payload: {'field': fieldName, 'value': value},
      );
      db.enqueueOutboxOp(op);
      db.markAppliedOp(op.opId, hlc, deviceId, now);
    });
    _refreshPendingCount();
    return next;
  }

  Track? updateTrackFieldsLocal(
    String trackId,
    Map<String, Object?> updates,
  ) {
    var current = db.getTrackById(trackId);
    if (current == null) return null;
    for (final entry in updates.entries) {
      current = updateTrackFieldLocal(trackId, entry.key, entry.value);
    }
    return current;
  }

  Track? updateTrackRatingLocal(String trackId, int rating) {
    return updateTrackFieldLocal(trackId, 'rating', rating.clamp(0, 5));
  }

  Track? softDeleteTrackLocal(String trackId) {
    final existing = db.getTrackById(trackId);
    if (existing == null) return null;
    final hlc = _nextTick().encode();
    final now = _nowMs();
    final next = existing.copyWith(
      deletedAtHlc: hlc,
      deletedAtMs: now,
      modifiedAtMs: now,
    );
    db.transaction(() {
      db.upsertTrack(next);
      final op = SyncOp(
        opId: _uuid.v4(),
        hlc: hlc,
        deviceId: deviceId,
        entityType: 'track',
        entityId: trackId,
        opType: SyncOpType.deleteTrack,
        payload: {'deletedAtMs': now},
      );
      db.enqueueOutboxOp(op);
      db.markAppliedOp(op.opId, hlc, deviceId, now);
    });
    _refreshPendingCount();
    return next;
  }

  Track? restoreTrackLocal(String trackId) {
    final existing = db.getTrackById(trackId);
    if (existing == null) return null;
    final hlc = _nextTick().encode();
    final now = _nowMs();
    final next = existing.copyWith(clearDeleted: true, modifiedAtMs: now);
    db.transaction(() {
      db.upsertTrack(next);
      final op = SyncOp(
        opId: _uuid.v4(),
        hlc: hlc,
        deviceId: deviceId,
        entityType: 'track',
        entityId: trackId,
        opType: SyncOpType.restoreTrack,
        payload: {'restoredAtMs': now},
      );
      db.enqueueOutboxOp(op);
      db.markAppliedOp(op.opId, hlc, deviceId, now);
    });
    _refreshPendingCount();
    return next;
  }

  SadaPlaylist upsertPlaylistLocal(SadaPlaylist playlist) {
    final hlc = _nextTick().encode();
    final now = _nowMs();
    final stamped = playlist.copyWith(modifiedAtMs: now, hlc: hlc);
    db.transaction(() {
      db.upsertPlaylist(stamped);
      final op = SyncOp(
        opId: _uuid.v4(),
        hlc: hlc,
        deviceId: deviceId,
        entityType: 'playlist',
        entityId: stamped.id,
        opType: SyncOpType.upsertPlaylist,
        payload: {
          'id': stamped.id,
          'name': stamped.name,
          'description': stamped.description,
          'kind': stamped.kind.name,
          'smartRules': stamped.smartRules?.toJson(),
          'coverArtHash': stamped.coverArtHash,
          'createdAtMs': stamped.createdAtMs,
          'modifiedAtMs': stamped.modifiedAtMs,
          'isSystemSmart': stamped.isSystemSmart,
        },
      );
      db.enqueueOutboxOp(op);
      db.markAppliedOp(op.opId, hlc, deviceId, now);
    });
    _refreshPendingCount();
    return stamped;
  }

  void deletePlaylistLocal(String playlistId) {
    final existing = db.getPlaylistById(playlistId);
    if (existing == null) return;
    final hlc = _nextTick().encode();
    final now = _nowMs();
    db.transaction(() {
      db.upsertPlaylist(existing.copyWith(deletedAtHlc: hlc, modifiedAtMs: now));
      final op = SyncOp(
        opId: _uuid.v4(),
        hlc: hlc,
        deviceId: deviceId,
        entityType: 'playlist',
        entityId: playlistId,
        opType: SyncOpType.deletePlaylist,
        payload: {'deletedAtMs': now},
      );
      db.enqueueOutboxOp(op);
      db.markAppliedOp(op.opId, hlc, deviceId, now);
    });
    _refreshPendingCount();
  }

  PlaylistEntry addTrackToPlaylistLocal(String playlistId, String trackId) {
    final items = db.getPlaylistItems(playlistId);
    final lastRank = items.isEmpty ? null : items.last.lexoRank;
    final rank = lastRank == null ? LexoRank.initialRank : LexoRank.after(lastRank);
    final now = _nowMs();
    final hlc = _nextTick().encode();
    final entry = PlaylistEntry(
      id: _uuid.v4(),
      playlistId: playlistId,
      trackId: trackId,
      lexoRank: rank,
      addedAtMs: now,
      hlc: hlc,
    );
    db.transaction(() {
      db.upsertPlaylistItem(entry);
      final op = SyncOp(
        opId: _uuid.v4(),
        hlc: hlc,
        deviceId: deviceId,
        entityType: 'playlist_item',
        entityId: entry.id,
        opType: SyncOpType.upsertPlaylistItem,
        payload: {
          'id': entry.id,
          'playlistId': entry.playlistId,
          'trackId': entry.trackId,
          'lexoRank': entry.lexoRank,
          'addedAtMs': entry.addedAtMs,
        },
      );
      db.enqueueOutboxOp(op);
      db.markAppliedOp(op.opId, hlc, deviceId, now);
    });
    _refreshPendingCount();
    return entry;
  }

  void reorderPlaylistItemLocal(
    String playlistId,
    int oldIndex,
    int newIndex,
  ) {
    final items = db.getPlaylistItems(playlistId);
    if (oldIndex < 0 ||
        oldIndex >= items.length ||
        newIndex < 0 ||
        newIndex >= items.length ||
        oldIndex == newIndex) {
      return;
    }
    final moved = items.removeAt(oldIndex);
    items.insert(newIndex, moved);
    final prevRank = newIndex > 0 ? items[newIndex - 1].lexoRank : null;
    final nextRank =
        newIndex < items.length - 1 ? items[newIndex + 1].lexoRank : null;
    final newRank = LexoRank.between(prevRank, nextRank);
    final hlc = _nextTick().encode();
    final now = _nowMs();
    final updated = moved.copyWith(lexoRank: newRank, hlc: hlc);

    db.transaction(() {
      db.upsertPlaylistItem(updated);
      final op = SyncOp(
        opId: _uuid.v4(),
        hlc: hlc,
        deviceId: deviceId,
        entityType: 'playlist_item',
        entityId: updated.id,
        opType: SyncOpType.upsertPlaylistItem,
        payload: {
          'id': updated.id,
          'playlistId': updated.playlistId,
          'trackId': updated.trackId,
          'lexoRank': updated.lexoRank,
          'addedAtMs': updated.addedAtMs,
        },
      );
      db.enqueueOutboxOp(op);
      db.markAppliedOp(op.opId, hlc, deviceId, now);
    });
    _refreshPendingCount();
  }

  void removePlaylistItemLocal(String entryId) {
    final existing = db.getPlaylistItemById(entryId);
    if (existing == null) return;
    final hlc = _nextTick().encode();
    final now = _nowMs();
    db.transaction(() {
      db.upsertPlaylistItem(existing.copyWith(deletedAtHlc: hlc));
      final op = SyncOp(
        opId: _uuid.v4(),
        hlc: hlc,
        deviceId: deviceId,
        entityType: 'playlist_item',
        entityId: entryId,
        opType: SyncOpType.deletePlaylistItem,
        payload: {'playlistId': existing.playlistId},
      );
      db.enqueueOutboxOp(op);
      db.markAppliedOp(op.opId, hlc, deviceId, now);
    });
    _refreshPendingCount();
  }

  PlayEvent recordPlayEventLocal({
    required String trackId,
    required int startedAtMs,
    required int listenedMs,
    required bool completed,
    required bool skippedEarly,
  }) {
    final hlc = _nextTick().encode();
    final now = _nowMs();
    final event = PlayEvent(
      eventId: _uuid.v4(),
      trackId: trackId,
      deviceId: deviceId,
      startedAtMs: startedAtMs,
      listenedMs: listenedMs,
      completed: completed,
      skippedEarly: skippedEarly,
      synced: false,
    );
    db.transaction(() {
      db.insertPlayEventIfNew(event);
      final op = SyncOp(
        opId: event.eventId,
        hlc: hlc,
        deviceId: deviceId,
        entityType: 'play_event',
        entityId: event.eventId,
        opType: SyncOpType.recordPlayEvent,
        payload: event.toJson(),
      );
      db.enqueueOutboxOp(op);
      db.markAppliedOp(op.opId, hlc, deviceId, now);
    });
    _refreshPendingCount();
    return event;
  }

  void resolveConflict(String conflictId, {required bool keepLocal}) {
    final all = db.getSyncConflicts(limit: 500);
    final conflict =
        all.where((c) => c.conflictId == conflictId).firstOrNull;
    if (conflict == null) return;
    if (conflict.entityType == 'track') {
      final chosenRaw = keepLocal ? conflict.localValue : conflict.remoteValue;
      final parsedVal = _parseConflictFieldValue(conflict.fieldName, chosenRaw);
      updateTrackFieldLocal(conflict.entityId, conflict.fieldName, parsedVal);
    }
    db.updateSyncConflictResolution(
      conflictId,
      keepLocal ? ConflictResolution.keptLocal : ConflictResolution.keptRemote,
    );
  }

  Object? _parseConflictFieldValue(String fieldName, String raw) {
    if (raw == 'null') return null;
    if (fieldName == 'rating' ||
        fieldName == 'year' ||
        fieldName == 'trackNumber' ||
        fieldName == 'discNumber') {
      return int.tryParse(raw);
    }
    if (fieldName == 'replayGainTrackDb' || fieldName == 'replayGainAlbumDb') {
      return double.tryParse(raw);
    }
    return raw;
  }

  void _refreshPendingCount() {
    _emitStatus(
      _status.copyWith(pendingOutboxCount: db.getPendingOutboxCount()),
    );
  }

  // ── Remote Replication (Push + Pull + Blobs + Compaction) ─────────────────

  Future<SyncStatusSnapshot> syncNow({
    bool uploadAudioBlobs = true,
    bool compactSnapshot = false,
  }) async {
    final backend = _backend;
    if (backend == null) {
      final snap = _status.copyWith(
        phase: SyncPhase.offline,
        lastSummary: 'No cloud sync backend configured',
        pendingOutboxCount: db.getPendingOutboxCount(),
      );
      _emitStatus(snap);
      return snap;
    }
    if (_syncing) return _status;
    _syncing = true;

    var uploadedBytes = 0;
    var downloadedBytes = 0;
    var pushedOps = 0;
    var pulledOps = 0;

    try {
      _emitStatus(
        _status.copyWith(
          phase: SyncPhase.syncing,
          backendType: backend.type,
          progressFraction: 0.05,
          clearError: true,
        ),
      );

      // 1. Push pending outbox ops as gzipped JSONL batch.
      final pending = db.getPendingOutboxOps(limit: 1000);
      if (pending.isNotEmpty) {
        final batchHlc = pending.last.hlc.replaceAll(':', '_');
        final batchId = _uuid.v4().substring(0, 8);
        final opPath = 'ops/$deviceId/${batchHlc}_$batchId.jsonl.gz';
        final jsonl = pending.map((op) => jsonEncode(op.toJson())).join('\n');
        final gz = Uint8List.fromList(gzip.encode(utf8.encode(jsonl)));
        await backend.putObject(
          opPath,
          gz,
          contentType: 'application/gzip',
        );
        uploadedBytes += gz.length;
        pushedOps = pending.length;
        db.markOutboxOpsPushed(pending.map((o) => o.opId).toList());
      }

      _emitStatus(_status.copyWith(progressFraction: 0.30));

      // 2. Upload content-addressed audio blobs & artwork (SHA-256 deduplicated).
      if (uploadAudioBlobs) {
        final localTracks = db
            .getAllTracks(includeDeleted: false, includeDisliked: true)
            .where(
              (t) =>
                  t.sourceType != TrackSourceType.sample &&
                  t.localPath.isNotEmpty &&
                  t.contentHash.isNotEmpty,
            )
            .toList();

        for (final t in localTracks) {
          final file = File(t.localPath);
          if (!await file.exists()) continue;
          final shard = t.contentHash.length >= 2
              ? t.contentHash.substring(0, 2)
              : '00';
          final ext = p.extension(t.localPath).replaceFirst('.', '');
          final blobKey = 'blobs/$shard/${t.contentHash}.${ext.isEmpty ? t.codec : ext}';
          if (t.remoteKey != blobKey) {
            final exists = await backend.headObject(blobKey);
            if (!exists) {
              final bytes = await file.readAsBytes();
              await backend.putObject(blobKey, bytes);
              uploadedBytes += bytes.length;
            }
            db.upsertTrack(t.copyWith(remoteKey: blobKey), notify: false);
          }

          if (t.artHash.isNotEmpty && artworkCacheDir != null) {
            final artShard =
                t.artHash.length >= 2 ? t.artHash.substring(0, 2) : '00';
            final artKey = 'art/$artShard/${t.artHash}.img';
            final artFile = File(p.join(artworkCacheDir!.path, '${t.artHash}.img'));
            if (await artFile.exists() && !(await backend.headObject(artKey))) {
              final artBytes = await artFile.readAsBytes();
              await backend.putObject(artKey, artBytes);
              uploadedBytes += artBytes.length;
            }
          }
        }
      }

      _emitStatus(_status.copyWith(progressFraction: 0.55));

      // 3. Bootstrap from latest snapshot if this device has never synced snapshot.
      final hasBootstrapped =
          db.getSyncState('snapshot_bootstrapped_${backend.type.name}') == '1';
      if (!hasBootstrapped) {
        final snapBytes = await backend.getObject('snapshots/latest.json.gz');
        if (snapBytes != null) {
          downloadedBytes += snapBytes.length;
          _applySnapshotBytes(snapBytes);
        }
        db.setSyncState('snapshot_bootstrapped_${backend.type.name}', '1');
      }

      // 4. Pull & apply remote op batches not yet applied on this device.
      final remoteBatchObjects = await backend.listObjects('ops/');
      remoteBatchObjects.sort((a, b) => a.path.compareTo(b.path));
      final appliedBatchesKey = 'applied_batches_${backend.type.name}';
      final appliedBatchesRaw = db.getSyncState(appliedBatchesKey) ?? '[]';
      final appliedBatches =
          (jsonDecode(appliedBatchesRaw) as List<dynamic>).cast<String>().toSet();

      final newOps = <SyncOp>[];
      for (final obj in remoteBatchObjects) {
        if (appliedBatches.contains(obj.path)) continue;
        // Skip our own batch if we have never lost local state? No, reading
        // idempotently via sync_applied_ops lets even reinstalled devices restore!
        final gzBytes = await backend.getObject(obj.path);
        if (gzBytes == null) continue;
        downloadedBytes += gzBytes.length;
        final text = utf8.decode(gzip.decode(gzBytes));
        for (final line in text.split('\n')) {
          final trimmed = line.trim();
          if (trimmed.isEmpty) continue;
          try {
            newOps.add(SyncOp.fromJson(jsonDecode(trimmed) as Map<String, dynamic>));
          } catch (_) {}
        }
        appliedBatches.add(obj.path);
      }

      if (newOps.isNotEmpty) {
        newOps.sort(
          (a, b) => HlcTimestamp.compareStrings(a.hlc, b.hlc),
        );
        pulledOps = applyRemoteOps(newOps);
      }
      db.setSyncState(appliedBatchesKey, jsonEncode(appliedBatches.toList()));

      _emitStatus(_status.copyWith(progressFraction: 0.85));

      // 5. Register device heartbeat & optionally write compacted snapshot.
      final devInfo = SyncDevice(
        deviceId: deviceId,
        name: deviceName,
        platform: platformName,
        lastSyncMs: _nowMs(),
        lastHlc: clock.currentString,
      );
      db.upsertSyncDevice(devInfo);
      final devBytes = Uint8List.fromList(utf8.encode(jsonEncode(devInfo.toJson())));
      await backend.putObject(
        'devices/$deviceId.json',
        devBytes,
        contentType: 'application/json',
      );
      uploadedBytes += devBytes.length;

      // Also fetch peer device descriptors.
      final peerDevs = await backend.listObjects('devices/');
      for (final meta in peerDevs) {
        if (meta.path == 'devices/$deviceId.json') continue;
        final raw = await backend.getObject(meta.path);
        if (raw != null) {
          try {
            db.upsertSyncDevice(
              SyncDevice.fromJson(
                jsonDecode(utf8.decode(raw)) as Map<String, dynamic>,
              ),
            );
          } catch (_) {}
        }
      }

      if (compactSnapshot || (remoteBatchObjects.length >= 25)) {
        final snapBytes = buildSnapshotBytes();
        await backend.putObject(
          'snapshots/latest.json.gz',
          snapBytes,
          contentType: 'application/gzip',
        );
        uploadedBytes += snapBytes.length;
      }

      final done = SyncStatusSnapshot(
        phase: SyncPhase.idle,
        backendType: backend.type,
        pendingOutboxCount: db.getPendingOutboxCount(),
        lastSyncAtMs: _nowMs(),
        lastSummary: 'Pushed $pushedOps ops, pulled $pulledOps ops',
        progressFraction: 1.0,
        bytesUploaded: uploadedBytes,
        bytesDownloaded: downloadedBytes,
      );
      _emitStatus(done);
      return done;
    } catch (e) {
      final err = SyncStatusSnapshot(
        phase: SyncPhase.error,
        backendType: backend.type,
        pendingOutboxCount: db.getPendingOutboxCount(),
        lastSyncAtMs: _status.lastSyncAtMs,
        lastSummary: 'Sync paused (offline/retry queued)',
        lastError: e.toString(),
        progressFraction: 0.0,
      );
      _emitStatus(err);
      return err;
    } finally {
      _syncing = false;
    }
  }

  /// Applies a sorted list of remote [SyncOp]s using deterministic CRDT rules.
  /// Returns count of newly applied operations.
  int applyRemoteOps(List<SyncOp> ops) {
    var appliedCount = 0;
    final now = _nowMs();

    db.transaction(() {
      for (final op in ops) {
        if (db.hasAppliedOp(op.opId)) continue;
        clock.receive(op.hlc);

        switch (op.opType) {
          case SyncOpType.upsertTrack:
            _applyRemoteUpsertTrack(op, now);
          case SyncOpType.setTrackField:
            _applyRemoteSetTrackField(op, now);
          case SyncOpType.deleteTrack:
            _applyRemoteDeleteTrack(op, now);
          case SyncOpType.restoreTrack:
            _applyRemoteRestoreTrack(op, now);
          case SyncOpType.upsertPlaylist:
            _applyRemoteUpsertPlaylist(op);
          case SyncOpType.deletePlaylist:
            _applyRemoteDeletePlaylist(op);
          case SyncOpType.upsertPlaylistItem:
            _applyRemoteUpsertPlaylistItem(op);
          case SyncOpType.deletePlaylistItem:
            _applyRemoteDeletePlaylistItem(op);
          case SyncOpType.recordPlayEvent:
            final ev = PlayEvent.fromJson(op.payload);
            db.insertPlayEventIfNew(ev, notify: false);
        }

        db.markAppliedOp(op.opId, op.hlc, op.deviceId, now);
        appliedCount++;
      }
      db.setSyncState('hlc_cursor', clock.currentString);
    });

    if (appliedCount > 0) {
      db.notifyTables({'tracks', 'playlists', 'play_events', 'sync_conflicts'});
    }
    return appliedCount;
  }

  void _applyRemoteUpsertTrack(SyncOp op, int now) {
    final pMap = op.payload;
    final id = pMap['id'] as String? ?? op.entityId;
    final existing = db.getTrackById(id);
    final incomingHlcs = ((pMap['fieldHlcs'] as Map<String, dynamic>?) ?? const {})
        .map((k, v) => MapEntry(k, v.toString()));

    if (existing == null) {
      final track = Track(
        id: id,
        contentHash: pMap['contentHash'] as String? ?? '',
        title: pMap['title'] as String? ?? 'Untitled',
        artist: pMap['artist'] as String? ?? 'Unknown Artist',
        album: pMap['album'] as String? ?? 'Unknown Album',
        albumArtist: pMap['albumArtist'] as String? ?? '',
        genre: pMap['genre'] as String? ?? '',
        year: (pMap['year'] as num?)?.toInt(),
        trackNumber: (pMap['trackNumber'] as num?)?.toInt(),
        discNumber: (pMap['discNumber'] as num?)?.toInt(),
        durationMs: (pMap['durationMs'] as num?)?.toInt() ?? 0,
        fileSize: (pMap['fileSize'] as num?)?.toInt() ?? 0,
        codec: pMap['codec'] as String? ?? 'opus',
        bitrate: (pMap['bitrate'] as num?)?.toInt() ?? 0,
        sampleRate: (pMap['sampleRate'] as num?)?.toInt() ?? 48000,
        channels: (pMap['channels'] as num?)?.toInt() ?? 2,
        replayGainTrackDb: (pMap['replayGainTrackDb'] as num?)?.toDouble(),
        replayGainAlbumDb: (pMap['replayGainAlbumDb'] as num?)?.toDouble(),
        rating: (pMap['rating'] as num?)?.toInt() ?? 0,
        ratingHlc: pMap['ratingHlc'] as String? ?? op.hlc,
        addedAtMs: (pMap['addedAtMs'] as num?)?.toInt() ?? now,
        modifiedAtMs: (pMap['modifiedAtMs'] as num?)?.toInt() ?? now,
        lyricsLrc: pMap['lyricsLrc'] as String? ?? '',
        artHash: pMap['artHash'] as String? ?? '',
        sourceType: TrackSourceType.r2,
        remoteKey: pMap['remoteKey'] as String? ?? '',
        remoteDriveId: pMap['remoteDriveId'] as String? ?? '',
        bookmarks: (pMap['bookmarks'] as List<dynamic>?)
                ?.whereType<Map<String, dynamic>>()
                .map(AudioBookmark.fromJson)
                .toList() ??
            const [],
        fieldHlcs: incomingHlcs,
        deletedAtHlc: pMap['deletedAtHlc'] as String? ?? '',
        deletedAtMs: (pMap['deletedAtMs'] as num?)?.toInt(),
      );
      db.upsertTrack(track, notify: false);
      return;
    }

    var merged = existing;
    const syncFields = [
      'title',
      'artist',
      'album',
      'albumArtist',
      'genre',
      'year',
      'trackNumber',
      'discNumber',
      'rating',
      'lyricsLrc',
      'artHash',
      'remoteKey',
      'remoteDriveId',
      'replayGainTrackDb',
      'replayGainAlbumDb',
    ];

    for (final field in syncFields) {
      final remoteHlc = incomingHlcs[field] ?? op.hlc;
      final localHlc = merged.fieldHlcs[field] ?? '';
      if (HlcTimestamp.compareStrings(remoteHlc, localHlc) > 0) {
        final localVal = _readTrackField(merged, field);
        final remoteVal = pMap[field];
        if (localHlc.isNotEmpty &&
            op.deviceId != deviceId &&
            '${localVal ?? ''}' != '${remoteVal ?? ''}' &&
            (field == 'title' || field == 'rating' || field == 'artist')) {
          db.insertSyncConflict(
            SyncConflict(
              conflictId: '${op.opId}:$field',
              entityType: 'track',
              entityId: id,
              fieldName: field,
              localValue: '$localVal',
              remoteValue: '$remoteVal',
              localHlc: localHlc,
              remoteHlc: remoteHlc,
              resolution: ConflictResolution.autoRemoteWon,
              createdAtMs: now,
            ),
            notify: false,
          );
        }
        merged = _applyFieldToTrack(merged, field, remoteVal, remoteHlc, now);
      }
    }

    final remoteDelHlc = pMap['deletedAtHlc'] as String? ?? '';
    if (HlcTimestamp.compareStrings(remoteDelHlc, merged.deletedAtHlc) > 0) {
      merged = merged.copyWith(
        deletedAtHlc: remoteDelHlc,
        deletedAtMs: (pMap['deletedAtMs'] as num?)?.toInt(),
      );
    }
    db.upsertTrack(merged, notify: false);
  }

  void _applyRemoteSetTrackField(SyncOp op, int now) {
    final existing = db.getTrackById(op.entityId);
    if (existing == null) return;
    final field = op.payload['field'] as String? ?? '';
    final remoteVal = op.payload['value'];
    if (field.isEmpty) return;

    final localHlc = existing.fieldHlcs[field] ?? '';
    final cmp = HlcTimestamp.compareStrings(op.hlc, localHlc);
    final localVal = _readTrackField(existing, field);

    if (cmp > 0) {
      if (localHlc.isNotEmpty &&
          op.deviceId != deviceId &&
          '${localVal ?? ''}' != '${remoteVal ?? ''}') {
        db.insertSyncConflict(
          SyncConflict(
            conflictId: '${op.opId}:$field',
            entityType: 'track',
            entityId: op.entityId,
            fieldName: field,
            localValue: '$localVal',
            remoteValue: '$remoteVal',
            localHlc: localHlc,
            remoteHlc: op.hlc,
            resolution: ConflictResolution.autoRemoteWon,
            createdAtMs: now,
          ),
          notify: false,
        );
      }
      final updated =
          _applyFieldToTrack(existing, field, remoteVal, op.hlc, now);
      db.upsertTrack(updated, notify: false);
    } else if (cmp < 0 &&
        op.deviceId != deviceId &&
        '${localVal ?? ''}' != '${remoteVal ?? ''}') {
      db.insertSyncConflict(
        SyncConflict(
          conflictId: '${op.opId}:$field',
          entityType: 'track',
          entityId: op.entityId,
          fieldName: field,
          localValue: '$localVal',
          remoteValue: '$remoteVal',
          localHlc: localHlc,
          remoteHlc: op.hlc,
          resolution: ConflictResolution.autoLocalWon,
          createdAtMs: now,
        ),
        notify: false,
      );
    }
  }

  void _applyRemoteDeleteTrack(SyncOp op, int now) {
    final existing = db.getTrackById(op.entityId);
    if (existing == null) return;
    if (HlcTimestamp.compareStrings(op.hlc, existing.deletedAtHlc) > 0) {
      db.upsertTrack(
        existing.copyWith(
          deletedAtHlc: op.hlc,
          deletedAtMs: (op.payload['deletedAtMs'] as num?)?.toInt() ?? now,
        ),
        notify: false,
      );
    }
  }

  void _applyRemoteRestoreTrack(SyncOp op, int now) {
    final existing = db.getTrackById(op.entityId);
    if (existing == null) return;
    if (HlcTimestamp.compareStrings(op.hlc, existing.deletedAtHlc) > 0) {
      db.upsertTrack(
        existing.copyWith(clearDeleted: true, modifiedAtMs: now),
        notify: false,
      );
    }
  }

  void _applyRemoteUpsertPlaylist(SyncOp op) {
    final pMap = op.payload;
    final id = pMap['id'] as String? ?? op.entityId;
    final existing = db.getPlaylistById(id);
    if (existing != null &&
        HlcTimestamp.compareStrings(existing.hlc, op.hlc) >= 0) {
      return;
    }
    final pl = SadaPlaylist(
      id: id,
      name: pMap['name'] as String? ?? 'Playlist',
      description: pMap['description'] as String? ?? '',
      kind: PlaylistKind.fromString(pMap['kind'] as String?),
      smartRules: pMap['smartRules'] is Map<String, dynamic>
          ? SmartPlaylistRuleSet.fromJson(
              pMap['smartRules'] as Map<String, dynamic>,
            )
          : null,
      coverArtHash: pMap['coverArtHash'] as String? ?? '',
      createdAtMs: (pMap['createdAtMs'] as num?)?.toInt() ?? _nowMs(),
      modifiedAtMs: (pMap['modifiedAtMs'] as num?)?.toInt() ?? _nowMs(),
      hlc: op.hlc,
      isSystemSmart: pMap['isSystemSmart'] as bool? ?? false,
    );
    db.upsertPlaylist(pl, notify: false);
  }

  void _applyRemoteDeletePlaylist(SyncOp op) {
    final existing = db.getPlaylistById(op.entityId);
    if (existing == null) return;
    if (HlcTimestamp.compareStrings(op.hlc, existing.hlc) > 0) {
      db.upsertPlaylist(
        existing.copyWith(deletedAtHlc: op.hlc, hlc: op.hlc),
        notify: false,
      );
    }
  }

  void _applyRemoteUpsertPlaylistItem(SyncOp op) {
    final pMap = op.payload;
    final id = pMap['id'] as String? ?? op.entityId;
    final existing = db.getPlaylistItemById(id);
    if (existing != null &&
        HlcTimestamp.compareStrings(existing.hlc, op.hlc) >= 0) {
      return;
    }
    if (existing != null &&
        existing.isDeleted &&
        HlcTimestamp.compareStrings(existing.deletedAtHlc, op.hlc) >= 0) {
      return;
    }
    final entry = PlaylistEntry(
      id: id,
      playlistId: pMap['playlistId'] as String? ?? '',
      trackId: pMap['trackId'] as String? ?? '',
      lexoRank: pMap['lexoRank'] as String? ?? LexoRank.initialRank,
      addedAtMs: (pMap['addedAtMs'] as num?)?.toInt() ?? _nowMs(),
      hlc: op.hlc,
    );
    db.upsertPlaylistItem(entry, notify: false);
  }

  void _applyRemoteDeletePlaylistItem(SyncOp op) {
    final existing = db.getPlaylistItemById(op.entityId);
    if (existing == null) return;
    if (HlcTimestamp.compareStrings(op.hlc, existing.hlc) > 0) {
      db.upsertPlaylistItem(
        existing.copyWith(deletedAtHlc: op.hlc, hlc: op.hlc),
        notify: false,
      );
    }
  }

  Uint8List buildSnapshotBytes() {
    final tracks = db.getAllTracks(includeDeleted: true);
    final playlists = db.getAllPlaylists(includeDeleted: true);
    final items = db.getAllPlaylistItems(includeDeleted: true);
    final events = db.getAllPlayEvents();

    final snapshot = {
      'version': 1,
      'hlc': clock.currentString,
      'tracks': tracks.map((t) => t.toSyncMetadataMap()).toList(),
      'playlists': playlists
          .map((pl) => {
                'id': pl.id,
                'name': pl.name,
                'description': pl.description,
                'kind': pl.kind.name,
                'smartRules': pl.smartRules?.toJson(),
                'coverArtHash': pl.coverArtHash,
                'createdAtMs': pl.createdAtMs,
                'modifiedAtMs': pl.modifiedAtMs,
                'hlc': pl.hlc,
                'deletedAtHlc': pl.deletedAtHlc,
                'isSystemSmart': pl.isSystemSmart,
              })
          .toList(),
      'playlistItems': items
          .map((it) => {
                'id': it.id,
                'playlistId': it.playlistId,
                'trackId': it.trackId,
                'lexoRank': it.lexoRank,
                'addedAtMs': it.addedAtMs,
                'hlc': it.hlc,
                'deletedAtHlc': it.deletedAtHlc,
              })
          .toList(),
      'playEvents': events.map((e) => e.toJson()).toList(),
    };
    return Uint8List.fromList(gzip.encode(utf8.encode(jsonEncode(snapshot))));
  }

  void _applySnapshotBytes(Uint8List gzBytes) {
    try {
      final decoded =
          jsonDecode(utf8.decode(gzip.decode(gzBytes))) as Map<String, dynamic>;
      final now = _nowMs();
      db.transaction(() {
        final tracks = decoded['tracks'] as List<dynamic>? ?? const [];
        for (final tMap in tracks.whereType<Map<String, dynamic>>()) {
          _applyRemoteUpsertTrack(
            SyncOp(
              opId: 'snap:${tMap['id']}',
              hlc: decoded['hlc'] as String? ?? '',
              deviceId: 'snapshot',
              entityType: 'track',
              entityId: tMap['id'] as String,
              opType: SyncOpType.upsertTrack,
              payload: tMap,
            ),
            now,
          );
        }
        final pls = decoded['playlists'] as List<dynamic>? ?? const [];
        for (final plMap in pls.whereType<Map<String, dynamic>>()) {
          final hlc = plMap['hlc'] as String? ?? '';
          db.upsertPlaylist(
            SadaPlaylist(
              id: plMap['id'] as String,
              name: plMap['name'] as String? ?? 'Playlist',
              description: plMap['description'] as String? ?? '',
              kind: PlaylistKind.fromString(plMap['kind'] as String?),
              smartRules: plMap['smartRules'] is Map<String, dynamic>
                  ? SmartPlaylistRuleSet.fromJson(
                      plMap['smartRules'] as Map<String, dynamic>,
                    )
                  : null,
              coverArtHash: plMap['coverArtHash'] as String? ?? '',
              createdAtMs: (plMap['createdAtMs'] as num?)?.toInt() ?? now,
              modifiedAtMs: (plMap['modifiedAtMs'] as num?)?.toInt() ?? now,
              hlc: hlc,
              deletedAtHlc: plMap['deletedAtHlc'] as String? ?? '',
              isSystemSmart: plMap['isSystemSmart'] as bool? ?? false,
            ),
            notify: false,
          );
        }
        final items = decoded['playlistItems'] as List<dynamic>? ?? const [];
        for (final itMap in items.whereType<Map<String, dynamic>>()) {
          db.upsertPlaylistItem(
            PlaylistEntry(
              id: itMap['id'] as String,
              playlistId: itMap['playlistId'] as String,
              trackId: itMap['trackId'] as String,
              lexoRank: itMap['lexoRank'] as String,
              addedAtMs: (itMap['addedAtMs'] as num?)?.toInt() ?? now,
              hlc: itMap['hlc'] as String? ?? '',
              deletedAtHlc: itMap['deletedAtHlc'] as String? ?? '',
            ),
            notify: false,
          );
        }
        final evs = decoded['playEvents'] as List<dynamic>? ?? const [];
        for (final evMap in evs.whereType<Map<String, dynamic>>()) {
          db.insertPlayEventIfNew(PlayEvent.fromJson(evMap), notify: false);
        }
      });
    } catch (_) {}
  }

  Object? _readTrackField(Track t, String field) => switch (field) {
        'title' => t.title,
        'artist' => t.artist,
        'album' => t.album,
        'albumArtist' => t.albumArtist,
        'genre' => t.genre,
        'year' => t.year,
        'trackNumber' => t.trackNumber,
        'discNumber' => t.discNumber,
        'rating' => t.rating,
        'lyricsLrc' => t.lyricsLrc,
        'artHash' => t.artHash,
        'remoteKey' => t.remoteKey,
        'remoteDriveId' => t.remoteDriveId,
        'replayGainTrackDb' => t.replayGainTrackDb,
        'replayGainAlbumDb' => t.replayGainAlbumDb,
        _ => null,
      };

  Track _applyFieldToTrack(
    Track t,
    String field,
    Object? value,
    String hlc,
    int now,
  ) {
    final hlcs = Map<String, String>.from(t.fieldHlcs)..[field] = hlc;
    return switch (field) {
      'title' => t.copyWith(
          title: value?.toString() ?? t.title,
          modifiedAtMs: now,
          fieldHlcs: hlcs,
        ),
      'artist' => t.copyWith(
          artist: value?.toString() ?? '',
          modifiedAtMs: now,
          fieldHlcs: hlcs,
        ),
      'album' => t.copyWith(
          album: value?.toString() ?? '',
          modifiedAtMs: now,
          fieldHlcs: hlcs,
        ),
      'albumArtist' => t.copyWith(
          albumArtist: value?.toString() ?? '',
          modifiedAtMs: now,
          fieldHlcs: hlcs,
        ),
      'genre' => t.copyWith(
          genre: value?.toString() ?? '',
          modifiedAtMs: now,
          fieldHlcs: hlcs,
        ),
      'year' => t.copyWith(
          year: (value as num?)?.toInt(),
          clearYear: value == null,
          modifiedAtMs: now,
          fieldHlcs: hlcs,
        ),
      'trackNumber' => t.copyWith(
          trackNumber: (value as num?)?.toInt(),
          clearTrackNumber: value == null,
          modifiedAtMs: now,
          fieldHlcs: hlcs,
        ),
      'discNumber' => t.copyWith(
          discNumber: (value as num?)?.toInt(),
          clearDiscNumber: value == null,
          modifiedAtMs: now,
          fieldHlcs: hlcs,
        ),
      'rating' => t.copyWith(
          rating: ((value as num?)?.toInt() ?? 0).clamp(0, 5),
          ratingHlc: hlc,
          modifiedAtMs: now,
          fieldHlcs: hlcs,
        ),
      'lyricsLrc' => t.copyWith(
          lyricsLrc: value?.toString() ?? '',
          modifiedAtMs: now,
          fieldHlcs: hlcs,
        ),
      'artHash' => t.copyWith(
          artHash: value?.toString() ?? '',
          modifiedAtMs: now,
          fieldHlcs: hlcs,
        ),
      'remoteKey' => t.copyWith(
          remoteKey: value?.toString() ?? '',
          modifiedAtMs: now,
          fieldHlcs: hlcs,
        ),
      'remoteDriveId' => t.copyWith(
          remoteDriveId: value?.toString() ?? '',
          modifiedAtMs: now,
          fieldHlcs: hlcs,
        ),
      'replayGainTrackDb' => t.copyWith(
          replayGainTrackDb: (value as num?)?.toDouble(),
          clearReplayGainTrackDb: value == null,
          modifiedAtMs: now,
          fieldHlcs: hlcs,
        ),
      'replayGainAlbumDb' => t.copyWith(
          replayGainAlbumDb: (value as num?)?.toDouble(),
          clearReplayGainAlbumDb: value == null,
          modifiedAtMs: now,
          fieldHlcs: hlcs,
        ),
      'bookmarks' => t.copyWith(
          bookmarks: (value is List)
              ? value
                  .whereType<Map<String, dynamic>>()
                  .map(AudioBookmark.fromJson)
                  .toList()
              : t.bookmarks,
          modifiedAtMs: now,
          fieldHlcs: hlcs,
        ),
      _ => t.copyWith(modifiedAtMs: now, fieldHlcs: hlcs),
    };
  }

  void dispose() {
    _statusController.close();
  }
}
