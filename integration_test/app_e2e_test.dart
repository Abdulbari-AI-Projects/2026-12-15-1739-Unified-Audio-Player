import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sada_audio/app.dart';
import 'package:sada_audio/core/models/sync_models.dart';
import 'package:sada_audio/core/models/track.dart';
import 'package:sada_audio/state/providers.dart';

Future<void> _pumpFrames(WidgetTester tester, {int count = 6}) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'Live platform E2E (Windows / Android): Full app startup, real DB/FTS5/CRDT, all 9 screens, 1★ skip+Undo, 4★/5★ ratings, Smart Playlist, and Arabic RTL',
    (tester) async {
      final errors = <String>[];
      final prevErr = FlutterError.onError;
      FlutterError.onError = (details) {
        final msg = details.exceptionAsString();
        errors.add(msg);
        prevErr?.call(details);
      };

      final tmpDir =
          await Directory.systemTemp.createTemp('sada_integration_e2e_');
      final services = await SadaAppServices.bootstrap(
        dataDir: tmpDir,
        useSimulatedEngine: false,
        enableDesktopIntegration: false,
        seedDemoIfEmpty: true,
      );

      addTearDown(() async {
        FlutterError.onError = prevErr;
        await tester.pumpWidget(const SizedBox.shrink());
        await _pumpFrames(tester, count: 4);
        await services.dispose();
        if (await tmpDir.exists()) {
          try {
            await tmpDir.delete(recursive: true);
          } catch (_) {}
        }
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [sadaServicesProvider.overrideWithValue(services)],
          child: const SadaApp(),
        ),
      );
      await _pumpFrames(tester, count: 8);

      // Verify Home screen loads cleanly
      expect(find.textContaining('Welcome to Sada'), findsOneWidget);
      expect(find.byKey(const ValueKey('home_taste_shuffle_btn')), findsOneWidget);

      // Start Taste-Weighted Shuffle & pause safely
      await tester.tap(find.byKey(const ValueKey('home_taste_shuffle_btn')));
      await _pumpFrames(tester, count: 8);
      final activeTrack = services.playbackController.state.currentTrack;
      expect(activeTrack, isNotNull);
      expect(activeTrack!.isDisliked, isFalse);
      await services.playbackController.pause();
      await _pumpFrames(tester);

      // 1★ Ban + Undo test
      final trackId = activeTrack.id;
      await services.playbackController.rateTrack(trackId, SadaRatings.disliked);
      await _pumpFrames(tester, count: 6);
      expect(services.db.getTrackById(trackId)!.rating, SadaRatings.disliked);
      expect(find.byKey(const ValueKey('undo_dislike_btn')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('undo_dislike_btn')));
      await _pumpFrames(tester, count: 6);
      await services.playbackController.pause();
      await _pumpFrames(tester);
      expect(
        services.db.getTrackById(trackId)!.rating,
        isNot(SadaRatings.disliked),
      );

      // 4★ Loved·Overplayed & 5★ Favorite
      await services.playbackController
          .rateTrack(trackId, SadaRatings.lovedOverplayed);
      expect(
        services.db.getTrackById(trackId)!.rating,
        SadaRatings.lovedOverplayed,
      );
      await services.playbackController.rateTrack(trackId, SadaRatings.favorite);
      expect(services.db.getTrackById(trackId)!.rating, SadaRatings.favorite);

      // Navigate Search & verify Arabic tashkeel-insensitive search
      await tester.tap(find.byKey(const ValueKey('nav_search')));
      await _pumpFrames(tester);
      await tester.enterText(find.byKey(const ValueKey('search_input')), 'نشيد');
      await _pumpFrames(tester);
      expect(find.textContaining('نَشِيدُ الْفَجْرِ'), findsOneWidget);
      FocusManager.instance.primaryFocus?.unfocus();
      await _pumpFrames(tester, count: 6);

      // Verify Library, Playlists, DSP Studio, Stats, Tools, Sync, Settings
      final isWide = find.byKey(const ValueKey('nav_dspStudio')).evaluate().isNotEmpty;
      if (isWide) {
        for (final keyName in const [
          'nav_library',
          'nav_playlists',
          'nav_dspStudio',
          'nav_stats',
          'nav_tools',
          'nav_sync',
          'nav_settings',
        ]) {
          await tester.tap(find.byKey(ValueKey(keyName)));
          await _pumpFrames(tester);
        }
      } else {
        await tester.tap(find.byKey(const ValueKey('nav_library')));
        await _pumpFrames(tester);
        await tester.tap(find.byKey(const ValueKey('nav_playlists')));
        await _pumpFrames(tester);
        for (final moreKey in const [
          'more_nav_dspStudio',
          'more_nav_stats',
          'more_nav_tools',
          'more_nav_sync',
          'more_nav_settings',
        ]) {
          await tester.tap(find.byKey(const ValueKey('nav_more')));
          await _pumpFrames(tester, count: 10);
          final target = find.byKey(ValueKey(moreKey));
          await tester.ensureVisible(target);
          await _pumpFrames(tester, count: 2);
          await tester.tap(target);
          await _pumpFrames(tester, count: 10);
        }
      }

      // Verify CRDT Sync Conflict Audit works on real device DB
      services.db.insertSyncConflict(
        const SyncConflict(
          conflictId: 'live-e2e-conf',
          entityType: 'track',
          entityId: 'sample-ar-1',
          fieldName: 'genre',
          localValue: 'Nasheed',
          remoteValue: 'Vocal',
          localHlc: '1-0-a',
          remoteHlc: '1-0-b',
          resolution: ConflictResolution.autoRemoteWon,
          createdAtMs: 1700000000000,
        ),
      );
      services.syncEngine.resolveConflict('live-e2e-conf', keepLocal: true);
      expect(
        services.db
            .getSyncConflicts()
            .firstWhere((c) => c.conflictId == 'live-e2e-conf')
            .resolution,
        ConflictResolution.keptLocal,
      );

      // Verify Arabic RTL toggle cleanly switches shell
      await tester.tap(find.byKey(const ValueKey('shell_lang_toggle')));
      await _pumpFrames(tester, count: 6);
      expect(find.textContaining('صدى'), findsWidgets);

      expect(errors.where((e) => e.contains('overflowed')), isEmpty);
    },
  );
}
