import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sada_audio/core/audio/metadata_service.dart';
import 'package:sada_audio/core/audio/simulated_audio_engine.dart';
import 'package:sada_audio/core/database/sada_database.dart';
import 'package:sada_audio/core/models/dsp_settings.dart';
import 'package:sada_audio/core/models/track.dart';
import 'package:sada_audio/core/services/taste_engine.dart';
import 'package:sada_audio/core/sync/offline_cache_manager.dart';
import 'package:sada_audio/core/sync/sync_engine.dart';
import 'package:sada_audio/state/playback_controller.dart';

void main() {
  group('PlaybackController', () {
    late Directory tempDir;
    late SadaDatabase db;
    late SyncEngine sync;
    late SimulatedAudioEngine engine;
    late PlaybackController ctrl;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('sada_ctrl_test_');
      db = SadaDatabase.openInMemory();
      sync = SyncEngine(
        db: db,
        deviceId: 'test-pc',
        deviceName: 'Test PC',
        platformName: 'windows',
      );
      engine = SimulatedAudioEngine(tickInterval: const Duration(milliseconds: 50));
      ctrl = PlaybackController(
        db: db,
        syncEngine: sync,
        cacheManager: OfflineCacheManager(db: db, cacheDir: tempDir),
        metadataService: MetadataService(),
        engine: engine,
        tasteEngine: const TasteEngine(),
      );

      const now = 1700000000000;
      for (final t in const [
        Track(
          id: 't1',
          contentHash: 'h1',
          title: 'Track One',
          rating: SadaRatings.good,
          durationMs: 60000,
          sourceType: TrackSourceType.sample,
          addedAtMs: now,
          modifiedAtMs: now,
        ),
        Track(
          id: 't2',
          contentHash: 'h2',
          title: 'Track Two',
          rating: SadaRatings.unrated,
          durationMs: 60000,
          sourceType: TrackSourceType.sample,
          addedAtMs: now,
          modifiedAtMs: now,
        ),
        Track(
          id: 't3',
          contentHash: 'h3',
          title: 'Already Disliked',
          rating: SadaRatings.disliked,
          durationMs: 60000,
          sourceType: TrackSourceType.sample,
          addedAtMs: now,
          modifiedAtMs: now,
        ),
      ]) {
        sync.upsertTrackLocal(t);
      }
    });

    tearDown(() async {
      await ctrl.dispose();
      await engine.dispose();
      sync.dispose();
      db.close();
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    test('1★ rating removes from queue, skips immediately, and Undo restores it',
        () async {
      await ctrl.playTracks(db.getAllTracks(includeDisliked: true));
      // Track 3 (1★) is automatically excluded from queue!
      expect(ctrl.state.queue.map((t) => t.id), equals(['t1', 't2']));
      expect(ctrl.state.currentTrack?.id, equals('t1'));

      // Press F8 / rate 1★ while playing Track One
      await ctrl.rateTrack('t1', SadaRatings.disliked);
      expect(db.getTrackById('t1')!.rating, equals(SadaRatings.disliked));
      expect(ctrl.state.queue.map((t) => t.id), equals(['t2']));
      expect(ctrl.state.currentTrack?.id, equals('t2'));
      expect(ctrl.state.undoDislike, isNotNull);

      // Undo within 5s restores Track One
      await ctrl.undoLastDislike();
      expect(db.getTrackById('t1')!.rating, equals(SadaRatings.good));
      expect(ctrl.state.queue.map((t) => t.id), equals(['t1', 't2']));
      expect(ctrl.state.undoDislike, isNull);
    });

    test('records PlayEvent on completion, updates DSP & bookmarks', () async {
      await ctrl.playTracks(db.getAllTracks(), shuffle: false);
      ctrl.addBookmarkAtCurrentPosition(label: 'Hook');
      expect(db.getTrackById('t1')!.bookmarks.length, equals(1));

      await ctrl.updateDsp(
        const DspSettings().copyWith(
          speed: 1.25,
          crossfeedEnabled: true,
          nightModeCompressorEnabled: true,
        ),
      );
      expect(engine.lastAppliedDsp.speed, equals(1.25));
      expect(engine.lastAppliedDsp.crossfeedEnabled, isTrue);

      engine.simulateAdvance(const Duration(seconds: 60));
      await Future<void>.delayed(const Duration(milliseconds: 80));

      expect(db.getTrackById('t1')!.playCount, equals(1));
      expect(ctrl.state.currentTrack?.id, equals('t2'));
    });
  });
}
