import 'dart:convert';
import 'package:flutter/services.dart';

enum HotkeyAction {
  rateDislikedSkip('F8', 'Rate 1★ & Skip', 'تقييم 1★ وتخطي'),
  rateLovedOverplayed('F9', 'Rate 4★ Loved·Overplayed', 'تقييم 4★ محبوب ومشبع'),
  rateFavorite('F10', 'Rate 5★ Favorite', 'تقييم 5★ مفضل'),
  playPause('Ctrl+Shift+P', 'Play / Pause', 'تشغيل / إيقاف مؤقت'),
  nextTrack('Ctrl+Shift+Right', 'Next Track', 'المقطع التالي'),
  previousTrack('Ctrl+Shift+Left', 'Previous Track', 'المقطع السابق'),
  toggleMiniPlayer('Ctrl+Shift+M', 'Toggle Mini-Player', 'تبديل المشغل المصغر'),
  openCommandPalette('Ctrl+K', 'Command Palette', 'لوحة الأوامر السريعة');

  const HotkeyAction(this.defaultAccelerator, this.labelEn, this.labelAr);

  final String defaultAccelerator;
  final String labelEn;
  final String labelAr;
}

class HotkeyBinding {
  const HotkeyBinding({
    required this.action,
    required this.keyId,
    this.modifiers = const [],
    this.global = true,
    this.enabled = true,
  });

  final HotkeyAction action;
  final int keyId;
  final List<String> modifiers; // 'control', 'alt', 'shift', 'meta'
  final bool global;
  final bool enabled;

  LogicalKeyboardKey get logicalKey =>
      LogicalKeyboardKey.findKeyByKeyId(keyId) ?? LogicalKeyboardKey.f8;

  String get displayLabel {
    final parts = <String>[
      for (final m in modifiers)
        switch (m) {
          'control' => 'Ctrl',
          'alt' => 'Alt',
          'shift' => 'Shift',
          'meta' => 'Win',
          _ => m,
        },
      logicalKey.keyLabel,
    ];
    return parts.join('+');
  }

  HotkeyBinding copyWith({
    int? keyId,
    List<String>? modifiers,
    bool? global,
    bool? enabled,
  }) =>
      HotkeyBinding(
        action: action,
        keyId: keyId ?? this.keyId,
        modifiers: modifiers ?? this.modifiers,
        global: global ?? this.global,
        enabled: enabled ?? this.enabled,
      );

  Map<String, dynamic> toJson() => {
        'action': action.name,
        'keyId': keyId,
        'modifiers': modifiers,
        'global': global,
        'enabled': enabled,
      };

  factory HotkeyBinding.fromJson(Map<String, dynamic> json) => HotkeyBinding(
        action: HotkeyAction.values.firstWhere(
          (a) => a.name == json['action'],
          orElse: () => HotkeyAction.rateDislikedSkip,
        ),
        keyId: (json['keyId'] as num?)?.toInt() ?? LogicalKeyboardKey.f8.keyId,
        modifiers: (json['modifiers'] as List<dynamic>?)
                ?.map((e) => e.toString())
                .toList() ??
            const [],
        global: json['global'] as bool? ?? true,
        enabled: json['enabled'] as bool? ?? true,
      );

  static List<HotkeyBinding> defaults() => [
        HotkeyBinding(
          action: HotkeyAction.rateDislikedSkip,
          keyId: LogicalKeyboardKey.f8.keyId,
          global: true,
        ),
        HotkeyBinding(
          action: HotkeyAction.rateLovedOverplayed,
          keyId: LogicalKeyboardKey.f9.keyId,
          global: true,
        ),
        HotkeyBinding(
          action: HotkeyAction.rateFavorite,
          keyId: LogicalKeyboardKey.f10.keyId,
          global: true,
        ),
        HotkeyBinding(
          action: HotkeyAction.playPause,
          keyId: LogicalKeyboardKey.keyP.keyId,
          modifiers: const ['control', 'shift'],
          global: true,
        ),
        HotkeyBinding(
          action: HotkeyAction.nextTrack,
          keyId: LogicalKeyboardKey.arrowRight.keyId,
          modifiers: const ['control', 'shift'],
          global: true,
        ),
        HotkeyBinding(
          action: HotkeyAction.previousTrack,
          keyId: LogicalKeyboardKey.arrowLeft.keyId,
          modifiers: const ['control', 'shift'],
          global: true,
        ),
        HotkeyBinding(
          action: HotkeyAction.toggleMiniPlayer,
          keyId: LogicalKeyboardKey.keyM.keyId,
          modifiers: const ['control', 'shift'],
          global: false,
        ),
        HotkeyBinding(
          action: HotkeyAction.openCommandPalette,
          keyId: LogicalKeyboardKey.keyK.keyId,
          modifiers: const ['control'],
          global: false,
        ),
      ];

  static String encodeList(List<HotkeyBinding> list) =>
      jsonEncode(list.map((e) => e.toJson()).toList());

  static List<HotkeyBinding> decodeList(String? raw) {
    if (raw == null || raw.isEmpty) return defaults();
    try {
      final decoded = jsonDecode(raw) as List<dynamic>;
      final parsed = decoded
          .whereType<Map<String, dynamic>>()
          .map(HotkeyBinding.fromJson)
          .toList();
      if (parsed.isEmpty) return defaults();
      // Merge any newly added default actions.
      final byAction = {for (final b in parsed) b.action: b};
      for (final d in defaults()) {
        byAction.putIfAbsent(d.action, () => d);
      }
      return HotkeyAction.values.map((a) => byAction[a]!).toList();
    } catch (_) {
      return defaults();
    }
  }
}
