import 'dart:io';

import 'package:path/path.dart' as p;

import '../database/sada_database.dart';
import '../models/sync_models.dart';
import '../models/track.dart';
import 'sync_backend.dart';

class OfflineCacheManager {
  OfflineCacheManager({
    required this.db,
    required this.cacheDir,
    this.policy = const OfflineCachePolicy(),
  });

  final SadaDatabase db;
  final Directory cacheDir;
  OfflineCachePolicy policy;

  String cachedFilePathFor(Track track) {
    final ext = track.codec.isEmpty ? 'opus' : track.codec;
    return p.join(cacheDir.path, '${track.id}.$ext');
  }

  Future<String?> ensureTrackCached(
    Track track, {
    SyncBackend? backend,
    bool isWifiConnected = true,
  }) async {
    if (track.localPath.isNotEmpty && File(track.localPath).existsSync()) {
      return track.localPath;
    }
    final cachedFile = File(cachedFilePathFor(track));
    if (await cachedFile.exists()) {
      db.upsertTrack(
        track.copyWith(
          isCachedOffline: true,
          cacheLastAccessedAtMs: DateTime.now().millisecondsSinceEpoch,
        ),
        notify: false,
      );
      return cachedFile.path;
    }

    if (policy.wifiOnlyDownloads && !isWifiConnected && !track.isPinnedOffline) {
      return null;
    }
    if (backend == null || track.remoteKey.isEmpty) return null;

    final bytes = await backend.getObject(track.remoteKey);
    if (bytes == null) return null;

    await cacheDir.create(recursive: true);
    final tmp = File('${cachedFile.path}.tmp');
    await tmp.writeAsBytes(bytes, flush: true);
    await tmp.rename(cachedFile.path);

    db.upsertTrack(
      track.copyWith(
        isCachedOffline: true,
        cacheLastAccessedAtMs: DateTime.now().millisecondsSinceEpoch,
      ),
    );
    await enforceBudget();
    return cachedFile.path;
  }

  Future<void> setTrackPinned(String trackId, bool pinned) async {
    final track = db.getTrackById(trackId);
    if (track == null) return;
    db.upsertTrack(track.copyWith(isPinnedOffline: pinned));
  }

  /// Auto-pins all 5★ favorites if enabled, purges 1★ disliked caches, and
  /// performs LRU eviction on unpinned cached tracks when over [policy.maxCacheMb].
  Future<int> enforceBudget() async {
    if (db.isClosed || !cacheDir.existsSync()) return 0;
    var evictedCount = 0;
    final all = db.getAllTracks(includeDeleted: false, includeDisliked: true);

    for (final t in all) {
      if (policy.autoPinFavorites && t.rating == 5 && !t.isPinnedOffline) {
        db.upsertTrack(t.copyWith(isPinnedOffline: true), notify: false);
      }
      if (policy.autoPurgeDislikedCache &&
          t.rating == SadaRatings.disliked &&
          t.isCachedOffline) {
        final f = File(cachedFilePathFor(t));
        if (await f.exists()) {
          await f.delete();
          evictedCount++;
        }
        db.upsertTrack(t.copyWith(isCachedOffline: false), notify: false);
      }
    }

    final files = await cacheDir
        .list()
        .where((e) => e is File)
        .cast<File>()
        .toList();
    var totalBytes = 0;
    for (final f in files) {
      totalBytes += await f.length();
    }

    final budgetBytes = policy.maxCacheMb * 1024 * 1024;
    if (totalBytes <= budgetBytes) return evictedCount;

    final trackById = {for (final t in all) t.id: t};
    final candidates = <({File file, int size, int lastAccess})>[];
    for (final f in files) {
      final id = p.basenameWithoutExtension(f.path);
      final t = trackById[id];
      if (t != null && t.isPinnedOffline) continue;
      final size = await f.length();
      final lastAccess = t?.cacheLastAccessedAtMs ??
          (await f.stat()).modified.millisecondsSinceEpoch;
      candidates.add((file: f, size: size, lastAccess: lastAccess));
    }

    candidates.sort((a, b) => a.lastAccess.compareTo(b.lastAccess));
    for (final c in candidates) {
      if (totalBytes <= budgetBytes) break;
      await c.file.delete();
      totalBytes -= c.size;
      evictedCount++;
      final id = p.basenameWithoutExtension(c.file.path);
      final t = trackById[id];
      if (t != null) {
        db.upsertTrack(t.copyWith(isCachedOffline: false), notify: false);
      }
    }
    return evictedCount;
  }

  Future<int> totalCachedBytes() async {
    if (!await cacheDir.exists()) return 0;
    var total = 0;
    await for (final entity in cacheDir.list()) {
      if (entity is File) total += await entity.length();
    }
    return total;
  }
}
