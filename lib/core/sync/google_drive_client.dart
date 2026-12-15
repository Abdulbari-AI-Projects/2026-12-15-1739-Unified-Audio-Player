import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../models/sync_models.dart';
import 'sync_backend.dart';

class DriveAudioEntry {
  const DriveAudioEntry({
    required this.fileId,
    required this.name,
    required this.sizeBytes,
    required this.mimeType,
    required this.md5Checksum,
    required this.relativePath,
    required this.modifiedAtMs,
  });

  final String fileId;
  final String name;
  final int sizeBytes;
  final String mimeType;
  final String md5Checksum;
  final String relativePath;
  final int modifiedAtMs;
}

class DrivePkceSession {
  const DrivePkceSession({
    required this.authUri,
    required this.codeVerifier,
    required this.redirectUri,
    required this.state,
  });

  final Uri authUri;
  final String codeVerifier;
  final String redirectUri;
  final String state;
}

/// Real Google Drive API v3 client supporting:
/// - OAuth 2.0 PKCE + token refresh
/// - Hierarchical folder resolution & object sync (`SadaSync/`)
/// - Recursive Drive audio scanning (e.g. `All my files Google 2/Audio/Audio_No_Music`)
/// - Incremental `changes.list` tracking
class GoogleDriveSyncBackend implements SyncBackend {
  GoogleDriveSyncBackend({
    required GoogleDriveConfig config,
    this.onConfigUpdated,
    http.Client? httpClient,
    this.apiBaseUrl = 'https://www.googleapis.com/drive/v3',
    this.uploadBaseUrl = 'https://www.googleapis.com/upload/drive/v3',
    this.oauthTokenUrl = 'https://oauth2.googleapis.com/token',
    this.oauthAuthUrl = 'https://accounts.google.com/o/oauth2/v2/auth',
  }) : _http = httpClient ?? http.Client() {
    _config = config;
  }

  late GoogleDriveConfig _config;
  final void Function(GoogleDriveConfig updated)? onConfigUpdated;
  final http.Client _http;
  final String apiBaseUrl;
  final String uploadBaseUrl;
  final String oauthTokenUrl;
  final String oauthAuthUrl;

  final Map<String, String> _folderIdCache = {};

  GoogleDriveConfig get config => _config;

  @override
  SyncBackendType get type => SyncBackendType.googleDrive;

  static const String driveScope =
      'https://www.googleapis.com/auth/drive.file '
      'https://www.googleapis.com/auth/drive.readonly';

  /// Creates an OAuth 2.0 PKCE authorization request.
  DrivePkceSession createPkceSession({
    String redirectUri = 'http://127.0.0.1:45892/oauth2callback',
  }) {
    final rng = Random.secure();
    final verifierBytes =
        Uint8List.fromList(List<int>.generate(32, (_) => rng.nextInt(256)));
    final codeVerifier = base64UrlEncode(verifierBytes).replaceAll('=', '');
    final challengeBytes = sha256.convert(utf8.encode(codeVerifier)).bytes;
    final codeChallenge = base64UrlEncode(challengeBytes).replaceAll('=', '');
    final stateBytes =
        Uint8List.fromList(List<int>.generate(16, (_) => rng.nextInt(256)));
    final state = base64UrlEncode(stateBytes).replaceAll('=', '');

    final uri = Uri.parse(oauthAuthUrl).replace(queryParameters: {
      'client_id': _config.clientId,
      'redirect_uri': redirectUri,
      'response_type': 'code',
      'scope': driveScope,
      'access_type': 'offline',
      'prompt': 'consent',
      'code_challenge': codeChallenge,
      'code_challenge_method': 'S256',
      'state': state,
    });
    return DrivePkceSession(
      authUri: uri,
      codeVerifier: codeVerifier,
      redirectUri: redirectUri,
      state: state,
    );
  }

  /// Exchanges an authorization code + PKCE verifier for access + refresh tokens.
  Future<GoogleDriveConfig> exchangeAuthorizationCode({
    required String code,
    required String codeVerifier,
    required String redirectUri,
  }) async {
    final res = await _http.post(
      Uri.parse(oauthTokenUrl),
      headers: {'Content-Type': 'application/x-www-form-urlencoded'},
      body: {
        'client_id': _config.clientId,
        if (_config.clientSecret.isNotEmpty)
          'client_secret': _config.clientSecret,
        'code': code,
        'code_verifier': codeVerifier,
        'grant_type': 'authorization_code',
        'redirect_uri': redirectUri,
      },
    );
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw StateError('Drive OAuth exchange failed (${res.statusCode}): ${res.body}');
    }
    final json = jsonDecode(res.body) as Map<String, dynamic>;
    final expiresIn = (json['expires_in'] as num?)?.toInt() ?? 3600;
    _config = _config.copyWith(
      accessToken: json['access_token'] as String? ?? _config.accessToken,
      refreshToken: json['refresh_token'] as String? ?? _config.refreshToken,
      expiresAtMs: DateTime.now().millisecondsSinceEpoch + expiresIn * 1000,
    );
    onConfigUpdated?.call(_config);
    return _config;
  }

  Future<String> _ensureAccessToken() async {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (_config.accessToken.isNotEmpty &&
        (_config.expiresAtMs == 0 || _config.expiresAtMs > now + 60000)) {
      return _config.accessToken;
    }
    if (_config.refreshToken.isEmpty) {
      return _config.accessToken;
    }
    final res = await _http.post(
      Uri.parse(oauthTokenUrl),
      headers: {'Content-Type': 'application/x-www-form-urlencoded'},
      body: {
        'client_id': _config.clientId,
        if (_config.clientSecret.isNotEmpty)
          'client_secret': _config.clientSecret,
        'refresh_token': _config.refreshToken,
        'grant_type': 'refresh_token',
      },
    );
    if (res.statusCode >= 200 && res.statusCode < 300) {
      final json = jsonDecode(res.body) as Map<String, dynamic>;
      final expiresIn = (json['expires_in'] as num?)?.toInt() ?? 3600;
      _config = _config.copyWith(
        accessToken: json['access_token'] as String? ?? _config.accessToken,
        expiresAtMs: now + expiresIn * 1000,
      );
      onConfigUpdated?.call(_config);
    }
    return _config.accessToken;
  }

  Future<Map<String, String>> _authHeaders([
    Map<String, String> extra = const {},
  ]) async {
    final token = await _ensureAccessToken();
    return {
      if (token.isNotEmpty) 'Authorization': 'Bearer $token',
      ...extra,
    };
  }

  @override
  Future<bool> testConnection() async {
    if (!_config.hasTokens) return false;
    try {
      final uri = Uri.parse('$apiBaseUrl/about?fields=user(emailAddress,displayName)');
      final res = await _http.get(uri, headers: await _authHeaders());
      return res.statusCode >= 200 && res.statusCode < 300;
    } catch (_) {
      return false;
    }
  }

  Future<String> _ensureRootSyncFolder() async {
    if (_config.syncFolderId.isNotEmpty) return _config.syncFolderId;
    final id = await _ensureChildFolder('root', _config.syncFolderName);
    _config = _config.copyWith(syncFolderId: id);
    onConfigUpdated?.call(_config);
    return id;
  }

  Future<String> _ensureChildFolder(String parentId, String name) async {
    final cacheKey = '$parentId/$name';
    final cached = _folderIdCache[cacheKey];
    if (cached != null) return cached;

    final escapedName = name.replaceAll("'", r"\'");
    final q =
        "name='$escapedName' and '$parentId' in parents and "
        "mimeType='application/vnd.google-apps.folder' and trashed=false";
    final listUri = Uri.parse('$apiBaseUrl/files').replace(queryParameters: {
      'q': q,
      'fields': 'files(id,name)',
      'pageSize': '1',
    });
    final listRes = await _http.get(listUri, headers: await _authHeaders());
    if (listRes.statusCode >= 200 && listRes.statusCode < 300) {
      final files =
          (jsonDecode(listRes.body) as Map<String, dynamic>)['files']
              as List<dynamic>?;
      if (files != null && files.isNotEmpty) {
        final id = (files.first as Map<String, dynamic>)['id'] as String;
        _folderIdCache[cacheKey] = id;
        return id;
      }
    }

    final createRes = await _http.post(
      Uri.parse('$apiBaseUrl/files'),
      headers: await _authHeaders({'Content-Type': 'application/json'}),
      body: jsonEncode({
        'name': name,
        'mimeType': 'application/vnd.google-apps.folder',
        'parents': [parentId],
      }),
    );
    if (createRes.statusCode < 200 || createRes.statusCode >= 300) {
      throw StateError(
        'Failed to create Drive folder $name (${createRes.statusCode}): ${createRes.body}',
      );
    }
    final id = (jsonDecode(createRes.body) as Map<String, dynamic>)['id'] as String;
    _folderIdCache[cacheKey] = id;
    return id;
  }

  Future<(String parentId, String fileName)> _resolveParentAndName(
    String remotePath, {
    required bool createMissingFolders,
  }) async {
    final parts = remotePath
        .split('/')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    if (parts.isEmpty) throw ArgumentError('Empty remotePath');
    var parent = await _ensureRootSyncFolder();
    for (var i = 0; i < parts.length - 1; i++) {
      if (createMissingFolders) {
        parent = await _ensureChildFolder(parent, parts[i]);
      } else {
        final existing = await _findChildFolderId(parent, parts[i]);
        if (existing == null) return ('', parts.last);
        parent = existing;
      }
    }
    return (parent, parts.last);
  }

  Future<String?> _findChildFolderId(String parentId, String name) async {
    final cacheKey = '$parentId/$name';
    if (_folderIdCache.containsKey(cacheKey)) return _folderIdCache[cacheKey];
    final escapedName = name.replaceAll("'", r"\'");
    final q =
        "name='$escapedName' and '$parentId' in parents and "
        "mimeType='application/vnd.google-apps.folder' and trashed=false";
    final uri = Uri.parse('$apiBaseUrl/files').replace(queryParameters: {
      'q': q,
      'fields': 'files(id)',
      'pageSize': '1',
    });
    final res = await _http.get(uri, headers: await _authHeaders());
    if (res.statusCode < 200 || res.statusCode >= 300) return null;
    final files = (jsonDecode(res.body) as Map<String, dynamic>)['files']
        as List<dynamic>?;
    if (files == null || files.isEmpty) return null;
    final id = (files.first as Map<String, dynamic>)['id'] as String;
    _folderIdCache[cacheKey] = id;
    return id;
  }

  Future<Map<String, dynamic>?> _findFileInParent(
    String parentId,
    String fileName,
  ) async {
    if (parentId.isEmpty) return null;
    final escaped = fileName.replaceAll("'", r"\'");
    final q = "name='$escaped' and '$parentId' in parents and trashed=false";
    final uri = Uri.parse('$apiBaseUrl/files').replace(queryParameters: {
      'q': q,
      'fields': 'files(id,name,size,modifiedTime)',
      'pageSize': '1',
    });
    final res = await _http.get(uri, headers: await _authHeaders());
    if (res.statusCode < 200 || res.statusCode >= 300) return null;
    final files = (jsonDecode(res.body) as Map<String, dynamic>)['files']
        as List<dynamic>?;
    if (files == null || files.isEmpty) return null;
    return files.first as Map<String, dynamic>;
  }

  @override
  Future<bool> headObject(String remotePath) async {
    final (parentId, name) =
        await _resolveParentAndName(remotePath, createMissingFolders: false);
    if (parentId.isEmpty) return false;
    final file = await _findFileInParent(parentId, name);
    return file != null;
  }

  @override
  Future<void> putObject(
    String remotePath,
    Uint8List bytes, {
    String contentType = 'application/octet-stream',
  }) async {
    final (parentId, name) =
        await _resolveParentAndName(remotePath, createMissingFolders: true);
    final existing = await _findFileInParent(parentId, name);

    const boundary = 'sada_drive_multipart_boundary_7f31';
    final metadata = jsonEncode({
      'name': name,
      if (existing == null) 'parents': [parentId],
    });
    final bodyBuilder = BytesBuilder(copy: false)
      ..add(utf8.encode('--$boundary\r\n'))
      ..add(utf8.encode('Content-Type: application/json; charset=UTF-8\r\n\r\n'))
      ..add(utf8.encode(metadata))
      ..add(utf8.encode('\r\n--$boundary\r\n'))
      ..add(utf8.encode('Content-Type: $contentType\r\n\r\n'))
      ..add(bytes)
      ..add(utf8.encode('\r\n--$boundary--'));

    final method = existing != null ? 'PATCH' : 'POST';
    final uri = existing != null
        ? Uri.parse('$uploadBaseUrl/files/${existing['id']}?uploadType=multipart')
        : Uri.parse('$uploadBaseUrl/files?uploadType=multipart');
    final req = http.Request(method, uri);
    req.headers.addAll(
      await _authHeaders({'Content-Type': 'multipart/related; boundary=$boundary'}),
    );
    req.bodyBytes = bodyBuilder.toBytes();
    final res = await http.Response.fromStream(await _http.send(req));
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw StateError(
        'Drive upload $remotePath failed (${res.statusCode}): ${res.body}',
      );
    }
  }

  @override
  Future<Uint8List?> getObject(String remotePath) async {
    final (parentId, name) =
        await _resolveParentAndName(remotePath, createMissingFolders: false);
    if (parentId.isEmpty) return null;
    final existing = await _findFileInParent(parentId, name);
    if (existing == null) return null;
    final id = existing['id'] as String;
    return downloadFileById(id);
  }

  Future<Uint8List?> downloadFileById(String fileId) async {
    final uri = Uri.parse('$apiBaseUrl/files/$fileId?alt=media');
    final res = await _http.get(uri, headers: await _authHeaders());
    if (res.statusCode == 404) return null;
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw StateError('Drive download $fileId failed (${res.statusCode})');
    }
    return res.bodyBytes;
  }

  @override
  Future<List<RemoteObjectMeta>> listObjects(String prefix) async {
    final parts = prefix
        .split('/')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    var folderId = await _ensureRootSyncFolder();
    for (final seg in parts) {
      final next = await _findChildFolderId(folderId, seg);
      if (next == null) return const [];
      folderId = next;
    }

    final out = <RemoteObjectMeta>[];
    final cleanPrefix = parts.join('/');

    Future<void> walk(String dirId, String relDir) async {
      String? pageToken;
      do {
        final uri = Uri.parse('$apiBaseUrl/files').replace(queryParameters: {
          'q': "'$dirId' in parents and trashed=false",
          'fields': 'nextPageToken,files(id,name,mimeType,size,modifiedTime)',
          'pageSize': '200',
          'pageToken': ?pageToken,
        });
        final res = await _http.get(uri, headers: await _authHeaders());
        if (res.statusCode < 200 || res.statusCode >= 300) break;
        final json = jsonDecode(res.body) as Map<String, dynamic>;
        final files = json['files'] as List<dynamic>? ?? const [];
        for (final item in files.whereType<Map<String, dynamic>>()) {
          final id = item['id'] as String;
          final name = item['name'] as String;
          final mime = item['mimeType'] as String? ?? '';
          final relPath = relDir.isEmpty ? name : '$relDir/$name';
          if (mime == 'application/vnd.google-apps.folder') {
            await walk(id, relPath);
          } else {
            final size = int.tryParse(item['size']?.toString() ?? '0') ?? 0;
            final modStr = item['modifiedTime'] as String?;
            final modMs = modStr != null
                ? DateTime.tryParse(modStr)?.millisecondsSinceEpoch ?? 0
                : 0;
            out.add(
              RemoteObjectMeta(
                path: relPath,
                sizeBytes: size,
                modifiedAtMs: modMs,
                remoteId: id,
              ),
            );
          }
        }
        pageToken = json['nextPageToken'] as String?;
      } while (pageToken != null && pageToken.isNotEmpty);
    }

    await walk(folderId, cleanPrefix);
    return out;
  }

  @override
  Future<void> deleteObject(String remotePath) async {
    final (parentId, name) =
        await _resolveParentAndName(remotePath, createMissingFolders: false);
    if (parentId.isEmpty) return;
    final existing = await _findFileInParent(parentId, name);
    if (existing == null) return;
    await _http.delete(
      Uri.parse('$apiBaseUrl/files/${existing['id']}'),
      headers: await _authHeaders(),
    );
  }

  /// Resolves a Drive path such as `All my files Google 2/Audio/Audio_No_Music`
  /// starting from My Drive root.
  Future<String?> resolveDriveFolderByPath(String pathHint) async {
    var clean = pathHint.trim();
    // Strip Windows Drive mount prefix like `G:\My Drive\` if pasted directly.
    clean = clean.replaceFirst(
      RegExp(r'^[A-Za-z]:\\My Drive\\', caseSensitive: false),
      '',
    );
    clean = clean.replaceAll('\\', '/');
    final segments = clean
        .split('/')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    if (segments.isEmpty) return 'root';
    var current = 'root';
    for (final seg in segments) {
      final next = await _findChildFolderId(current, seg);
      if (next == null) return null;
      current = next;
    }
    return current;
  }

  /// Recursively lists all audio files under a Drive folder ID (for direct
  /// import from `Audio_No_Music` without downloading the whole folder upfront).
  Future<List<DriveAudioEntry>> listDriveAudioFolder(String folderId) async {
    const audioExts = {
      '.opus',
      '.ogg',
      '.mp3',
      '.flac',
      '.m4a',
      '.aac',
      '.wav',
      '.wv',
      '.ape',
    };
    final results = <DriveAudioEntry>[];

    Future<void> walk(String dirId, String prefix) async {
      String? pageToken;
      do {
        final uri = Uri.parse('$apiBaseUrl/files').replace(queryParameters: {
          'q': "'$dirId' in parents and trashed=false",
          'fields':
              'nextPageToken,files(id,name,mimeType,size,md5Checksum,modifiedTime)',
          'pageSize': '500',
          'pageToken': ?pageToken,
        });
        final res = await _http.get(uri, headers: await _authHeaders());
        if (res.statusCode < 200 || res.statusCode >= 300) break;
        final json = jsonDecode(res.body) as Map<String, dynamic>;
        final files = json['files'] as List<dynamic>? ?? const [];
        for (final item in files.whereType<Map<String, dynamic>>()) {
          final id = item['id'] as String;
          final name = item['name'] as String;
          final mime = item['mimeType'] as String? ?? '';
          final rel = prefix.isEmpty ? name : '$prefix/$name';
          if (mime == 'application/vnd.google-apps.folder') {
            await walk(id, rel);
          } else {
            final lower = name.toLowerCase();
            if (audioExts.any(lower.endsWith) || mime.startsWith('audio/')) {
              final size = int.tryParse(item['size']?.toString() ?? '0') ?? 0;
              final modStr = item['modifiedTime'] as String?;
              results.add(
                DriveAudioEntry(
                  fileId: id,
                  name: name,
                  sizeBytes: size,
                  mimeType: mime,
                  md5Checksum: item['md5Checksum'] as String? ?? '',
                  relativePath: rel,
                  modifiedAtMs: modStr != null
                      ? DateTime.tryParse(modStr)?.millisecondsSinceEpoch ?? 0
                      : 0,
                ),
              );
            }
          }
        }
        pageToken = json['nextPageToken'] as String?;
      } while (pageToken != null && pageToken.isNotEmpty);
    }

    await walk(folderId, '');
    return results;
  }

  /// Incremental change tracking via Google Drive `changes.list`.
  Future<(String nextPageToken, List<Map<String, dynamic>> changes)>
      fetchIncrementalChanges(String? pageToken) async {
    var token = pageToken ?? '';
    if (token.isEmpty) {
      final startRes = await _http.get(
        Uri.parse('$apiBaseUrl/changes/startPageToken'),
        headers: await _authHeaders(),
      );
      if (startRes.statusCode >= 200 && startRes.statusCode < 300) {
        token =
            (jsonDecode(startRes.body) as Map<String, dynamic>)['startPageToken']
                    as String? ??
                '';
      }
      return (token, const <Map<String, dynamic>>[]);
    }

    final changes = <Map<String, dynamic>>[];
    String? nextToken;
    var cursor = token;
    do {
      final uri = Uri.parse('$apiBaseUrl/changes').replace(queryParameters: {
        'pageToken': cursor,
        'fields': 'nextPageToken,newStartPageToken,changes(fileId,removed,file(id,name,trashed,md5Checksum,size))',
      });
      final res = await _http.get(uri, headers: await _authHeaders());
      if (res.statusCode < 200 || res.statusCode >= 300) break;
      final json = jsonDecode(res.body) as Map<String, dynamic>;
      final list = json['changes'] as List<dynamic>? ?? const [];
      changes.addAll(list.whereType<Map<String, dynamic>>());
      nextToken = json['nextPageToken'] as String?;
      if (nextToken != null) {
        cursor = nextToken;
      } else {
        cursor = json['newStartPageToken'] as String? ?? cursor;
      }
    } while (nextToken != null && nextToken.isNotEmpty);

    return (cursor, changes);
  }
}
