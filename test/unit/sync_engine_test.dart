import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sada_audio/core/database/sada_database.dart';
import 'package:sada_audio/core/models/playlist.dart';
import 'package:sada_audio/core/models/sync_models.dart';
import 'package:sada_audio/core/models/track.dart';
import 'package:sada_audio/core/sync/local_folder_sync_backend.dart';
import 'package:sada_audio/core/sync/offline_cache_manager.dart';
import 'package:sada_audio/core/sync/sync_backend.dart';
import 'package:sada_audio/core/sync/sync_engine.dart';

class _FlakyBackend implements SyncBackend {
  _FlakyBackend(this.inner);

  final SyncBackend inner;
  bool failAll = false;

  @override
  SyncBackendType get type => inner.type;

  @override
  Future<void> deleteObject(String remotePath) {
    if (failAll) throw const SocketException('Simulated offline');
    return inner.deleteObject(remotePath);
  }

  @override
  Future<Uint8List?> getObject(String remotePath) {
    if (failAll) throw const SocketException('Simulated offline');
    return inner.getObject(remotePath);
  }

  @override
  Future<bool> headObject(String remotePath) {
    if (failAll) throw const SocketException('Simulated offline');
    return inner.headObject(remotePath);
  }

  @override
  Future<List<RemoteObjectMeta>> listObjects(String prefix) {
    if (failAll) throw const SocketException('Simulated offline');
    return inner.listObjects(prefix);
  }

  @override
  Future<void> putObject(
    String remotePath,
    Uint8List bytes, {
    String contentType = 'application/octet-stream',
  }) {
    if (failAll) throw const SocketException('Simulated offline');
    return inner.putObject(remotePath, bytes, contentType: contentType);
  }

  @override
  Future<bool> testConnection() => inner.testConnection();
}

void main() {
  group('Multi-device CRDT SyncEngine & OfflineCacheManager', () {
    late Directory tempDir;
    late Directory cloudDir;
    late LocalFolderSyncBackend sharedBackend;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('sada_sync_test_');
      cloudDir = Directory(p.join(tempDir.path, 'cloud_r2'));
      await cloudDir.create(recursive: true);
      sharedBackend = LocalFolderSyncBackend(cloudDir);
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test(
        'converges offline field edits, conflicts+override, combined plays, playlists, tombstones, and snapshot bootstrap across 3 devices',
        () async {
      var timeA = 1700000000000;
      var timeB = 1700000000000;

      final dbA = SadaDatabase.openInMemory();
      final dbB = SadaDatabase.openInMemory();
      final dbC = SadaDatabase.openInMemory();

      final flakyA = _FlakyBackend(sharedBackend);

      final engineA = SyncEngine(
        db: dbA,
        deviceId: 'win-desktop',
        deviceName: 'Windows PC',
        platformName: 'windows',
        backend: flakyA,
        nowMsProvider: () => timeA,
      );
      final engineB = SyncEngine(
        db: dbB,
        deviceId: 'android-phone',
        deviceName: 'Pixel Phone',
        platformName: 'android',
        backend: sharedBackend,
        nowMsProvider: () => timeB,
      );

      try {
        // Create real audio file on Device A
        final audioFile = File(p.join(tempDir.path, 'track1.opus'));
        await audioFile.writeAsBytes(Uint8List.fromList([1, 2, 3, 4, 5, 6, 7]));

        const trackId = 'track-001';
        engineA.upsertTrackLocal(
          Track(
            id: trackId,
            contentHash: 'hash001',
            title: 'Original Title',
            artist: 'Artist One',
            album: 'Album One',
            rating: 0,
            durationMs: 180000,
            localPath: audioFile.path,
            addedAtMs: timeA,
            modifiedAtMs: timeA,
          ),
        );

        // Simulate transient offline outage during sync A, then recover
        flakyA.failAll = true;
        final failedSnap = await engineA.syncNow();
        expect(failedSnap.phase, equals(SyncPhase.error));
        expect(dbA.getPendingOutboxCount(), greaterThan(0));

        flakyA.failAll = false;
        final okSnap = await engineA.syncNow();
        expect(okSnap.phase, equals(SyncPhase.idle));
        expect(dbA.getPendingOutboxCount(), equals(0));

        // Device B syncs initial state
        await engineB.syncNow();
        expect(dbB.getTrackById(trackId)?.title, equals('Original Title'));

        // --- OFFLINE CONCURRENT EDITS TO DIFFERENT FIELDS ---
        timeA += 1000;
        timeB += 2000;
        engineA.updateTrackFieldLocal(trackId, 'title', 'Updated Title From PC');
        engineB.updateTrackRatingLocal(trackId, SadaRatings.lovedOverplayed); // 4★

        // --- OFFLINE PLAY EVENTS ON BOTH DEVICES ---
        engineA.recordPlayEventLocal(
          trackId: trackId,
          startedAtMs: timeA + 10,
          listenedMs: 150000,
          completed: true,
          skippedEarly: false,
        );
        engineA.recordPlayEventLocal(
          trackId: trackId,
          startedAtMs: timeA + 20,
          listenedMs: 120000,
          completed: true,
          skippedEarly: false,
        );
        engineB.recordPlayEventLocal(
          trackId: trackId,
          startedAtMs: timeB + 30,
          listenedMs: 90000,
          completed: true,
          skippedEarly: false,
        );

        // --- CONCURRENT PLAYLIST CREATIONS & LEXORANK REORDERS ---
        final pl = SadaPlaylist(
          id: 'pl-1',
          name: 'Morning Commute',
          createdAtMs: timeA,
          modifiedAtMs: timeA,
        );
        engineA.upsertPlaylistLocal(pl);
        final it1 = engineA.addTrackToPlaylistLocal('pl-1', trackId);
        final it2 = engineA.addTrackToPlaylistLocal('pl-1', 'track-002');
        await engineA.syncNow();
        await engineB.syncNow();
        await engineA.syncNow();

        // Both fields preserved + play counts summed across offline devices!
        final mergedA = dbA.getTrackById(trackId)!;
        final mergedB = dbB.getTrackById(trackId)!;
        expect(mergedA.title, equals('Updated Title From PC'));
        expect(mergedA.rating, equals(SadaRatings.lovedOverplayed));
        expect(mergedA.playCount, equals(3));
        expect(mergedB.title, equals('Updated Title From PC'));
        expect(mergedB.rating, equals(SadaRatings.lovedOverplayed));
        expect(mergedB.playCount, equals(3));

        // Reorder playlist on B and ensure A gets the exact same order
        engineB.reorderPlaylistItemLocal('pl-1', 1, 0);
        expect(
          dbB.getPlaylistItems('pl-1').map((e) => e.id).toList(),
          equals([it2.id, it1.id]),
        );
        await engineB.syncNow();
        await engineA.syncNow();
        expect(
          dbA.getPlaylistItems('pl-1').map((e) => e.id).toList(),
          equals([it2.id, it1.id]),
        );

        // --- CONCURRENT SAME-FIELD CONFLICT & MANUAL OVERRIDE ---
        timeA += 5000;
        timeB += 8000; // B later -> wins LWW automatically
        engineA.updateTrackRatingLocal(trackId, SadaRatings.favorite); // 5★
        engineB.updateTrackRatingLocal(trackId, SadaRatings.good); // 3★

        await engineA.syncNow();
        await engineB.syncNow();
        await engineA.syncNow();

        expect(dbA.getTrackById(trackId)!.rating, equals(3));
        final conflicts = dbA.getSyncConflicts();
        expect(conflicts.any((c) => c.fieldName == 'rating'), isTrue);

        final ratingConflict =
            conflicts.firstWhere((c) => c.fieldName == 'rating');
        // Override: Keep Local (5★)
        timeA += 10000;
        engineA.resolveConflict(ratingConflict.conflictId, keepLocal: true);
        await engineA.syncNow();
        await engineB.syncNow();
        expect(dbB.getTrackById(trackId)!.rating, equals(SadaRatings.favorite));

        // --- TOMBSTONE DELETE & RESTORE ---
        timeA += 10000;
        engineA.softDeleteTrackLocal(trackId);
        await engineA.syncNow();
        await engineB.syncNow();
        expect(dbB.getTrackById(trackId)!.isDeleted, isTrue);

        timeB += 20000;
        engineB.restoreTrackLocal(trackId);
        await engineB.syncNow(compactSnapshot: true);
        await engineA.syncNow();
        expect(dbA.getTrackById(trackId)!.isDeleted, isFalse);

        // --- FRESH DEVICE C BOOTSTRAPS FROM COMPACTED SNAPSHOT ---
        final engineC = SyncEngine(
          db: dbC,
          deviceId: 'laptop-linux',
          deviceName: 'Linux Laptop',
          platformName: 'linux',
          backend: sharedBackend,
          nowMsProvider: () => timeB + 30000,
        );
        await engineC.syncNow(uploadAudioBlobs: false);
        final trackOnC = dbC.getTrackById(trackId)!;
        expect(trackOnC.title, equals('Updated Title From PC'));
        expect(trackOnC.rating, equals(SadaRatings.favorite));
        expect(trackOnC.playCount, equals(3));
        expect(
          dbC.getPlaylistItems('pl-1').map((e) => e.id).toList(),
          equals([it2.id, it1.id]),
        );
        engineC.dispose();
      } finally {
        engineA.dispose();
        engineB.dispose();
        dbA.close();
        dbB.close();
        dbC.close();
      }
    });

    test('OfflineCacheManager protects pinned 5★ favorites and purges 1★ & LRU',
        () async {
      final db = SadaDatabase.openInMemory();
      final cacheDir = Directory(p.join(tempDir.path, 'audio_cache'));
      await cacheDir.create(recursive: true);
      final mgr = OfflineCacheManager(
        db: db,
        cacheDir: cacheDir,
        policy: const OfflineCachePolicy(maxCacheMb: 1), // 1 MB budget
      );

      try {
        final now = DateTime.now().millisecondsSinceEpoch;
        // 5★ favorite (700KB), 1★ disliked (300KB), 3★ older unpinned (600KB) -> total 1.6MB
        final favFile = File(p.join(cacheDir.path, 'fav.opus'));
        final disFile = File(p.join(cacheDir.path, 'dis.opus'));
        final oldFile = File(p.join(cacheDir.path, 'old.opus'));
        await favFile.writeAsBytes(Uint8List(700 * 1024));
        await disFile.writeAsBytes(Uint8List(300 * 1024));
        await oldFile.writeAsBytes(Uint8List(600 * 1024));

        db.upsertTracksBatch([
          Track(
            id: 'fav',
            contentHash: 'h1',
            title: 'Fav',
            rating: SadaRatings.favorite,
            isCachedOffline: true,
            cacheLastAccessedAtMs: now - 100000,
            addedAtMs: now,
            modifiedAtMs: now,
          ),
          Track(
            id: 'dis',
            contentHash: 'h2',
            title: 'Disliked',
            rating: SadaRatings.disliked,
            isCachedOffline: true,
            cacheLastAccessedAtMs: now,
            addedAtMs: now,
            modifiedAtMs: now,
          ),
          Track(
            id: 'old',
            contentHash: 'h3',
            title: 'Old Unpinned',
            rating: SadaRatings.good,
            isCachedOffline: true,
            cacheLastAccessedAtMs: now - 200000,
            addedAtMs: now,
            modifiedAtMs: now,
          ),
        ]);

        final evicted = await mgr.enforceBudget();
        expect(evicted, greaterThanOrEqualTo(1));
        expect(await favFile.exists(), isTrue); // Protected!
        expect(await disFile.exists(), isFalse); // Purged because 1★!
        expect(await mgr.totalCachedBytes(), lessThanOrEqualTo(1024 * 1024));
      } finally {
        db.close();
      }
    });
  });
}
