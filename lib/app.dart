import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'core/models/hotkey_config.dart';
import 'core/models/track.dart';
import 'state/providers.dart';
import 'ui/shell/app_shell.dart';
import 'ui/shell/command_palette.dart';
import 'ui/theme/sada_theme.dart';

class SadaApp extends ConsumerStatefulWidget {
  const SadaApp({super.key});

  @override
  ConsumerState<SadaApp> createState() => _SadaAppState();
}

class _SadaAppState extends ConsumerState<SadaApp> {
  final GlobalKey<NavigatorState> _navKey = GlobalKey<NavigatorState>();
  bool _desktopInitDone = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_desktopInitDone) {
      _desktopInitDone = true;
      _initDesktopIntegration();
    }
  }

  Future<void> _initDesktopIntegration() async {
    final services = ref.read(sadaServicesProvider);
    final bindings = ref.read(hotkeyBindingsProvider);
    await services.desktopIntegration.initialize(
      hotkeys: bindings,
      onHotkey: _handleGlobalHotkey,
      onTogglePlayPause: () => services.playbackController.togglePlayPause(),
      onNext: () => services.playbackController.next(),
      onPrevious: () => services.playbackController.previous(),
      onRateCurrent: (r) {
        final t = services.playbackController.state.currentTrack;
        if (t != null) services.playbackController.rateTrack(t.id, r);
      },
      onToggleMiniPlayer: () => ref.read(miniPlayerProvider.notifier).toggle(),
      onSyncNow: () => services.syncEngine.syncNow(),
      onShowWindow: () => services.desktopIntegration.setMiniPlayerMode(false),
      onQuit: () async => services.dispose(),
    );
  }

  void _handleGlobalHotkey(HotkeyAction action) {
    final services = ref.read(sadaServicesProvider);
    final ctrl = services.playbackController;
    final t = ctrl.state.currentTrack;
    switch (action) {
      case HotkeyAction.rateDislikedSkip:
        if (t != null) ctrl.rateTrack(t.id, SadaRatings.disliked);
      case HotkeyAction.rateLovedOverplayed:
        if (t != null) ctrl.rateTrack(t.id, SadaRatings.lovedOverplayed);
      case HotkeyAction.rateFavorite:
        if (t != null) ctrl.rateTrack(t.id, SadaRatings.favorite);
      case HotkeyAction.playPause:
        ctrl.togglePlayPause();
      case HotkeyAction.nextTrack:
        ctrl.next();
      case HotkeyAction.previousTrack:
        ctrl.previous();
      case HotkeyAction.toggleMiniPlayer:
        ref.read(miniPlayerProvider.notifier).toggle();
      case HotkeyAction.openCommandPalette:
        final ctx = _navKey.currentContext;
        if (ctx != null) {
          showDialog<void>(
            context: ctx,
            builder: (_) => const CommandPaletteDialog(),
          );
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    final themeChoice = ref.watch(themeChoiceProvider);
    final locale = ref.watch(localeProvider);
    final snap = ref.watch(playbackProvider).asData?.value;
    final dynamicAccent = snap?.currentTrack != null
        ? dynamicAccentForTrack(snap!.currentTrack!.id)
        : null;

    return MaterialApp(
      navigatorKey: _navKey,
      debugShowCheckedModeBanner: false,
      title: locale.languageCode == 'ar' ? 'صدى — Sada Audio' : 'Sada — صدى',
      theme: buildSadaTheme(themeChoice, dynamicAccent: dynamicAccent),
      locale: locale,
      supportedLocales: const [Locale('en'), Locale('ar')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: const AppShell(),
    );
  }
}
