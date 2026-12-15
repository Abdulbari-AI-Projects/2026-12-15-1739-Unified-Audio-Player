import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../models/sync_models.dart';
import 'sync_backend.dart';

/// Syncs against any local directory, NAS share, or desktop Google Drive mount.
class LocalFolderSyncBackend implements SyncBackend {
  LocalFolderSyncBackend(this.rootDir);

  final Directory rootDir;

  @override
  SyncBackendType get type => SyncBackendType.localFolder;

  File _resolve(String remotePath) {
    final normalized = remotePath
        .split('/')
        .where((s) => s.isNotEmpty && s != '..')
        .toList();
    return File(p.joinAll([rootDir.path, ...normalized]));
  }

  @override
  Future<bool> testConnection() async {
    try {
      if (!await rootDir.exists()) {
        await rootDir.create(recursive: true);
      }
      final probe = File(p.join(rootDir.path, '.sada_probe'));
      await probe.writeAsString('ok');
      await probe.delete();
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> headObject(String remotePath) async =>
      _resolve(remotePath).exists();

  @override
  Future<void> putObject(
    String remotePath,
    Uint8List bytes, {
    String contentType = 'application/octet-stream',
  }) async {
    final target = _resolve(remotePath);
    await target.parent.create(recursive: true);
    final tmp = File('${target.path}.tmp');
    await tmp.writeAsBytes(bytes, flush: true);
    await tmp.rename(target.path);
  }

  @override
  Future<Uint8List?> getObject(String remotePath) async {
    final file = _resolve(remotePath);
    if (!await file.exists()) return null;
    return file.readAsBytes();
  }

  @override
  Future<List<RemoteObjectMeta>> listObjects(String prefix) async {
    final cleanParts = prefix
        .split('/')
        .where((s) => s.isNotEmpty && s != '..')
        .toList();
    final targetDir = cleanParts.isEmpty
        ? rootDir
        : Directory(p.joinAll([rootDir.path, ...cleanParts]));
    if (!await targetDir.exists()) return const [];

    final out = <RemoteObjectMeta>[];
    await for (final entity in targetDir.list(recursive: true, followLinks: false)) {
      if (entity is File) {
        final name = p.basename(entity.path);
        if (name.endsWith('.tmp') || name == '.sada_probe') continue;
        final stat = await entity.stat();
        final rel = p
            .relative(entity.path, from: rootDir.path)
            .replaceAll('\\', '/');
        out.add(
          RemoteObjectMeta(
            path: rel,
            sizeBytes: stat.size,
            modifiedAtMs: stat.modified.millisecondsSinceEpoch,
          ),
        );
      }
    }
    return out;
  }

  @override
  Future<void> deleteObject(String remotePath) async {
    final file = _resolve(remotePath);
    if (await file.exists()) await file.delete();
  }
}
