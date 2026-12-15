import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/stats_models.dart';
import '../../core/models/track.dart';
import '../../state/providers.dart';
import '../theme/sada_theme.dart';

class StatsScreen extends ConsumerWidget {
  const StatsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = SadaStrings.of(context);
    final cs = Theme.of(context).colorScheme;
    final filter = ref.watch(statsFilterProvider);
    final stats = ref.watch(statsSnapshotProvider);

    final daily = stats.dailySeries.length > 14
        ? stats.dailySeries.sublist(stats.dailySeries.length - 14)
        : stats.dailySeries;
    final maxMinutes = daily.fold<double>(
      10.0,
      (prev, e) => math.max(prev, e.listenedMinutes),
    );

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.spaceBetween,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  s.t('Combined Listening Stats & Taste DNA',
                      'الإحصائيات الموحدة وبصمة الذائقة'),
                  style: Theme.of(context)
                      .textTheme
                      .titleLarge
                      ?.copyWith(fontWeight: FontWeight.w800),
                ),
                Text(
                  s.t(
                    'Merged across Windows, Android & desktop/mobile sync devices',
                    'مدمجة عبر جميع الأجهزة المتزامنة (ويندوز وأندرويد)',
                  ),
                  style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant),
                ),
              ],
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                DropdownButton<StatsTimeRange>(
                  value: filter.range,
                  items: [
                    DropdownMenuItem(
                      value: StatsTimeRange.allTime,
                      child: Text(s.t('All Time', 'كل الأوقات')),
                    ),
                    DropdownMenuItem(
                      value: StatsTimeRange.last90Days,
                      child: Text(s.t('Last 90 Days', 'آخر 90 يوم')),
                    ),
                    DropdownMenuItem(
                      value: StatsTimeRange.last30Days,
                      child: Text(s.t('Last 30 Days', 'آخر 30 يوم')),
                    ),
                    DropdownMenuItem(
                      value: StatsTimeRange.last7Days,
                      child: Text(s.t('Last 7 Days', 'آخر 7 أيام')),
                    ),
                  ],
                  onChanged: (v) {
                    if (v != null) {
                      ref.read(statsFilterProvider.notifier).setRange(v);
                    }
                  },
                ),
                DropdownButton<String?>(
                  value: filter.device,
                  items: [
                    DropdownMenuItem<String?>(
                      value: null,
                      child: Text(s.t('All Devices', 'كل الأجهزة')),
                    ),
                    for (final d in stats.deviceIds)
                      DropdownMenuItem<String?>(value: d, child: Text(d)),
                  ],
                  onChanged: (v) =>
                      ref.read(statsFilterProvider.notifier).setDevice(v),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 16),

        // KPI Grid
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            _StatKpi(
              label: s.t('Total Listening', 'إجمالي الاستماع'),
              value: '${stats.totalHours.toStringAsFixed(1)} h',
              color: SadaPalette.emerald,
            ),
            _StatKpi(
              label: s.t('Combined Plays', 'إجمالي مرات التشغيل'),
              value: '${stats.totalPlays}',
              color: SadaPalette.cyanOverplayed,
            ),
            _StatKpi(
              label: s.t('Listening Streak', 'سلسلة الأيام'),
              value: s.t('${stats.streakDays}d', '${stats.streakDays} يوم'),
              color: SadaPalette.goldFavorite,
            ),
            _StatKpi(
              label: s.t('5★ + 4★ Loved Gems', 'محبوب (5★ + 4★)'),
              value: '${stats.favoriteTracks + stats.lovedOverplayedTracks}',
              color: SadaPalette.violetDna,
            ),
            _StatKpi(
              label: s.t('Library / Offline', 'المكتبة / أوفلاين'),
              value:
                  '${formatBytes(stats.totalStorageBytes)} / ${formatBytes(stats.offlineCachedBytes)}',
              color: cs.primary,
            ),
          ],
        ),
        const SizedBox(height: 18),

        // Daily Listening BarChart
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  s.t('Daily Listening Timeline (Minutes)',
                      'النشاط اليومي (بالدقائق)'),
                  style: Theme.of(context)
                      .textTheme
                      .titleSmall
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  height: 190,
                  child: daily.isEmpty
                      ? Center(
                          child: Text(
                            s.t('Play tracks across devices to populate your timeline.',
                                'شغّل بعض المقاطع لعرض المخطط الزمني.'),
                            style: TextStyle(color: cs.onSurfaceVariant),
                          ),
                        )
                      : BarChart(
                          BarChartData(
                            maxY: maxMinutes * 1.2,
                            gridData: const FlGridData(show: false),
                            borderData: FlBorderData(show: false),
                            titlesData: FlTitlesData(
                              topTitles: const AxisTitles(
                                sideTitles: SideTitles(showTitles: false),
                              ),
                              rightTitles: const AxisTitles(
                                sideTitles: SideTitles(showTitles: false),
                              ),
                              leftTitles: AxisTitles(
                                sideTitles: SideTitles(
                                  showTitles: true,
                                  reservedSize: 34,
                                  getTitlesWidget: (v, _) => Text(
                                    '${v.round()}',
                                    style: TextStyle(
                                      fontSize: 10,
                                      color: cs.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                              ),
                              bottomTitles: AxisTitles(
                                sideTitles: SideTitles(
                                  showTitles: true,
                                  getTitlesWidget: (v, _) {
                                    final idx = v.round();
                                    if (idx < 0 || idx >= daily.length) {
                                      return const SizedBox.shrink();
                                    }
                                    final key = daily[idx].dayKey;
                                    final shortLabel = key.length >= 10
                                        ? key.substring(5)
                                        : key;
                                    return Padding(
                                      padding: const EdgeInsets.only(top: 4),
                                      child: Text(
                                        shortLabel,
                                        style: TextStyle(
                                          fontSize: 10,
                                          color: cs.onSurfaceVariant,
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              ),
                            ),
                            barGroups: [
                              for (var i = 0; i < daily.length; i++)
                                BarChartGroupData(
                                  x: i,
                                  barRods: [
                                    BarChartRodData(
                                      toY: daily[i].listenedMinutes,
                                      width: 14,
                                      borderRadius: BorderRadius.circular(4),
                                      color: cs.primary,
                                    ),
                                  ],
                                ),
                            ],
                          ),
                        ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),

        // Personal Taste DNA (Explicitly honoring 5★ & 4★ Loved·Overplayed)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.auto_awesome_rounded,
                        color: SadaPalette.cyanOverplayed, size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        s.t('Personal Taste DNA', 'بصمة الذائقة الشخصية'),
                        style: Theme.of(context)
                            .textTheme
                            .titleMedium
                            ?.copyWith(fontWeight: FontWeight.w800),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  s.t(
                    'Both 5★ Favorites (+1.0) and 4★ Loved·Overplayed (+0.85) amplify your Artist & Genre Taste DNA — 4★ tracks are never treated as disliked.',
                    'كل من 5★ مفضل (+1.0) و 4★ محبوب·مُشبَع (+0.85) يعززان بصمة ذائقتك — ولا تُعامل 4★ أبداً كمرفوضة.',
                  ),
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 24,
                  runSpacing: 16,
                  children: [
                    _AffinityColumn(
                      title: s.t('Top Artists by Affinity', 'أبرز الفنانين بالذائقة'),
                      items: stats.topArtists,
                      arabic: s.isArabic,
                    ),
                    _AffinityColumn(
                      title: s.t('Top Genres by Affinity', 'أبرز التصنيفات بالذائقة'),
                      items: stats.topGenres,
                      arabic: s.isArabic,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),

        // Rating & Codec Breakdown
        Wrap(
          spacing: 16,
          runSpacing: 16,
          children: [
            SizedBox(
              width: 440,
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        s.t('Rating Philosophy Breakdown', 'توزيع التقييمات'),
                        style: Theme.of(context)
                            .textTheme
                            .titleSmall
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 10),
                      for (final rating in const [5, 4, 3, 2, 0, 1])
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  SadaRatings.label(rating, arabic: s.isArabic),
                                  style: const TextStyle(fontSize: 12.5),
                                ),
                              ),
                              Text(
                                '${stats.ratingBreakdown[rating] ?? 0}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontFeatures: [FontFeature.tabularFigures()],
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            SizedBox(
              width: 440,
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        s.t('Audio Format & Storage Footprint',
                            'توزيع الصيغ والمساحة'),
                        style: Theme.of(context)
                            .textTheme
                            .titleSmall
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 10),
                      if (stats.codecBreakdown.isEmpty)
                        Text(
                          s.t('No audio format stats yet', 'لا توجد بيانات صيغ بعد'),
                          style: TextStyle(color: cs.onSurfaceVariant),
                        )
                      else
                        for (final c in stats.codecBreakdown)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Row(
                              children: [
                                Chip(
                                  label: Text(c.codec.toUpperCase(),
                                      style: const TextStyle(fontSize: 11)),
                                  visualDensity: VisualDensity.compact,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text('${c.count} tracks'),
                                ),
                                Text(
                                  formatBytes(c.totalBytes),
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                    fontFeatures: [FontFeature.tabularFigures()],
                                  ),
                                ),
                              ],
                            ),
                          ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _StatKpi extends StatelessWidget {
  const _StatKpi({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SizedBox(
      width: 215,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: color,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
              ),
              const SizedBox(height: 4),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AffinityColumn extends StatelessWidget {
  const _AffinityColumn({
    required this.title,
    required this.items,
    required this.arabic,
  });

  final String title;
  final List<AffinityItem> items;
  final bool arabic;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final topScore = items.isEmpty ? 1.0 : math.max(0.1, items.first.score);
    return SizedBox(
      width: 390,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          if (items.isEmpty)
            Text(
              arabic ? 'لا توجد إشارات ذائقة إيجابية بعد' : 'No affinity signals yet',
              style: TextStyle(color: cs.onSurfaceVariant),
            )
          else
            for (final item in items)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            item.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                        if (item.favoriteCount > 0)
                          Padding(
                            padding: const EdgeInsets.only(left: 6),
                            child: Text(
                              '5★:${item.favoriteCount}',
                              style: const TextStyle(
                                fontSize: 11,
                                color: SadaPalette.goldFavorite,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        if (item.lovedOverplayedCount > 0)
                          Padding(
                            padding: const EdgeInsets.only(left: 6),
                            child: Text(
                              '4★:${item.lovedOverplayedCount}',
                              style: const TextStyle(
                                fontSize: 11,
                                color: SadaPalette.cyanOverplayed,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: LinearProgressIndicator(
                        minHeight: 6,
                        value: (item.score / topScore).clamp(0.05, 1.0),
                        backgroundColor: cs.surfaceContainerHighest,
                        color: item.lovedOverplayedCount > item.favoriteCount
                            ? SadaPalette.cyanOverplayed
                            : SadaPalette.emerald,
                      ),
                    ),
                  ],
                ),
              ),
        ],
      ),
    );
  }
}
