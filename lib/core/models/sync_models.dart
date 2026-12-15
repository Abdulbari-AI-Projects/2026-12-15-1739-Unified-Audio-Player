import 'dart:convert';

enum SyncBackendType {
  none,
  cloudflareR2,
  googleDrive,
  localFolder;

  static SyncBackendType fromString(String? raw) =>
      SyncBackendType.values.firstWhere(
        (v) => v.name == raw,
        orElse: () => SyncBackendType.none,
      );
}

enum SyncOpType {
  upsertTrack,
  setTrackField,
  deleteTrack,
  restoreTrack,
  upsertPlaylist,
  deletePlaylist,
  upsertPlaylistItem,
  deletePlaylistItem,
  recordPlayEvent,
}

class SyncOp {
  const SyncOp({
    required this.opId,
    required this.hlc,
    required this.deviceId,
    required this.entityType,
    required this.entityId,
    required this.opType,
    required this.payload,
  });

  final String opId;
  final String hlc;
  final String deviceId;
  final String entityType;
  final String entityId;
  final SyncOpType opType;
  final Map<String, dynamic> payload;

  Map<String, dynamic> toJson() => {
        'opId': opId,
        'hlc': hlc,
        'deviceId': deviceId,
        'entityType': entityType,
        'entityId': entityId,
        'opType': opType.name,
        'payload': payload,
      };

  factory SyncOp.fromJson(Map<String, dynamic> json) => SyncOp(
        opId: json['opId'] as String,
        hlc: json['hlc'] as String,
        deviceId: json['deviceId'] as String,
        entityType: json['entityType'] as String,
        entityId: json['entityId'] as String,
        opType: SyncOpType.values.firstWhere(
          (v) => v.name == json['opType'],
          orElse: () => SyncOpType.setTrackField,
        ),
        payload: (json['payload'] as Map<String, dynamic>?) ?? const {},
      );
}

enum ConflictResolution {
  autoRemoteWon,
  autoLocalWon,
  keptLocal,
  keptRemote,
}

class SyncConflict {
  const SyncConflict({
    required this.conflictId,
    required this.entityType,
    required this.entityId,
    required this.fieldName,
    required this.localValue,
    required this.remoteValue,
    required this.localHlc,
    required this.remoteHlc,
    required this.resolution,
    required this.createdAtMs,
  });

  final String conflictId;
  final String entityType;
  final String entityId;
  final String fieldName;
  final String localValue;
  final String remoteValue;
  final String localHlc;
  final String remoteHlc;
  final ConflictResolution resolution;
  final int createdAtMs;
}

class SyncDevice {
  const SyncDevice({
    required this.deviceId,
    required this.name,
    required this.platform,
    required this.lastSyncMs,
    required this.lastHlc,
  });

  final String deviceId;
  final String name;
  final String platform;
  final int lastSyncMs;
  final String lastHlc;

  Map<String, dynamic> toJson() => {
        'deviceId': deviceId,
        'name': name,
        'platform': platform,
        'lastSyncMs': lastSyncMs,
        'lastHlc': lastHlc,
      };

  factory SyncDevice.fromJson(Map<String, dynamic> json) => SyncDevice(
        deviceId: json['deviceId'] as String? ?? '',
        name: json['name'] as String? ?? 'Unknown Device',
        platform: json['platform'] as String? ?? 'unknown',
        lastSyncMs: (json['lastSyncMs'] as num?)?.toInt() ?? 0,
        lastHlc: json['lastHlc'] as String? ?? '',
      );
}

class R2Config {
  const R2Config({
    this.accountId = '',
    this.bucketName = '',
    this.accessKeyId = '',
    this.secretAccessKey = '',
    this.customEndpoint = '',
    this.prefix = 'sada/v1/',
    this.uploadAudioBlobs = true,
  });

  final String accountId;
  final String bucketName;
  final String accessKeyId;
  final String secretAccessKey;
  final String customEndpoint;
  final String prefix;
  final bool uploadAudioBlobs;

  bool get isConfigured =>
      (accountId.isNotEmpty || customEndpoint.isNotEmpty) &&
      bucketName.isNotEmpty &&
      accessKeyId.isNotEmpty &&
      secretAccessKey.isNotEmpty;

  Uri get endpointUri {
    if (customEndpoint.trim().isNotEmpty) {
      return Uri.parse(customEndpoint.trim());
    }
    return Uri.parse('https://${accountId.trim()}.r2.cloudflarestorage.com');
  }

  R2Config copyWith({
    String? accountId,
    String? bucketName,
    String? accessKeyId,
    String? secretAccessKey,
    String? customEndpoint,
    String? prefix,
    bool? uploadAudioBlobs,
  }) =>
      R2Config(
        accountId: accountId ?? this.accountId,
        bucketName: bucketName ?? this.bucketName,
        accessKeyId: accessKeyId ?? this.accessKeyId,
        secretAccessKey: secretAccessKey ?? this.secretAccessKey,
        customEndpoint: customEndpoint ?? this.customEndpoint,
        prefix: prefix ?? this.prefix,
        uploadAudioBlobs: uploadAudioBlobs ?? this.uploadAudioBlobs,
      );

  Map<String, dynamic> toJson() => {
        'accountId': accountId,
        'bucketName': bucketName,
        'accessKeyId': accessKeyId,
        'secretAccessKey': secretAccessKey,
        'customEndpoint': customEndpoint,
        'prefix': prefix,
        'uploadAudioBlobs': uploadAudioBlobs,
      };

  factory R2Config.fromJson(Map<String, dynamic> json) => R2Config(
        accountId: json['accountId'] as String? ?? '',
        bucketName: json['bucketName'] as String? ?? '',
        accessKeyId: json['accessKeyId'] as String? ?? '',
        secretAccessKey: json['secretAccessKey'] as String? ?? '',
        customEndpoint: json['customEndpoint'] as String? ?? '',
        prefix: json['prefix'] as String? ?? 'sada/v1/',
        uploadAudioBlobs: json['uploadAudioBlobs'] as bool? ?? true,
      );
}

class GoogleDriveConfig {
  const GoogleDriveConfig({
    this.clientId = '',
    this.clientSecret = '',
    this.accessToken = '',
    this.refreshToken = '',
    this.expiresAtMs = 0,
    this.syncFolderName = 'SadaSync',
    this.syncFolderId = '',
    this.importFolderPath =
        r'G:\My Drive\All my files Google 2\Audio\Audio_No_Music',
    this.importDriveFolderId = '',
    this.changePageToken = '',
  });

  final String clientId;
  final String clientSecret;
  final String accessToken;
  final String refreshToken;
  final int expiresAtMs;
  final String syncFolderName;
  final String syncFolderId;
  final String importFolderPath;
  final String importDriveFolderId;
  final String changePageToken;

  bool get hasTokens => accessToken.isNotEmpty || refreshToken.isNotEmpty;

  GoogleDriveConfig copyWith({
    String? clientId,
    String? clientSecret,
    String? accessToken,
    String? refreshToken,
    int? expiresAtMs,
    String? syncFolderName,
    String? syncFolderId,
    String? importFolderPath,
    String? importDriveFolderId,
    String? changePageToken,
  }) =>
      GoogleDriveConfig(
        clientId: clientId ?? this.clientId,
        clientSecret: clientSecret ?? this.clientSecret,
        accessToken: accessToken ?? this.accessToken,
        refreshToken: refreshToken ?? this.refreshToken,
        expiresAtMs: expiresAtMs ?? this.expiresAtMs,
        syncFolderName: syncFolderName ?? this.syncFolderName,
        syncFolderId: syncFolderId ?? this.syncFolderId,
        importFolderPath: importFolderPath ?? this.importFolderPath,
        importDriveFolderId: importDriveFolderId ?? this.importDriveFolderId,
        changePageToken: changePageToken ?? this.changePageToken,
      );

  Map<String, dynamic> toJson() => {
        'clientId': clientId,
        'clientSecret': clientSecret,
        'accessToken': accessToken,
        'refreshToken': refreshToken,
        'expiresAtMs': expiresAtMs,
        'syncFolderName': syncFolderName,
        'syncFolderId': syncFolderId,
        'importFolderPath': importFolderPath,
        'importDriveFolderId': importDriveFolderId,
        'changePageToken': changePageToken,
      };

  factory GoogleDriveConfig.fromJson(Map<String, dynamic> json) =>
      GoogleDriveConfig(
        clientId: json['clientId'] as String? ?? '',
        clientSecret: json['clientSecret'] as String? ?? '',
        accessToken: json['accessToken'] as String? ?? '',
        refreshToken: json['refreshToken'] as String? ?? '',
        expiresAtMs: (json['expiresAtMs'] as num?)?.toInt() ?? 0,
        syncFolderName: json['syncFolderName'] as String? ?? 'SadaSync',
        syncFolderId: json['syncFolderId'] as String? ?? '',
        importFolderPath: json['importFolderPath'] as String? ??
            r'G:\My Drive\All my files Google 2\Audio\Audio_No_Music',
        importDriveFolderId: json['importDriveFolderId'] as String? ?? '',
        changePageToken: json['changePageToken'] as String? ?? '',
      );
}

class OfflineCachePolicy {
  const OfflineCachePolicy({
    this.maxCacheMb = 4096,
    this.wifiOnlyDownloads = true,
    this.prefetchCount = 3,
    this.autoPinFavorites = true,
    this.autoPurgeDislikedCache = true,
  });

  final int maxCacheMb;
  final bool wifiOnlyDownloads;
  final int prefetchCount;
  final bool autoPinFavorites;
  final bool autoPurgeDislikedCache;

  OfflineCachePolicy copyWith({
    int? maxCacheMb,
    bool? wifiOnlyDownloads,
    int? prefetchCount,
    bool? autoPinFavorites,
    bool? autoPurgeDislikedCache,
  }) =>
      OfflineCachePolicy(
        maxCacheMb: (maxCacheMb ?? this.maxCacheMb).clamp(128, 131072),
        wifiOnlyDownloads: wifiOnlyDownloads ?? this.wifiOnlyDownloads,
        prefetchCount: (prefetchCount ?? this.prefetchCount).clamp(0, 20),
        autoPinFavorites: autoPinFavorites ?? this.autoPinFavorites,
        autoPurgeDislikedCache:
            autoPurgeDislikedCache ?? this.autoPurgeDislikedCache,
      );

  Map<String, dynamic> toJson() => {
        'maxCacheMb': maxCacheMb,
        'wifiOnlyDownloads': wifiOnlyDownloads,
        'prefetchCount': prefetchCount,
        'autoPinFavorites': autoPinFavorites,
        'autoPurgeDislikedCache': autoPurgeDislikedCache,
      };

  factory OfflineCachePolicy.fromJson(Map<String, dynamic> json) =>
      OfflineCachePolicy(
        maxCacheMb: (json['maxCacheMb'] as num?)?.toInt() ?? 4096,
        wifiOnlyDownloads: json['wifiOnlyDownloads'] as bool? ?? true,
        prefetchCount: (json['prefetchCount'] as num?)?.toInt() ?? 3,
        autoPinFavorites: json['autoPinFavorites'] as bool? ?? true,
        autoPurgeDislikedCache:
            json['autoPurgeDislikedCache'] as bool? ?? true,
      );

  String encode() => jsonEncode(toJson());
}

enum SyncPhase { idle, syncing, error, offline }

class SyncStatusSnapshot {
  const SyncStatusSnapshot({
    this.phase = SyncPhase.idle,
    this.backendType = SyncBackendType.none,
    this.pendingOutboxCount = 0,
    this.lastSyncAtMs,
    this.lastSummary = '',
    this.lastError,
    this.progressFraction = 0.0,
    this.bytesUploaded = 0,
    this.bytesDownloaded = 0,
  });

  final SyncPhase phase;
  final SyncBackendType backendType;
  final int pendingOutboxCount;
  final int? lastSyncAtMs;
  final String lastSummary;
  final String? lastError;
  final double progressFraction;
  final int bytesUploaded;
  final int bytesDownloaded;

  SyncStatusSnapshot copyWith({
    SyncPhase? phase,
    SyncBackendType? backendType,
    int? pendingOutboxCount,
    int? lastSyncAtMs,
    String? lastSummary,
    String? lastError,
    bool clearError = false,
    double? progressFraction,
    int? bytesUploaded,
    int? bytesDownloaded,
  }) =>
      SyncStatusSnapshot(
        phase: phase ?? this.phase,
        backendType: backendType ?? this.backendType,
        pendingOutboxCount: pendingOutboxCount ?? this.pendingOutboxCount,
        lastSyncAtMs: lastSyncAtMs ?? this.lastSyncAtMs,
        lastSummary: lastSummary ?? this.lastSummary,
        lastError: clearError ? null : (lastError ?? this.lastError),
        progressFraction: progressFraction ?? this.progressFraction,
        bytesUploaded: bytesUploaded ?? this.bytesUploaded,
        bytesDownloaded: bytesDownloaded ?? this.bytesDownloaded,
      );
}
