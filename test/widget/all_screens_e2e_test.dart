import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sada_audio/app.dart';
import 'package:sada_audio/core/models/sync_models.dart';
import 'package:sada_audio/core/models/track.dart';
import 'package:sada_audio/state/providers.dart';
import 'package:sada_audio/ui/screens/dsp_studio_screen.dart';
import 'package:sada_audio/ui/screens/settings_screen.dart';
import 'package:sada_audio/ui/screens/sync_screen.dart';

Future<void> _pumpUi(WidgetTester tester, {int count = 4}) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  Future<({SadaAppServices services, Directory tmpDir, List<String> errors})>
      bootApp(WidgetTester tester, Size windowSize) async {
    tester.view.physicalSize = windowSize;
    tester.view.devicePixelRatio = 1.0;

    final capturedErrors = <String>[];
    final prevOnError = FlutterError.onError;
    FlutterError.onError = (details) {
      final msg = details.exceptionAsString();
      capturedErrors.add(msg);
      prevOnError?.call(details);
    };

    final tmpDir = await tester.runAsync(
      () => Directory.systemTemp.createTemp('sada_e2e_widget_'),
    );
    final services = await tester.runAsync(
      () => SadaAppServices.bootstrap(
        dataDir: tmpDir!,
        useSimulatedEngine: true,
        enableDesktopIntegration: false,
        seedDemoIfEmpty: true,
      ),
    );

    addTearDown(() async {
      FlutterError.onError = prevOnError;
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      await tester.pumpWidget(const SizedBox.shrink());
      await _pumpUi(tester, count: 3);
      await tester.runAsync(() async {
        await services!.dispose();
        if (await tmpDir!.exists()) {
          await tmpDir.delete(recursive: true);
        }
      });
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [sadaServicesProvider.overrideWithValue(services!)],
        child: const SadaApp(),
      ),
    );
    await _pumpUi(tester, count: 6);
    return (services: services, tmpDir: tmpDir!, errors: capturedErrors);
  }

  testWidgets(
    'Desktop E2E (1440x900): All 9 screens, Taste Shuffle, 1★ skip+Undo, 4★/5★ rating, Smart Playlist, Tag Editor, Duplicate Merge, Conflict Audit, Command Palette',
    (tester) async {
      final env = await bootApp(tester, const Size(1440, 900));
      final services = env.services;

      // 1. Home screen renders with sample library stats & Ready to Rediscover
      expect(find.textContaining('Welcome to Sada'), findsOneWidget);
      expect(find.byKey(const ValueKey('home_taste_shuffle_btn')), findsOneWidget);

      // 2. Click Taste Shuffle & verify current track is playable (never 1★)
      await tester.tap(find.byKey(const ValueKey('home_taste_shuffle_btn')));
      await _pumpUi(tester, count: 6);
      final playingTrack = services.playbackController.state.currentTrack;
      expect(playingTrack, isNotNull);
      expect(playingTrack!.isDisliked, isFalse);

      // Pause so animations don't spin endlessly while opening dialogs
      await services.playbackController.pause();
      await _pumpUi(tester);

      // 3. Rate current track 1★ -> auto-skips, removes from queue, shows Undo toast -> Undo restores it
      final prevId = playingTrack.id;
      await tester.tap(find.byKey(ValueKey('rate_1_$prevId')).first);
      await _pumpUi(tester, count: 6);
      expect(services.db.getTrackById(prevId)!.rating, SadaRatings.disliked);
      expect(find.byKey(const ValueKey('undo_dislike_btn')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('undo_dislike_btn')));
      await _pumpUi(tester, count: 6);
      await services.playbackController.pause();
      await _pumpUi(tester);
      expect(
        services.db.getTrackById(prevId)!.rating,
        isNot(SadaRatings.disliked),
      );

      // 4. Rate active track 4★ Loved·Overplayed and 5★ Favorite from UI
      final curTrack = services.playbackController.state.currentTrack!;
      final activeId = curTrack.id;
      if (curTrack.rating == SadaRatings.lovedOverplayed) {
        await tester.tap(find.byKey(ValueKey('rate_5_$activeId')).first);
        await _pumpUi(tester);
        expect(services.db.getTrackById(activeId)!.rating, SadaRatings.favorite);
        await tester.tap(find.byKey(ValueKey('rate_4_$activeId')).first);
        await _pumpUi(tester);
        expect(
          services.db.getTrackById(activeId)!.rating,
          SadaRatings.lovedOverplayed,
        );
        await tester.tap(find.byKey(ValueKey('rate_5_$activeId')).first);
        await _pumpUi(tester);
        expect(services.db.getTrackById(activeId)!.rating, SadaRatings.favorite);
      } else {
        await tester.tap(find.byKey(ValueKey('rate_4_$activeId')).first);
        await _pumpUi(tester);
        expect(
          services.db.getTrackById(activeId)!.rating,
          SadaRatings.lovedOverplayed,
        );
        await tester.tap(find.byKey(ValueKey('rate_5_$activeId')).first);
        await _pumpUi(tester);
        expect(services.db.getTrackById(activeId)!.rating, SadaRatings.favorite);
      }

      // 5. Open Now Playing sheet -> switch Visualizer & Lyrics tabs, add Bookmark, close
      final bookmarkedTrackId =
          services.playbackController.state.currentTrack!.id;
      await tester.tap(find.byKey(const ValueKey('dock_now_playing_btn')));
      await _pumpUi(tester, count: 10);
      await tester.tap(find.text('Visualizer'));
      await _pumpUi(tester);
      await tester.tap(find.text('Lyrics'));
      await _pumpUi(tester);
      await tester.tap(find.text('Add Bookmark'));
      await _pumpUi(tester);
      expect(services.db.getTrackById(bookmarkedTrackId)!.bookmarks, isNotEmpty);
      await tester.tap(find.byIcon(Icons.keyboard_arrow_down_rounded));
      await _pumpUi(tester, count: 10);

      // 6. Open Queue drawer and close it cleanly
      await tester.tap(find.byKey(const ValueKey('shell_queue_btn')));
      await _pumpUi(tester, count: 10);
      expect(find.textContaining('Up Next Queue'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.close_rounded).first);
      await _pumpUi(tester, count: 10);

      // 7. Library Screen -> switch all 5 tabs + test 1★ Banned filter + open TagEditorDialog
      await tester.tap(find.byKey(const ValueKey('nav_library')));
      await _pumpUi(tester, count: 6);
      for (final tab in ['Albums', 'Artists', 'Genres', 'Folders', 'Tracks']) {
        await tester.tap(find.text(tab));
        await _pumpUi(tester, count: 10);
      }
      await tester.tap(find.byKey(const ValueKey('lib_filter_disliked1')));
      await _pumpUi(tester);
      expect(find.textContaining('Harsh Static Test Tone'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('lib_filter_allPlayable')));
      await _pumpUi(tester);

      // Edit top 5★ track via TagEditorDialog
      final firstMenu = find.byKey(ValueKey('track_menu_$activeId'));
      expect(firstMenu, findsWidgets);
      await tester.tap(firstMenu.first);
      await _pumpUi(tester, count: 10);
      await tester.tap(find.text('Edit Tags & Lyrics'));
      await _pumpUi(tester, count: 10);
      await tester.enterText(
        find.byKey(const ValueKey('tag_artist_field')),
        'Edited Audiophile Artist',
      );
      await tester.tap(find.byKey(const ValueKey('tag_save_btn')));
      await _pumpUi(tester, count: 10);
      expect(services.db.getTrackById(activeId)!.artist, 'Edited Audiophile Artist');

      // 8. Playlists Screen -> create a new Smart Playlist via builder
      await tester.tap(find.byKey(const ValueKey('nav_playlists')));
      await _pumpUi(tester);
      await tester.tap(find.byKey(const ValueKey('pl_new_smart_btn')));
      await _pumpUi(tester, count: 10);
      await tester.enterText(
        find.byKey(const ValueKey('smart_pl_name_field')),
        'Golden 4★ & 5★ Selection',
      );
      await tester.tap(find.byKey(const ValueKey('smart_pl_save_btn')));
      await _pumpUi(tester, count: 10);
      expect(find.text('Golden 4★ & 5★ Selection'), findsWidgets);

      // 9. Search Screen -> Arabic tashkeel-insensitive FTS5 search
      await tester.tap(find.byKey(const ValueKey('nav_search')));
      await _pumpUi(tester);
      await tester.enterText(find.byKey(const ValueKey('search_input')), 'نشيد');
      await _pumpUi(tester);
      expect(find.textContaining('نَشِيدُ الْفَجْرِ'), findsOneWidget);

      // 10. DSP Studio Screen -> toggle preset & EQ switch
      await tester.tap(find.byKey(const ValueKey('nav_dspStudio')));
      await _pumpUi(tester);
      await tester.tap(find.byKey(const ValueKey('dsp_preset_audiophile_warm')));
      await _pumpUi(tester);
      expect(
        services.playbackController.state.dsp.presetId,
        'audiophile_warm',
      );

      // 11. Stats & Taste DNA Screen
      await tester.tap(find.byKey(const ValueKey('nav_stats')));
      await _pumpUi(tester);
      expect(find.text('Personal Taste DNA'), findsOneWidget);
      expect(find.textContaining('Audiophile'), findsWidgets);

      // 12. Tools Screen -> inject a duplicate track and test DuplicateFinder & Merge
      services.syncEngine.upsertTrackLocal(
        Track(
          id: 'dupe-mp3-copy',
          contentHash: 'unique-dupe-mp3-hash',
          title: 'نَشِيدُ الْفَجْرِ الصَّافِي',
          artist: 'مشاري راشد العفاسي',
          codec: 'mp3',
          bitrate: 128,
          durationMs: 224000,
          addedAtMs: DateTime.now().millisecondsSinceEpoch,
          modifiedAtMs: DateTime.now().millisecondsSinceEpoch,
        ),
      );
      await tester.tap(find.byKey(const ValueKey('nav_tools')));
      await _pumpUi(tester);
      await tester.tap(find.byKey(const ValueKey('tools_find_dupes_btn')));
      await _pumpUi(tester);
      expect(find.textContaining('Merge & Keep Best'), findsWidgets);
      await tester.tap(find.text('Merge & Keep Best').first);
      await _pumpUi(tester, count: 5);
      expect(find.textContaining('Merged 1 duplicate'), findsOneWidget);

      // 13. Sync Screen -> inject conflict & test Keep Local button
      services.db.insertSyncConflict(
        const SyncConflict(
          conflictId: 'conf-e2e-1',
          entityType: 'track',
          entityId: 'sample-ar-1',
          fieldName: 'title',
          localValue: 'Local Title',
          remoteValue: 'Remote Title',
          localHlc: '100-0-dev1',
          remoteHlc: '100-0-dev2',
          resolution: ConflictResolution.autoRemoteWon,
          createdAtMs: 1700000000000,
        ),
      );
      await tester.tap(find.byKey(const ValueKey('nav_sync')));
      await _pumpUi(tester);
      await tester.drag(find.byType(SyncScreen), const Offset(0, -600));
      await _pumpUi(tester, count: 6);
      final keepLocalBtn =
          find.byKey(const ValueKey('conflict_keep_local_conf-e2e-1'));
      await tester.tap(keepLocalBtn);
      await _pumpUi(tester);
      expect(
        services.db
            .getSyncConflicts()
            .firstWhere((c) => c.conflictId == 'conf-e2e-1')
            .resolution,
        ConflictResolution.keptLocal,
      );

      // 14. Settings Screen -> theme switch & reset hotkeys
      await tester.tap(find.byKey(const ValueKey('nav_settings')));
      await _pumpUi(tester);
      await tester.tap(find.byKey(const ValueKey('theme_pureOled')));
      await _pumpUi(tester);
      await tester.drag(find.byType(SettingsScreen), const Offset(0, -400));
      await _pumpUi(tester, count: 6);
      await tester.tap(find.byKey(const ValueKey('settings_hotkeys_reset')));
      await _pumpUi(tester);

      // 15. Command Palette quick launch -> jump back Home
      await tester.tap(find.byKey(const ValueKey('open_palette_btn')));
      await _pumpUi(tester, count: 10);
      expect(find.byKey(const ValueKey('command_palette_dialog')), findsOneWidget);
      await tester.tap(find.text('Go to Home'));
      await _pumpUi(tester, count: 10);
      expect(find.textContaining('Welcome to Sada'), findsOneWidget);

      // Zero RenderFlex overflow errors across all 15 steps!
      expect(
        env.errors.where((e) => e.contains('overflowed')),
        isEmpty,
      );
    },
  );

  testWidgets(
    'Mobile E2E (390x844): Bottom navigation, More sheet, expandable mini-bar, zero overflow',
    (tester) async {
      final env = await bootApp(tester, const Size(390, 844));
      await tester.tap(find.byKey(const ValueKey('home_play_all_btn')));
      await _pumpUi(tester, count: 5);
      await env.services.playbackController.pause();
      await _pumpUi(tester);

      expect(find.byKey(const ValueKey('mobile_mini_bar')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('nav_search')));
      await _pumpUi(tester);
      await tester.tap(find.byKey(const ValueKey('nav_more')));
      await _pumpUi(tester, count: 10);
      await tester.tap(find.byKey(const ValueKey('more_nav_dspStudio')));
      await _pumpUi(tester, count: 10);
      expect(find.textContaining('Audiophile DSP'), findsOneWidget);
      await tester.drag(find.byType(DspStudioScreen), const Offset(0, -320));
      await _pumpUi(tester, count: 6);
      expect(find.textContaining('10-Band Equalizer'), findsOneWidget);

      // Tap mini-bar to expand Now Playing Sheet
      await tester.tap(find.byKey(const ValueKey('mobile_mini_bar')));
      await _pumpUi(tester, count: 10);
      expect(find.text('Now Playing'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.keyboard_arrow_down_rounded));
      await _pumpUi(tester, count: 10);

      expect(
        env.errors.where((e) => e.contains('overflowed')),
        isEmpty,
      );
    },
  );

  testWidgets(
    'Compact Mini-Player (380x160): Renders with controls, ratings, and Expand without overflow',
    (tester) async {
      final env = await bootApp(tester, const Size(1200, 800));
      await tester.tap(find.byKey(const ValueKey('home_play_all_btn')));
      await _pumpUi(tester, count: 4);
      await env.services.playbackController.pause();
      await _pumpUi(tester);

      await tester.tap(find.byKey(const ValueKey('shell_mini_btn')));
      await _pumpUi(tester);

      tester.view.physicalSize = const Size(380, 160);
      await _pumpUi(tester, count: 4);
      expect(find.byKey(const ValueKey('mini_player_view')), findsOneWidget);
      expect(find.byKey(const ValueKey('mini_play_pause_btn')), findsOneWidget);
      expect(find.byKey(const ValueKey('mini_expand_btn')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('mini_rate_4_btn')));
      await _pumpUi(tester);

      // Expand back cleanly
      tester.view.physicalSize = const Size(1200, 800);
      await tester.tap(find.byKey(const ValueKey('mini_expand_btn')));
      await _pumpUi(tester, count: 4);
      expect(find.byKey(const ValueKey('mini_player_view')), findsNothing);

      expect(
        env.errors.where((e) => e.contains('overflowed')),
        isEmpty,
      );
    },
  );

  testWidgets(
    'Arabic RTL Locale: Switches directionality cleanly with zero overflows across screens',
    (tester) async {
      final env = await bootApp(tester, const Size(1280, 800));
      await tester.tap(find.byKey(const ValueKey('shell_lang_toggle')));
      await _pumpUi(tester, count: 5);

      expect(find.textContaining('مرحباً بك في صدى'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('nav_stats')));
      await _pumpUi(tester, count: 6);
      expect(find.textContaining('بصمة الذائقة'), findsWidgets);

      await tester.tap(find.byKey(const ValueKey('nav_settings')));
      await _pumpUi(tester, count: 6);
      expect(find.textContaining('العربية'), findsWidgets);

      expect(
        env.errors.where((e) => e.contains('overflowed')),
        isEmpty,
      );
    },
  );
}
