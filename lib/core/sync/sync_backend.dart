import 'dart:typed_data';

import '../models/sync_models.dart';

class RemoteObjectMeta {
  const RemoteObjectMeta({
    required this.path,
    required this.sizeBytes,
    this.modifiedAtMs = 0,
    this.remoteId = '',
  });

  final String path;
  final int sizeBytes;
  final int modifiedAtMs;
  final String remoteId;
}

abstract interface class SyncBackend {
  SyncBackendType get type;

  Future<bool> testConnection();

  Future<bool> headObject(String remotePath);

  Future<void> putObject(
    String remotePath,
    Uint8List bytes, {
    String contentType = 'application/octet-stream',
  });

  Future<Uint8List?> getObject(String remotePath);

  Future<List<RemoteObjectMeta>> listObjects(String prefix);

  Future<void> deleteObject(String remotePath);
}
