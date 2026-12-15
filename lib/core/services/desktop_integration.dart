import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:hotkey_manager/legacy.dart' as hk;
import 'package:tray_manager/tray_manager.dart' as tm;
import 'package:window_manager/window_manager.dart' as wm;

import '../models/hotkey_config.dart';

/// Platform-guarded desktop native integration for Windows, Linux, and macOS:
/// - Global system hotkeys (`F8`, `F9`, `F10`, transport, mini-player)
/// - Window management (normal size vs compact 380x160 always-on-top Mini-Player)
/// - System Tray icon & menu controls
class DesktopIntegration {
  DesktopIntegration({this.enabled = true});

  final bool enabled;
  bool _initialized = false;
  tm.TrayIcon? _trayIcon;
  tm.Menu? _trayMenu;
  final Map<int, VoidCallback> _trayActions = {};
  Size _savedNormalSize = const Size(1280, 820);
  Offset? _savedNormalPos;

  static bool get isDesktopPlatform =>
      !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);

  Future<void> initialize({
    required List<HotkeyBinding> hotkeys,
    required void Function(HotkeyAction action) onHotkey,
    required VoidCallback onTogglePlayPause,
    required VoidCallback onNext,
    required VoidCallback onPrevious,
    required ValueChanged<int> onRateCurrent,
    required VoidCallback onToggleMiniPlayer,
    required VoidCallback onSyncNow,
    required VoidCallback onShowWindow,
    required VoidCallback onQuit,
  }) async {
    if (!enabled || !isDesktopPlatform || _initialized) return;
    _initialized = true;

    try {
      final win = wm.WindowManager.instance.getCurrent();
      if (win != null) {
        win.title = 'Sada — صدى';
        win.minimumSize = const Size(360, 150).toNative();
      }
    } catch (_) {}

    await registerHotkeys(hotkeys, onHotkey: onHotkey);
    await _initTray(
      onTogglePlayPause: onTogglePlayPause,
      onNext: onNext,
      onPrevious: onPrevious,
      onRateCurrent: onRateCurrent,
      onToggleMiniPlayer: onToggleMiniPlayer,
      onSyncNow: onSyncNow,
      onShowWindow: onShowWindow,
      onQuit: onQuit,
    );
  }

  Future<void> registerHotkeys(
    List<HotkeyBinding> bindings, {
    required void Function(HotkeyAction action) onHotkey,
  }) async {
    if (!enabled) return;
    try {
      await hk.hotKeyManager.unregisterAll();
    } catch (_) {}

    for (final b in bindings) {
      if (!b.enabled) continue;
      final scope = (b.global && isDesktopPlatform)
          ? hk.HotKeyScope.system
          : hk.HotKeyScope.inapp;
      final mods = b.modifiers
          .map(
            (m) => switch (m) {
              'control' => hk.HotKeyModifier.control,
              'alt' => hk.HotKeyModifier.alt,
              'shift' => hk.HotKeyModifier.shift,
              'meta' => hk.HotKeyModifier.meta,
              _ => null,
            },
          )
          .whereType<hk.HotKeyModifier>()
          .toList();
      final hotKey = hk.HotKey(
        identifier: 'sada_${b.action.name}',
        key: b.logicalKey,
        modifiers: mods.isEmpty ? null : mods,
        scope: scope,
      );
      try {
        await hk.hotKeyManager.register(
          hotKey,
          keyDownHandler: (_) => onHotkey(b.action),
        );
      } catch (_) {
        // Fallback to in-app hotkey if global OS shortcut is already reserved.
        if (scope == hk.HotKeyScope.system) {
          try {
            await hk.hotKeyManager.register(
              hk.HotKey(
                identifier: 'sada_inapp_${b.action.name}',
                key: b.logicalKey,
                modifiers: mods.isEmpty ? null : mods,
                scope: hk.HotKeyScope.inapp,
              ),
              keyDownHandler: (_) => onHotkey(b.action),
            );
          } catch (_) {}
        }
      }
    }
  }

  Future<void> _initTray({
    required VoidCallback onTogglePlayPause,
    required VoidCallback onNext,
    required VoidCallback onPrevious,
    required ValueChanged<int> onRateCurrent,
    required VoidCallback onToggleMiniPlayer,
    required VoidCallback onSyncNow,
    required VoidCallback onShowWindow,
    required VoidCallback onQuit,
  }) async {
    try {
      if (!tm.TrayManager.instance.isSupported()) return;
      final tray = tm.TrayIcon.createWithIdentifier('com.abdulbari.sada.tray');
      if (tray == null) return;
      _trayIcon = tray;
      tray.setTooltip('Sada Audio Player (صدى)');

      final menu = tm.Menu.create();
      if (menu != null) {
        _trayMenu = menu;
        void addAction(String label, VoidCallback cb) {
          final item =
              tm.MenuItem.createWithLabelAndType(label, tm.MenuItemType.normal);
          if (item != null) {
            _trayActions[item.id] = cb;
            menu.addItem(item);
          }
        }

        addAction('Show Sada', onShowWindow);
        addAction('Toggle Mini-Player', onToggleMiniPlayer);
        menu.addSeparator();
        addAction('Play / Pause', onTogglePlayPause);
        addAction('Next Track', onNext);
        addAction('Previous Track', onPrevious);
        menu.addSeparator();
        addAction('Rate 5★ Favorite (F10)', () => onRateCurrent(5));
        addAction('Rate 4★ Loved·Overplayed (F9)', () => onRateCurrent(4));
        addAction('Rate 1★ Dislike & Skip (F8)', () => onRateCurrent(1));
        menu.addSeparator();
        addAction('Sync Now', onSyncNow);
        addAction('Quit Sada', onQuit);

        menu.addListener((event) {
          if (event is tm.MenuItemClickedEvent) {
            _trayActions[event.itemId]?.call();
          }
        });
        tray.setContextMenu(menu);
      }

      tray.addListener((event) {
        if (event is tm.TrayIconClickedEvent ||
            event is tm.TrayIconDoubleClickedEvent) {
          onShowWindow();
        }
      });
      tray.setVisible(true);
    } catch (_) {}
  }

  Future<void> setMiniPlayerMode(bool mini) async {
    if (!enabled || !isDesktopPlatform) return;
    try {
      final win = wm.WindowManager.instance.getCurrent();
      if (win == null) return;
      if (mini) {
        _savedNormalSize = win.size.toSize();
        _savedNormalPos = win.position.toOffset();
        win.setSize(const Size(380, 160).toNative(), false);
        win.isAlwaysOnTop = true;
      } else {
        win.isAlwaysOnTop = false;
        final restoreSize = (_savedNormalSize.width >= 600 &&
                _savedNormalSize.height >= 480)
            ? _savedNormalSize
            : const Size(1280, 820);
        win.setSize(restoreSize.toNative(), false);
        if (_savedNormalPos != null) {
          win.position = _savedNormalPos!.toNative();
        } else {
          win.center();
        }
      }
      win.show();
      win.focus();
    } catch (_) {}
  }

  Future<void> showMainWindow() async {
    if (!enabled || !isDesktopPlatform) return;
    try {
      final win = wm.WindowManager.instance.getCurrent();
      win?.show();
      win?.focus();
    } catch (_) {}
  }

  Future<void> updateTrayTooltip(String text) async {
    if (!enabled || _trayIcon == null) return;
    try {
      _trayIcon!.setTooltip(text);
    } catch (_) {}
  }

  Future<void> dispose() async {
    if (!enabled) return;
    try {
      await hk.hotKeyManager.unregisterAll();
    } catch (_) {}
    try {
      _trayMenu?.dispose();
      _trayIcon?.dispose();
    } catch (_) {}
  }
}
