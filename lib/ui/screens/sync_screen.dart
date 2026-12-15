import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/sync_models.dart';
import '../../core/services/library_scanner.dart';
import '../../core/sync/google_drive_client.dart';
import '../../core/sync/local_folder_sync_backend.dart';
import '../../core/sync/r2_s3_client.dart';
import '../../state/providers.dart';
import '../theme/sada_theme.dart';

class SyncScreen extends ConsumerStatefulWidget {
  const SyncScreen({super.key});

  @override
  ConsumerState<SyncScreen> createState() => _SyncScreenState();
}

class _SyncScreenState extends ConsumerState<SyncScreen> {
  SyncBackendType _selectedBackend = SyncBackendType.cloudflareR2;
  final _r2Account = TextEditingController();
  final _r2Bucket = TextEditingController();
  final _r2AccessKey = TextEditingController();
  final _r2SecretKey = TextEditingController();
  final _r2Endpoint = TextEditingController();
  final _r2Prefix = TextEditingController(text: 'sada/v1/');
  bool _r2UploadAudio = true;

  final _gdClientId = TextEditingController();
  final _gdClientSecret = TextEditingController();
  final _gdSyncFolder = TextEditingController(text: 'SadaSync');
  final _gdImportPath = TextEditingController(
    text: LibraryScanner.defaultGoogleDriveAudioNoMusicPath,
  );
  final _gdAuthCode = TextEditingController();
  DrivePkceSession? _pkceSession;

  final _localSyncDir = TextEditingController();
  String _connMessage = '';
  int _cachedBytes = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadSavedConfig());
  }

  Future<void> _loadSavedConfig() async {
    final services = ref.read(sadaServicesProvider);
    final savedBackend = SyncBackendType.fromString(
      services.db.getSetting('sync_backend_type'),
    );
    final rawR2 = await services.vault.read('r2_config');
    if (rawR2 != null) {
      final cfg = R2Config.fromJson(jsonDecode(rawR2) as Map<String, dynamic>);
      _r2Account.text = cfg.accountId;
      _r2Bucket.text = cfg.bucketName;
      _r2AccessKey.text = cfg.accessKeyId;
      _r2SecretKey.text = cfg.secretAccessKey;
      _r2Endpoint.text = cfg.customEndpoint;
      _r2Prefix.text = cfg.prefix;
      _r2UploadAudio = cfg.uploadAudioBlobs;
    }
    final rawGd = await services.vault.read('gdrive_config');
    if (rawGd != null) {
      final gd = GoogleDriveConfig.fromJson(
        jsonDecode(rawGd) as Map<String, dynamic>,
      );
      _gdClientId.text = gd.clientId;
      _gdClientSecret.text = gd.clientSecret;
      _gdSyncFolder.text = gd.syncFolderName;
      _gdImportPath.text = gd.importFolderPath;
    }
    _localSyncDir.text = services.db.getSetting('local_sync_folder') ?? '';
    final bytes = await services.cacheManager.totalCachedBytes();
    if (mounted) {
      setState(() {
        if (savedBackend != SyncBackendType.none) {
          _selectedBackend = savedBackend;
        }
        _cachedBytes = bytes;
      });
    }
  }

  @override
  void dispose() {
    _r2Account.dispose();
    _r2Bucket.dispose();
    _r2AccessKey.dispose();
    _r2SecretKey.dispose();
    _r2Endpoint.dispose();
    _r2Prefix.dispose();
    _gdClientId.dispose();
    _gdClientSecret.dispose();
    _gdSyncFolder.dispose();
    _gdImportPath.dispose();
    _gdAuthCode.dispose();
    _localSyncDir.dispose();
    super.dispose();
  }

  Future<void> _saveR2AndTest({required bool testOnly}) async {
    final s = SadaStrings.of(context);
    final services = ref.read(sadaServicesProvider);
    final cfg = R2Config(
      accountId: _r2Account.text.trim(),
      bucketName: _r2Bucket.text.trim(),
      accessKeyId: _r2AccessKey.text.trim(),
      secretAccessKey: _r2SecretKey.text.trim(),
      customEndpoint: _r2Endpoint.text.trim(),
      prefix: _r2Prefix.text.trim().isEmpty ? 'sada/v1/' : _r2Prefix.text.trim(),
      uploadAudioBlobs: _r2UploadAudio,
    );
    await services.vault.write('r2_config', jsonEncode(cfg.toJson()));
    if (!cfg.isConfigured) {
      setState(() {
        _connMessage = s.t(
          'Enter Bucket Name, Access Key, Secret Key, and Account ID/Endpoint.',
          'أدخل معرف الحساب واسم الحاوية ومفاتيح الوصول.',
        );
      });
      return;
    }
    final backend = R2SyncBackend(config: cfg);
    if (!testOnly) {
      services.db.setSetting('sync_backend_type', SyncBackendType.cloudflareR2.name);
      services.syncEngine.setBackend(backend);
    }
    final ok = await backend.testConnection();
    if (mounted) {
      setState(() {
        _connMessage = ok
            ? s.t('Cloudflare R2 connected successfully!', 'تم الاتصال بـ Cloudflare R2 بنجاح!')
            : s.t('R2 connection failed — verify endpoint & keys.', 'فشل الاتصال بـ R2 — تحقق من البيانات.');
      });
    }
  }

  Future<GoogleDriveSyncBackend> _buildDriveBackend() async {
    final services = ref.read(sadaServicesProvider);
    final raw = await services.vault.read('gdrive_config');
    final existing = raw != null
        ? GoogleDriveConfig.fromJson(jsonDecode(raw) as Map<String, dynamic>)
        : const GoogleDriveConfig();
    final updated = existing.copyWith(
      clientId: _gdClientId.text.trim(),
      clientSecret: _gdClientSecret.text.trim(),
      syncFolderName: _gdSyncFolder.text.trim().isEmpty
          ? 'SadaSync'
          : _gdSyncFolder.text.trim(),
      importFolderPath: _gdImportPath.text.trim(),
    );
    await services.vault.write('gdrive_config', jsonEncode(updated.toJson()));
    return GoogleDriveSyncBackend(
      config: updated,
      onConfigUpdated: (u) =>
          services.vault.write('gdrive_config', jsonEncode(u.toJson())),
    );
  }

  Future<void> _saveLocalSync() async {
    final s = SadaStrings.of(context);
    final services = ref.read(sadaServicesProvider);
    final path = _localSyncDir.text.trim();
    if (path.isEmpty) return;
    services.db.setSetting('local_sync_folder', path);
    services.db.setSetting('sync_backend_type', SyncBackendType.localFolder.name);
    services.syncEngine.setBackend(LocalFolderSyncBackend(Directory(path)));
    setState(() {
      _connMessage = s.t('Local folder sync active: $path', 'مزامنة المجلد المحلي مفعلة.');
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = SadaStrings.of(context);
    final cs = Theme.of(context).colorScheme;
    final services = ref.watch(sadaServicesProvider);
    final status = ref.watch(syncStatusProvider).asData?.value ??
        services.syncEngine.status;
    final conflicts = ref.watch(syncConflictsProvider);
    final devices = services.db.getSyncDevices();
    final policy = services.cacheManager.policy;

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
      children: [
        // Status Banner Card
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      status.phase == SyncPhase.error
                          ? Icons.sync_problem_rounded
                          : Icons.cloud_sync_rounded,
                      color: status.phase == SyncPhase.error
                          ? SadaPalette.crimsonDisliked
                          : cs.primary,
                      size: 26,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            s.t('Multi-Device Offline-First CRDT Sync',
                                'المزامنة متعددة الأجهزة (أوفلاين أولاً)'),
                            style: Theme.of(context)
                                .textTheme
                                .titleMedium
                                ?.copyWith(fontWeight: FontWeight.w800),
                          ),
                          Text(
                            'Backend: ${status.backendType.name} · Outbox: ${status.pendingOutboxCount} ops · ${status.lastSummary.isEmpty ? s.t("Ready", "جاهز") : status.lastSummary}',
                            style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                    FilledButton.icon(
                      key: const ValueKey('sync_now_btn'),
                      onPressed: status.phase == SyncPhase.syncing
                          ? null
                          : () => services.syncEngine.syncNow(),
                      icon: const Icon(Icons.sync_rounded, size: 18),
                      label: Text(s.syncNow),
                    ),
                  ],
                ),
                if (status.phase == SyncPhase.syncing) ...[
                  const SizedBox(height: 10),
                  LinearProgressIndicator(value: status.progressFraction),
                ],
                if (_connMessage.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(
                    _connMessage,
                    style: TextStyle(color: cs.primary, fontWeight: FontWeight.w600),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),

        // Cloud Backend Selector
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  s.t('Sync Cloud / Storage Provider', 'مزود المزامنة والتخزين السحابي'),
                  style: Theme.of(context)
                      .textTheme
                      .titleSmall
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 10),
                SegmentedButton<SyncBackendType>(
                  segments: const [
                    ButtonSegment(
                      value: SyncBackendType.cloudflareR2,
                      label: Text('Cloudflare R2 (10GB)'),
                    ),
                    ButtonSegment(
                      value: SyncBackendType.googleDrive,
                      label: Text('Google Drive'),
                    ),
                    ButtonSegment(
                      value: SyncBackendType.localFolder,
                      label: Text('Local / NAS'),
                    ),
                  ],
                  selected: {
                    _selectedBackend == SyncBackendType.none
                        ? SyncBackendType.cloudflareR2
                        : _selectedBackend,
                  },
                  onSelectionChanged: (sel) =>
                      setState(() => _selectedBackend = sel.first),
                ),
                const SizedBox(height: 14),
                if (_selectedBackend == SyncBackendType.cloudflareR2) ...[
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _r2Account,
                          decoration: const InputDecoration(labelText: 'Account ID'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: _r2Bucket,
                          decoration: const InputDecoration(labelText: 'Bucket Name'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _r2AccessKey,
                          decoration: const InputDecoration(labelText: 'Access Key ID'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: _r2SecretKey,
                          obscureText: true,
                          decoration: const InputDecoration(labelText: 'Secret Access Key'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _r2Endpoint,
                          decoration: const InputDecoration(
                            labelText: 'Custom S3 Endpoint (optional)',
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: _r2Prefix,
                          decoration: const InputDecoration(labelText: 'Key Prefix'),
                        ),
                      ),
                    ],
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: _r2UploadAudio,
                    title: Text(
                      s.t('Upload content-addressed audio & art blobs to R2 (~4.1 GB fits inside 10 GB free tier)',
                          'رفع الملفات الصوتية والأغلفة إلى R2'),
                      style: const TextStyle(fontSize: 12.5),
                    ),
                    onChanged: (v) => setState(() => _r2UploadAudio = v),
                  ),
                  Wrap(
                    spacing: 8,
                    children: [
                      FilledButton(
                        key: const ValueKey('r2_save_connect_btn'),
                        onPressed: () => _saveR2AndTest(testOnly: false),
                        child: Text(s.t('Save & Connect R2', 'حفظ واتصال بـ R2')),
                      ),
                      OutlinedButton(
                        onPressed: () => _saveR2AndTest(testOnly: true),
                        child: Text(s.t('Test Connection', 'اختبار الاتصال')),
                      ),
                    ],
                  ),
                ] else if (_selectedBackend == SyncBackendType.googleDrive) ...[
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _gdClientId,
                          decoration: const InputDecoration(labelText: 'OAuth Client ID'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: _gdClientSecret,
                          obscureText: true,
                          decoration: const InputDecoration(
                            labelText: 'OAuth Client Secret',
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _gdSyncFolder,
                          decoration: const InputDecoration(labelText: 'Sync Folder Name'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        flex: 2,
                        child: TextField(
                          controller: _gdImportPath,
                          decoration: const InputDecoration(
                            labelText: 'Drive Audio Folder Path (Audio_No_Music)',
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: () async {
                          final backend = await _buildDriveBackend();
                          final pkce = backend.createPkceSession();
                          setState(() {
                            _pkceSession = pkce;
                            _connMessage = 'Auth URL ready: ${pkce.authUri}';
                          });
                        },
                        icon: const Icon(Icons.key_rounded, size: 16),
                        label: Text(s.t('Generate PKCE OAuth Link', 'إنشاء رابط المصادقة')),
                      ),
                      FilledButton(
                        onPressed: () async {
                          final backend = await _buildDriveBackend();
                          services.db.setSetting(
                              'sync_backend_type', SyncBackendType.googleDrive.name);
                          services.syncEngine.setBackend(backend);
                          setState(() {
                            _connMessage = s.t(
                              'Google Drive backend configured.',
                              'تم حفظ إعدادات Google Drive.',
                            );
                          });
                        },
                        child: Text(s.t('Save Drive Config', 'حفظ الإعدادات')),
                      ),
                    ],
                  ),
                  if (_pkceSession != null) ...[
                    const SizedBox(height: 10),
                    SelectableText(
                      _pkceSession!.authUri.toString(),
                      style: TextStyle(fontSize: 11, color: cs.primary),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _gdAuthCode,
                            decoration: const InputDecoration(
                              labelText: 'Paste OAuth Authorization Code',
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          onPressed: () async {
                            final backend = await _buildDriveBackend();
                            await backend.exchangeAuthorizationCode(
                              code: _gdAuthCode.text.trim(),
                              codeVerifier: _pkceSession!.codeVerifier,
                              redirectUri: _pkceSession!.redirectUri,
                            );
                            services.syncEngine.setBackend(backend);
                            setState(() {
                              _connMessage = s.t(
                                'Google Drive OAuth tokens stored in SecureVault!',
                                'تم حفظ رموز Google Drive بنجاح!',
                              );
                            });
                          },
                          child: Text(s.t('Exchange Code', 'تفعيل الرمز')),
                        ),
                      ],
                    ),
                  ],
                ] else ...[
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _localSyncDir,
                          decoration: InputDecoration(
                            labelText: s.t('Shared Local / NAS Sync Folder',
                                'مجلد المزامنة المحلي أو الشبكي'),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton(
                        onPressed: () async {
                          final uri = await FilePicker.pickDirectory();
                          if (uri != null) {
                            setState(() {
                              _localSyncDir.text = uri.scheme == 'file'
                                  ? uri.toFilePath()
                                  : uri.toString();
                            });
                          }
                        },
                        child: Text(s.t('Browse', 'استعراض')),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        onPressed: _saveLocalSync,
                        child: Text(s.t('Connect', 'اتصال')),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),

        // Offline Cache Manager Card
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            s.t('Smart Offline Cache Policy',
                                'إدارة التخزين المؤقت للأوفلاين'),
                            style: Theme.of(context)
                                .textTheme
                                .titleSmall
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                          Text(
                            'Cached: ${formatBytes(_cachedBytes)} / Budget: ${policy.maxCacheMb} MB',
                            style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                    OutlinedButton(
                      key: const ValueKey('enforce_cache_btn'),
                      onPressed: () async {
                        final evicted = await services.cacheManager.enforceBudget();
                        final bytes = await services.cacheManager.totalCachedBytes();
                        if (mounted) {
                          setState(() {
                            _cachedBytes = bytes;
                            _connMessage = s.t(
                              'Enforced cache policy (evicted $evicted item(s)).',
                              'تم تطبيق سياسة الكاش.',
                            );
                          });
                        }
                      },
                      child: Text(s.t('Enforce Budget', 'تنظيف الكاش')),
                    ),
                  ],
                ),
                Slider(
                  min: 256,
                  max: 16384,
                  divisions: 63,
                  label: '${policy.maxCacheMb} MB',
                  value: policy.maxCacheMb.toDouble().clamp(256, 16384),
                  onChanged: (v) {
                    final next = policy.copyWith(maxCacheMb: v.round());
                    services.cacheManager.policy = next;
                    services.db.setSetting('offline_cache_policy', next.encode());
                    setState(() {});
                  },
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(s.t('Auto-pin 5★ Favorites offline forever',
                      'تثبيت مقاطع 5★ للأوفلاين تلقائياً')),
                  value: policy.autoPinFavorites,
                  onChanged: (v) {
                    final next = policy.copyWith(autoPinFavorites: v);
                    services.cacheManager.policy = next;
                    services.db.setSetting('offline_cache_policy', next.encode());
                    setState(() {});
                  },
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(s.t('Auto-purge 1★ Disliked cache files',
                      'حذف ملفات الكاش لمقاطع 1★ تلقائياً')),
                  value: policy.autoPurgeDislikedCache,
                  onChanged: (v) {
                    final next = policy.copyWith(autoPurgeDislikedCache: v);
                    services.cacheManager.policy = next;
                    services.db.setSetting('offline_cache_policy', next.encode());
                    setState(() {});
                  },
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(s.t('Download unpinned streams on Wi-Fi only',
                      'تنزيل الصوتيات عبر الواي فاي فقط')),
                  value: policy.wifiOnlyDownloads,
                  onChanged: (v) {
                    final next = policy.copyWith(wifiOnlyDownloads: v);
                    services.cacheManager.policy = next;
                    services.db.setSetting('offline_cache_policy', next.encode());
                    setState(() {});
                  },
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),

        // Conflict Audit Inspector + Devices
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  s.t('CRDT Conflict Audit & Devices (${devices.length} devices)',
                      'سجل تعارضات المزامنة والأجهزة (${devices.length})'),
                  style: Theme.of(context)
                      .textTheme
                      .titleSmall
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                if (conflicts.isEmpty)
                  Text(
                    s.t('No concurrent multi-device conflicts recorded.',
                        'لا توجد تعارضات مزامنة حالياً.'),
                    style: TextStyle(color: cs.onSurfaceVariant),
                  )
                else
                  for (final c in conflicts)
                    Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: cs.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: cs.outline),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${c.entityType}.${c.fieldName} · ${c.resolution.name}',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Local: "${c.localValue}" vs Remote: "${c.remoteValue}"',
                            style: const TextStyle(fontSize: 12.5),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            children: [
                              OutlinedButton(
                                key: ValueKey('conflict_keep_local_${c.conflictId}'),
                                onPressed: () => services.syncEngine
                                    .resolveConflict(c.conflictId, keepLocal: true),
                                child: Text(s.t('Keep Local', 'إبقاء المحلي')),
                              ),
                              OutlinedButton(
                                key: ValueKey('conflict_keep_remote_${c.conflictId}'),
                                onPressed: () => services.syncEngine.resolveConflict(
                                    c.conflictId,
                                    keepLocal: false),
                                child: Text(s.t('Keep Remote', 'اعتماد البعيد')),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
