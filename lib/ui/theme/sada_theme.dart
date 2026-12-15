import 'package:material_ui/material_ui.dart';

import '../../state/providers.dart';

abstract final class SadaPalette {
  // Obsidian Dark
  static const Color obsidianBg = Color(0xFF0A0D14);
  static const Color obsidianSurface = Color(0xFF121722);
  static const Color obsidianElevated = Color(0xFF1A2130);
  static const Color obsidianBorder = Color(0xFF263044);

  // Pure OLED
  static const Color oledBg = Color(0xFF000000);
  static const Color oledSurface = Color(0xFF0A0C12);
  static const Color oledElevated = Color(0xFF141925);
  static const Color oledBorder = Color(0xFF22293A);

  // Light Studio
  static const Color lightBg = Color(0xFFF3F6FC);
  static const Color lightSurface = Color(0xFFFFFFFF);
  static const Color lightElevated = Color(0xFFE9EFF9);
  static const Color lightBorder = Color(0xFFD3DDEC);

  // Semantic Accents
  static const Color emerald = Color(0xFF1ED7A2);
  static const Color goldFavorite = Color(0xFFF5B841); // 5★ Favorite
  static const Color cyanOverplayed = Color(0xFF38BDF8); // 4★ Loved · Overplayed
  static const Color violetDna = Color(0xFFA78BFA);
  static const Color crimsonDisliked = Color(0xFFF45866); // 1★ Disliked / Banned
  static const Color amberWarm = Color(0xFFF59E0B);
}

@immutable
class SadaStrings {
  const SadaStrings(this.isArabic);

  final bool isArabic;

  static SadaStrings of(BuildContext context) {
    final code = Localizations.maybeLocaleOf(context)?.languageCode ?? 'en';
    return SadaStrings(code == 'ar');
  }

  TextDirection get direction => isArabic ? TextDirection.rtl : TextDirection.ltr;

  String t(String en, String ar) => isArabic ? ar : en;

  String get appTitle => isArabic ? 'صدى' : 'Sada';
  String get appSubtitle => isArabic
      ? 'مشغل صوتي شخصي فائق الجودة'
      : 'Audiophile Personal Audio Platform';

  String navLabel(AppNavSection section) => switch (section) {
        AppNavSection.home => t('Home', 'الرئيسية'),
        AppNavSection.library => t('Library', 'المكتبة'),
        AppNavSection.playlists => t('Playlists', 'القوائم'),
        AppNavSection.search => t('Search', 'البحث'),
        AppNavSection.dspStudio => t('DSP Studio', 'استوديو الصوت'),
        AppNavSection.stats => t('Stats & DNA', 'الإحصائيات والذائقة'),
        AppNavSection.tools => t('Library Tools', 'أدوات المكتبة'),
        AppNavSection.sync => t('Cloud & Sync', 'المزامنة والسحابة'),
        AppNavSection.settings => t('Settings', 'الإعدادات'),
      };

  String get favorites5Label => t('5★ Favorite', '5★ مفضل');
  String get lovedOverplayed4Label =>
      t('4★ Loved · Overplayed', '4★ محبوب · مُشبَع');
  String get disliked1Label => t('1★ Dislike & Skip', '1★ استبعاد وتخطي');
  String get unratedLabel => t('Unrated', 'غير مُقيَّم');

  String get playAll => t('Play All', 'تشغيل الكل');
  String get smartShuffle => t('Taste Shuffle', 'خلط الذائقة');
  String get syncNow => t('Sync Now', 'مزامنة الآن');
  String get searchHint => t(
        'Search Arabic or English (tashkeel-insensitive), artist, album, lyrics...',
        'ابحث بالعربية أو الإنجليزية (بدون تشكيل)، الفنان، الألبوم، الكلمات...',
      );
  String get offlineReady => t('Offline Ready', 'متاح دون إنترنت');
  String get streamingOnly => t('Cloud Stream', 'سحابي فقط');
  String get nothingPlaying => t('Nothing Playing', 'لا يوجد تشغيل حالي');
  String get queueTitle => t('Up Next Queue', 'قائمة التشغيل التالية');
  String get nowPlaying => t('Now Playing', 'قيد التشغيل الآن');
}

ThemeData buildSadaTheme(AppThemeChoice choice, {Color? dynamicAccent}) {
  final primary = dynamicAccent ?? SadaPalette.emerald;
  final isLight = choice == AppThemeChoice.lightStudio;
  final brightness = isLight ? Brightness.light : Brightness.dark;

  final bg = switch (choice) {
    AppThemeChoice.obsidianDark => SadaPalette.obsidianBg,
    AppThemeChoice.pureOled => SadaPalette.oledBg,
    AppThemeChoice.lightStudio => SadaPalette.lightBg,
  };
  final surface = switch (choice) {
    AppThemeChoice.obsidianDark => SadaPalette.obsidianSurface,
    AppThemeChoice.pureOled => SadaPalette.oledSurface,
    AppThemeChoice.lightStudio => SadaPalette.lightSurface,
  };
  final elevated = switch (choice) {
    AppThemeChoice.obsidianDark => SadaPalette.obsidianElevated,
    AppThemeChoice.pureOled => SadaPalette.oledElevated,
    AppThemeChoice.lightStudio => SadaPalette.lightElevated,
  };
  final borderColor = switch (choice) {
    AppThemeChoice.obsidianDark => SadaPalette.obsidianBorder,
    AppThemeChoice.pureOled => SadaPalette.oledBorder,
    AppThemeChoice.lightStudio => SadaPalette.lightBorder,
  };

  final colorScheme = ColorScheme(
    brightness: brightness,
    primary: primary,
    onPrimary: isLight ? Colors.white : const Color(0xFF031912),
    secondary: SadaPalette.cyanOverplayed,
    onSecondary: const Color(0xFF041A26),
    tertiary: SadaPalette.goldFavorite,
    onTertiary: const Color(0xFF211600),
    error: SadaPalette.crimsonDisliked,
    onError: Colors.white,
    surface: surface,
    onSurface: isLight ? const Color(0xFF111827) : const Color(0xFFF3F6FC),
    surfaceContainerHighest: elevated,
    onSurfaceVariant:
        isLight ? const Color(0xFF4B5565) : const Color(0xFF94A3B8),
    outline: borderColor,
    outlineVariant: borderColor.withValues(alpha: 0.5),
  );

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: colorScheme,
    scaffoldBackgroundColor: bg,
    canvasColor: surface,
    dividerColor: borderColor,
    cardTheme: CardThemeData(
      color: surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: borderColor, width: 1),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: elevated,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: borderColor),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: borderColor),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: primary, width: 1.5),
      ),
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: primary,
      inactiveTrackColor: borderColor,
      thumbColor: primary,
      overlayColor: primary.withValues(alpha: 0.16),
      trackHeight: 4,
    ),
    chipTheme: ChipThemeData(
      backgroundColor: elevated,
      selectedColor: primary.withValues(alpha: 0.2),
      side: BorderSide(color: borderColor),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: elevated,
      contentTextStyle: TextStyle(color: colorScheme.onSurface),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
  );
}

Color dynamicAccentForTrack(String seed, {Color fallback = SadaPalette.emerald}) {
  if (seed.isEmpty) return fallback;
  var hash = 0;
  for (final code in seed.codeUnits) {
    hash = (hash * 31 + code) & 0x7fffffff;
  }
  const palette = <Color>[
    Color(0xFF1ED7A2),
    Color(0xFF38BDF8),
    Color(0xFF34D399),
    Color(0xFFA78BFA),
    Color(0xFFF5B841),
    Color(0xFF2DD4BF),
  ];
  return palette[hash % palette.length];
}

String formatDuration(Duration d) {
  final totalSeconds = d.inSeconds.clamp(0, 359999);
  final hours = totalSeconds ~/ 3600;
  final minutes = (totalSeconds % 3600) ~/ 60;
  final seconds = totalSeconds % 60;
  if (hours > 0) {
    return '$hours:${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
  }
  return '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
}

String formatBytes(int bytes) {
  if (bytes <= 0) return '0 B';
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}

String formatRelativeDays(int? timestampMs, {bool arabic = false}) {
  if (timestampMs == null || timestampMs <= 0) {
    return arabic ? 'لم يُشغَّل بعد' : 'Never played';
  }
  final diffMs = DateTime.now().millisecondsSinceEpoch - timestampMs;
  final mins = (diffMs / 60000).floor();
  if (mins < 2) return arabic ? 'الآن' : 'Just now';
  if (mins < 60) return arabic ? 'منذ $mins د' : '${mins}m ago';
  final hours = (mins / 60).floor();
  if (hours < 24) return arabic ? 'منذ $hours س' : '${hours}h ago';
  final days = (hours / 24).floor();
  return arabic ? 'منذ $days يوم' : '${days}d ago';
}
