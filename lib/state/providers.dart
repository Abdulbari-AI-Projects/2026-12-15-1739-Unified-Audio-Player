import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../core/audio/audio_converter_service.dart';
import '../core/audio/metadata_service.dart';
import '../core/audio/mpv_audio_engine.dart';
import '../core/audio/simulated_audio_engine.dart';
import '../core/database/sada_database.dart';
import '../core/models/dsp_settings.dart';
import '../core/models/hotkey_config.dart';
import '../core/models/playlist.dart';
import '../core/models/stats_models.dart';
import '../core/models/sync_models.dart';
import '../core/models/track.dart';
import '../core/security/secure_vault.dart';
import '../core/services/desktop_integration.dart';
import '../core/services/duplicate_finder.dart';
import '../core/services/library_scanner.dart';
import '../core/services/smart_playlist_engine.dart';
import '../core/services/taste_engine.dart';
import '../core/sync/google_drive_client.dart';
import '../core/sync/local_folder_sync_backend.dart';
import '../core/sync/offline_cache_manager.dart';
import '../core/sync/r2_s3_client.dart';
import '../core/sync/sync_backend.dart';
import '../core/sync/sync_engine.dart';
import 'playback_controller.dart';

enum AppThemeChoice { obsidianDark, pureOled, lightStudio }

enum AppNavSection {
  home,
  library,
  playlists,
  search,
  dspStudio,
  stats,
  tools,
  sync,
  settings,
}

class SadaAppServices {
  SadaAppServices({
    required this.db,
    required this.vault,
    required this.metadataService,
    required this.syncEngine,
    required this.cacheManager,
    required this.playbackController,
    required this.scanner,
    required this.tasteEngine,
    required this.smartPlaylistEngine,
    required this.duplicateFinder,
    required this.converterService,
    required this.desktopIntegration,
    required this.dataDir,
  });

  final SadaDatabase db;
  final SecureVault vault;
  final MetadataService metadataService;
  final SyncEngine syncEngine;
  final OfflineCacheManager cacheManager;
  final PlaybackController playbackController;
  final LibraryScanner scanner;
  final TasteEngine tasteEngine;
  final SmartPlaylistEngine smartPlaylistEngine;
  final DuplicateFinder duplicateFinder;
  final AudioConverterService converterService;
  final DesktopIntegration desktopIntegration;
  final Directory dataDir;

  Future<void> dispose() async {
    await desktopIntegration.dispose();
    await playbackController.dispose();
    await playbackController.engine.dispose();
    await playbackController.fallbackSampleEngine?.dispose();
    syncEngine.dispose();
    db.close();
  }

  static Future<SadaAppServices> bootstrap({
    required Directory dataDir,
    bool useSimulatedEngine = false,
    bool enableDesktopIntegration = true,
    bool seedDemoIfEmpty = true,
  }) async {
    await dataDir.create(recursive: true);
    final artDir = Directory(p.join(dataDir.path, 'artwork_cache'));
    final audioCacheDir = Directory(p.join(dataDir.path, 'audio_cache'));
    final vaultDir = Directory(p.join(dataDir.path, 'vault'));

    final db = SadaDatabase.openFile(p.join(dataDir.path, 'sada.sqlite'));
    final vault = SecureVault(vaultDir);

    var deviceId = db.getSyncState('device_id') ?? '';
    if (deviceId.isEmpty) {
      deviceId = '${Platform.operatingSystem}-${const Uuid().v4().substring(0, 8)}';
      db.setSyncState('device_id', deviceId);
    }

    final metadataService = MetadataService(artworkCacheDir: artDir);
    final syncEngine = SyncEngine(
      db: db,
      deviceId: deviceId,
      deviceName: Platform.localHostname.isNotEmpty
          ? Platform.localHostname
          : 'Sada ${Platform.operatingSystem}',
      platformName: Platform.operatingSystem,
      artworkCacheDir: artDir,
      audioCacheDir: audioCacheDir,
    );

    // Restore configured sync backend if present.
    final backendType = SyncBackendType.fromString(
      db.getSetting('sync_backend_type'),
    );
    final cachePolicyJson = db.getSetting('offline_cache_policy');
    final cachePolicy = cachePolicyJson != null
        ? OfflineCachePolicy.fromJson(
            jsonDecode(cachePolicyJson) as Map<String, dynamic>,
          )
        : const OfflineCachePolicy();

    final cacheManager = OfflineCacheManager(
      db: db,
      cacheDir: audioCacheDir,
      policy: cachePolicy,
    );

    if (backendType != SyncBackendType.none) {
      final restoredBackend = await buildBackendFromVault(
        type: backendType,
        db: db,
        vault: vault,
      );
      if (restoredBackend != null) {
        syncEngine.setBackend(restoredBackend);
      }
    }

    final primaryEngine = useSimulatedEngine
        ? SimulatedAudioEngine()
        : MpvAudioEngine(enableMediaSession: enableDesktopIntegration);
    final sampleEngine = useSimulatedEngine ? null : SimulatedAudioEngine();

    final cooldown =
        int.tryParse(db.getSetting('overplayed_cooldown_days') ?? '') ?? 14;
    final tasteEngine = TasteEngine(overplayedCooldownDays: cooldown);
    final smartPlaylistEngine = SmartPlaylistEngine(tasteEngine: tasteEngine);
    final playbackController = PlaybackController(
      db: db,
      syncEngine: syncEngine,
      cacheManager: cacheManager,
      metadataService: metadataService,
      engine: primaryEngine,
      fallbackSampleEngine: sampleEngine,
      tasteEngine: tasteEngine,
    );

    final scanner = LibraryScanner(
      db: db,
      syncEngine: syncEngine,
      metadataService: metadataService,
    );
    if (seedDemoIfEmpty) {
      scanner.seedSampleLibrary();
    }

    final desktopIntegration = DesktopIntegration(
      enabled: enableDesktopIntegration && DesktopIntegration.isDesktopPlatform,
    );

    return SadaAppServices(
      db: db,
      vault: vault,
      metadataService: metadataService,
      syncEngine: syncEngine,
      cacheManager: cacheManager,
      playbackController: playbackController,
      scanner: scanner,
      tasteEngine: tasteEngine,
      smartPlaylistEngine: smartPlaylistEngine,
      duplicateFinder: const DuplicateFinder(),
      converterService: AudioConverterService(),
      desktopIntegration: desktopIntegration,
      dataDir: dataDir,
    );
  }

  static Future<SyncBackend?> buildBackendFromVault({
    required SyncBackendType type,
    required SadaDatabase db,
    required SecureVault vault,
  }) async {
    switch (type) {
      case SyncBackendType.cloudflareR2:
        final raw = await vault.read('r2_config');
        if (raw == null) return null;
        final cfg = R2Config.fromJson(jsonDecode(raw) as Map<String, dynamic>);
        return cfg.isConfigured ? R2SyncBackend(config: cfg) : null;
      case SyncBackendType.googleDrive:
        final raw = await vault.read('gdrive_config');
        if (raw == null) return null;
        final cfg = GoogleDriveConfig.fromJson(
          jsonDecode(raw) as Map<String, dynamic>,
        );
        return cfg.hasTokens
            ? GoogleDriveSyncBackend(
                config: cfg,
                onConfigUpdated: (updated) {
                  vault.write('gdrive_config', jsonEncode(updated.toJson()));
                },
              )
            : null;
      case SyncBackendType.localFolder:
        final folderPath = db.getSetting('local_sync_folder') ?? '';
        if (folderPath.isEmpty) return null;
        return LocalFolderSyncBackend(Directory(folderPath));
      case SyncBackendType.none:
        return null;
    }
  }
}

final sadaServicesProvider = Provider<SadaAppServices>((ref) {
  throw UnimplementedError('sadaServicesProvider must be overridden at root');
});

final _dbTickNotifierProvider =
    NotifierProvider<_DbTickNotifier, int>(_DbTickNotifier.new);

class _DbTickNotifier extends Notifier<int> {
  @override
  int build() {
    final db = ref.watch(sadaServicesProvider).db;
    final sub = db.tableChanges.listen((_) => state = state + 1);
    ref.onDispose(sub.cancel);
    return 0;
  }
}

/// Increments synchronously whenever the database notifies of table changes.
final dbTickProvider = Provider<AsyncValue<int>>(
  (ref) => AsyncData(ref.watch(_dbTickNotifierProvider)),
);

final allTracksProvider = Provider<List<Track>>((ref) {
  ref.watch(dbTickProvider);
  final db = ref.watch(sadaServicesProvider).db;
  return db.getAllTracks(includeDeleted: false, includeDisliked: true);
});

final playableTracksProvider = Provider<List<Track>>((ref) {
  final all = ref.watch(allTracksProvider);
  return all.where((t) => !t.isDisliked).toList();
});

final playlistsProvider = Provider<List<SadaPlaylist>>((ref) {
  ref.watch(dbTickProvider);
  final db = ref.watch(sadaServicesProvider).db;
  return [
    ...SmartPlaylistEngine.builtInSmartPlaylists(),
    ...db.getAllPlaylists(includeDeleted: false),
  ];
});

final _playbackSnapshotProvider =
    NotifierProvider<_PlaybackSnapshotNotifier, PlaybackSnapshot>(
  _PlaybackSnapshotNotifier.new,
);

class _PlaybackSnapshotNotifier extends Notifier<PlaybackSnapshot> {
  @override
  PlaybackSnapshot build() {
    final ctrl = ref.watch(sadaServicesProvider).playbackController;
    final sub = ctrl.stream.listen((next) => state = next);
    ref.onDispose(sub.cancel);
    return ctrl.state;
  }
}

final playbackProvider = Provider<AsyncValue<PlaybackSnapshot>>(
  (ref) => AsyncData(ref.watch(_playbackSnapshotProvider)),
);

final _syncStatusSnapshotProvider =
    NotifierProvider<_SyncStatusSnapshotNotifier, SyncStatusSnapshot>(
  _SyncStatusSnapshotNotifier.new,
);

class _SyncStatusSnapshotNotifier extends Notifier<SyncStatusSnapshot> {
  @override
  SyncStatusSnapshot build() {
    final sync = ref.watch(sadaServicesProvider).syncEngine;
    final sub = sync.statusStream.listen((next) => state = next);
    ref.onDispose(sub.cancel);
    return sync.status;
  }
}

final syncStatusProvider = Provider<AsyncValue<SyncStatusSnapshot>>(
  (ref) => AsyncData(ref.watch(_syncStatusSnapshotProvider)),
);

final syncConflictsProvider = Provider<List<SyncConflict>>((ref) {
  ref.watch(dbTickProvider);
  return ref.watch(sadaServicesProvider).db.getSyncConflicts();
});

final navSectionProvider =
    NotifierProvider<NavSectionNotifier, AppNavSection>(NavSectionNotifier.new);

class NavSectionNotifier extends Notifier<AppNavSection> {
  @override
  AppNavSection build() => AppNavSection.home;
  void goTo(AppNavSection section) => state = section;
}

final miniPlayerProvider =
    NotifierProvider<MiniPlayerNotifier, bool>(MiniPlayerNotifier.new);

class MiniPlayerNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  Future<void> toggle() async {
    final next = !state;
    state = next;
    await ref.read(sadaServicesProvider).desktopIntegration.setMiniPlayerMode(next);
  }

  Future<void> setMini(bool value) async {
    if (state == value) return;
    state = value;
    await ref.read(sadaServicesProvider).desktopIntegration.setMiniPlayerMode(value);
  }
}

final themeChoiceProvider =
    NotifierProvider<ThemeChoiceNotifier, AppThemeChoice>(
  ThemeChoiceNotifier.new,
);

class ThemeChoiceNotifier extends Notifier<AppThemeChoice> {
  @override
  AppThemeChoice build() {
    final saved = ref.read(sadaServicesProvider).db.getSetting('theme_choice');
    return AppThemeChoice.values.firstWhere(
      (v) => v.name == saved,
      orElse: () => AppThemeChoice.obsidianDark,
    );
  }

  void setTheme(AppThemeChoice choice) {
    state = choice;
    ref.read(sadaServicesProvider).db.setSetting('theme_choice', choice.name);
  }
}

final localeProvider = NotifierProvider<LocaleNotifier, Locale>(
  LocaleNotifier.new,
);

class LocaleNotifier extends Notifier<Locale> {
  @override
  Locale build() {
    final saved = ref.read(sadaServicesProvider).db.getSetting('locale_code');
    return saved == 'ar' ? const Locale('ar') : const Locale('en');
  }

  void setLocale(Locale locale) {
    state = locale;
    ref.read(sadaServicesProvider).db.setSetting('locale_code', locale.languageCode);
  }

  void toggleArabicEnglish() => setLocale(
        state.languageCode == 'ar' ? const Locale('en') : const Locale('ar'),
      );
}

final visualizerModeProvider =
    NotifierProvider<VisualizerModeNotifier, VisualizerMode>(
  VisualizerModeNotifier.new,
);

class VisualizerModeNotifier extends Notifier<VisualizerMode> {
  @override
  VisualizerMode build() => VisualizerMode.auroraBars;
  void setMode(VisualizerMode m) => state = m;
}

final hotkeyBindingsProvider =
    NotifierProvider<HotkeyBindingsNotifier, List<HotkeyBinding>>(
  HotkeyBindingsNotifier.new,
);

class HotkeyBindingsNotifier extends Notifier<List<HotkeyBinding>> {
  @override
  List<HotkeyBinding> build() {
    final raw = ref.read(sadaServicesProvider).db.getSetting('hotkey_bindings');
    return HotkeyBinding.decodeList(raw);
  }

  Future<void> updateBinding(
    HotkeyBinding updated, {
    required void Function(HotkeyAction action) onHotkey,
  }) async {
    final next = [
      for (final b in state) b.action == updated.action ? updated : b,
    ];
    state = next;
    final services = ref.read(sadaServicesProvider);
    services.db.setSetting('hotkey_bindings', HotkeyBinding.encodeList(next));
    await services.desktopIntegration.registerHotkeys(next, onHotkey: onHotkey);
  }

  Future<void> resetDefaults({
    required void Function(HotkeyAction action) onHotkey,
  }) async {
    final next = HotkeyBinding.defaults();
    state = next;
    final services = ref.read(sadaServicesProvider);
    services.db.setSetting('hotkey_bindings', HotkeyBinding.encodeList(next));
    await services.desktopIntegration.registerHotkeys(next, onHotkey: onHotkey);
  }
}

final statsFilterProvider =
    NotifierProvider<StatsFilterNotifier, ({StatsTimeRange range, String? device})>(
  StatsFilterNotifier.new,
);

class StatsFilterNotifier
    extends Notifier<({StatsTimeRange range, String? device})> {
  @override
  ({StatsTimeRange range, String? device}) build() =>
      (range: StatsTimeRange.allTime, device: null);

  void setRange(StatsTimeRange range) => state = (range: range, device: state.device);
  void setDevice(String? device) => state = (range: state.range, device: device);
}

final statsSnapshotProvider = Provider<StatsSnapshot>((ref) {
  ref.watch(dbTickProvider);
  final filter = ref.watch(statsFilterProvider);
  final services = ref.watch(sadaServicesProvider);
  final allTracks = services.db.getAllTracks(includeDeleted: false, includeDisliked: true);
  final allEvents = services.db.getAllPlayEvents();
  return services.tasteEngine.computeStats(
    allTracks: allTracks,
    allEvents: allEvents,
    range: filter.range,
    deviceFilter: filter.device,
  );
});
