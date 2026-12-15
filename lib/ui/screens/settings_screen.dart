import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/hotkey_config.dart';
import '../../state/providers.dart';
import '../theme/sada_theme.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key, this.onHotkeyAction});

  final void Function(HotkeyAction action)? onHotkeyAction;

  Future<void> _recordHotkey(
    BuildContext context,
    WidgetRef ref,
    HotkeyBinding binding,
  ) async {
    final s = SadaStrings.of(context);
    var recordedKey = binding.logicalKey;
    final mods = Set<String>.from(binding.modifiers);

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) {
          return AlertDialog(
            title: Text(
              s.t('Rebind "${binding.action.labelEn}"',
                  'تغيير اختصار "${binding.action.labelAr}"'),
            ),
            content: Focus(
              autofocus: true,
              onKeyEvent: (_, event) {
                if (event is KeyDownEvent) {
                  final k = event.logicalKey;
                  if (k != LogicalKeyboardKey.controlLeft &&
                      k != LogicalKeyboardKey.controlRight &&
                      k != LogicalKeyboardKey.shiftLeft &&
                      k != LogicalKeyboardKey.shiftRight &&
                      k != LogicalKeyboardKey.altLeft &&
                      k != LogicalKeyboardKey.altRight &&
                      k != LogicalKeyboardKey.metaLeft &&
                      k != LogicalKeyboardKey.metaRight) {
                    setState(() {
                      recordedKey = k;
                      mods.clear();
                      if (HardwareKeyboard.instance.isControlPressed) {
                        mods.add('control');
                      }
                      if (HardwareKeyboard.instance.isAltPressed) {
                        mods.add('alt');
                      }
                      if (HardwareKeyboard.instance.isShiftPressed) {
                        mods.add('shift');
                      }
                    });
                    return KeyEventResult.handled;
                  }
                }
                return KeyEventResult.ignored;
              },
              child: Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(s.t('Press any key combination now...',
                        'اضغط أي مفتاح أو اختصار الآن...')),
                    const SizedBox(height: 12),
                    Chip(
                      label: Text(
                        binding
                            .copyWith(
                              keyId: recordedKey.keyId,
                              modifiers: mods.toList(),
                            )
                            .displayLabel,
                        style: const TextStyle(
                            fontSize: 16, fontWeight: FontWeight.w800),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: Text(s.t('Cancel', 'إلغاء')),
              ),
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: Text(s.t('Apply Shortcut', 'تطبيق الاختصار')),
              ),
            ],
          );
        },
      ),
    );

    if (confirmed == true) {
      await ref.read(hotkeyBindingsProvider.notifier).updateBinding(
            binding.copyWith(keyId: recordedKey.keyId, modifiers: mods.toList()),
            onHotkey: onHotkeyAction ?? (_) {},
          );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = SadaStrings.of(context);
    final cs = Theme.of(context).colorScheme;
    final services = ref.watch(sadaServicesProvider);
    final themeChoice = ref.watch(themeChoiceProvider);
    final locale = ref.watch(localeProvider);
    final hotkeys = ref.watch(hotkeyBindingsProvider);
    final cooldownDays = services.tasteEngine.overplayedCooldownDays;

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
      children: [
        Text(
          s.t('Preferences, Shortcuts & Philosophy',
              'التفضيلات والاختصارات وفلسفة التقييم'),
          style: Theme.of(context)
              .textTheme
              .titleLarge
              ?.copyWith(fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 16),

        // Appearance & Language
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  s.t('Theme & Bilingual RTL/LTR Interface',
                      'المظهر واللغة العربية / الإنجليزية'),
                  style: Theme.of(context)
                      .textTheme
                      .titleSmall
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    for (final c in AppThemeChoice.values)
                      ChoiceChip(
                        key: ValueKey('theme_${c.name}'),
                        label: Text(
                          switch (c) {
                            AppThemeChoice.obsidianDark =>
                              s.t('Obsidian Dark', 'أوبسيديان داكن'),
                            AppThemeChoice.pureOled =>
                              s.t('Pure OLED Black', 'أسود OLED'),
                            AppThemeChoice.lightStudio =>
                              s.t('Light Studio', 'استوديو فاتح'),
                          },
                        ),
                        selected: themeChoice == c,
                        onSelected: (_) =>
                            ref.read(themeChoiceProvider.notifier).setTheme(c),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.translate_rounded),
                  title: Text(s.t('Display Language & Direction',
                      'لغة الواجهة واتجاه العرض')),
                  subtitle: Text(locale.languageCode == 'ar'
                      ? 'العربية (من اليمين لليسار RTL)'
                      : 'English (Left-to-Right LTR)'),
                  trailing: FilledButton.tonal(
                    key: const ValueKey('settings_locale_toggle'),
                    onPressed: () =>
                        ref.read(localeProvider.notifier).toggleArabicEnglish(),
                    child: Text(locale.languageCode == 'ar'
                        ? 'Switch to English'
                        : 'التبديل للعربية'),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),

        // Rating Philosophy & Cooldown
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  s.t('Personal Rating & Taste Philosophy',
                      'فلسفة التقييم والذائقة الشخصية'),
                  style: Theme.of(context)
                      .textTheme
                      .titleSmall
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                _PhilosophyRow(
                  color: SadaPalette.goldFavorite,
                  title: '5★ Favorites',
                  desc: s.t(
                    'Highest shuffle weight (2.6x) + auto-pinned offline + +1.0 Taste DNA.',
                    'أولوية قصوى + تثبيت أوفلاين + تعزيز بصمة الذائقة (+1.0).',
                  ),
                ),
                _PhilosophyRow(
                  color: SadaPalette.cyanOverplayed,
                  title: '4★ Loved · Overplayed',
                  desc: s.t(
                    'ALWAYS a strong positive taste signal (+0.85), never disliked. Uses recency cooldown to rest fresh gems and bring them back in "Ready to Rediscover".',
                    'إشارة ذائقة إيجابية دائماً (+0.85) ولا تُعامل كمكروهة. تستخدم فترة استراحة مؤقتة ثم تعود في "جاهز للاستعادة".',
                  ),
                ),
                _PhilosophyRow(
                  color: SadaPalette.crimsonDisliked,
                  title: '1★ Disliked / Auto-Excluded',
                  desc: s.t(
                    'Skipped immediately, removed from active queue, excluded from normal playback/shuffle/smart playlists.',
                    'يتخطى فوراً، ويُزال من الطابور ويُستبعد من التشغيل العادي والخلط.',
                  ),
                ),
                const Divider(),
                Text(
                  s.t(
                    '4★ Loved·Overplayed Cooldown Window: $cooldownDays days',
                    'فترة راحة مقاطع 4★: $cooldownDays يوم',
                  ),
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                Slider(
                  min: 1,
                  max: 60,
                  divisions: 59,
                  value: cooldownDays.toDouble().clamp(1, 60),
                  onChanged: (v) =>
                      services.playbackController.updateCooldownDays(v.round()),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),

        // Global Desktop Hotkeys
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        s.t('Global Desktop & App Shortcuts',
                            'الاختصارات العالمية وداخل التطبيق'),
                        style: Theme.of(context)
                            .textTheme
                            .titleSmall
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                    ),
                    TextButton.icon(
                      key: const ValueKey('settings_hotkeys_reset'),
                      onPressed: () => ref
                          .read(hotkeyBindingsProvider.notifier)
                          .resetDefaults(onHotkey: onHotkeyAction ?? (_) {}),
                      icon: const Icon(Icons.restore_rounded, size: 16),
                      label: Text(s.t('Reset Defaults', 'استعادة الافتراضي')),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                for (final b in hotkeys)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(s.isArabic ? b.action.labelAr : b.action.labelEn),
                    subtitle: Text(
                      b.global
                          ? s.t('Global system hotkey on desktop',
                              'اختصار عالمي على النظام')
                          : s.t('Active inside app window', 'داخل نافذة التطبيق'),
                      style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant),
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ActionChip(
                          label: Text(
                            b.displayLabel,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          onPressed: () => _recordHotkey(context, ref, b),
                        ),
                        const SizedBox(width: 6),
                        Switch(
                          value: b.enabled,
                          onChanged: (v) => ref
                              .read(hotkeyBindingsProvider.notifier)
                              .updateBinding(
                                b.copyWith(enabled: v),
                                onHotkey: onHotkeyAction ?? (_) {},
                              ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),

        // Window & Sample Utilities
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: () => ref.read(miniPlayerProvider.notifier).toggle(),
                  icon: const Icon(Icons.picture_in_picture_alt_rounded, size: 18),
                  label: Text(s.t('Toggle Compact Mini-Player (380×160)',
                      'تبديل المشغل المصغر')),
                ),
                OutlinedButton.icon(
                  onPressed: () {
                    final added = services.scanner.seedSampleLibrary();
                    services.playbackController.showBanner(
                      added > 0
                          ? s.t('Added $added showcase tracks!', 'تمت إضافة $added مقطعاً!')
                          : s.t('Library already populated.', 'المكتبة تحتوي على مقاطع بالفعل.'),
                    );
                  },
                  icon: const Icon(Icons.library_music_outlined, size: 18),
                  label: Text(s.t('Seed Showcase Library', 'تحميل مكتبة العرض')),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _PhilosophyRow extends StatelessWidget {
  const _PhilosophyRow({
    required this.color,
    required this.title,
    required this.desc,
  });

  final Color color;
  final String title;
  final String desc;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 10,
            height: 10,
            margin: const EdgeInsets.only(top: 5),
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: TextStyle(fontWeight: FontWeight.w700, color: color)),
                Text(desc, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
