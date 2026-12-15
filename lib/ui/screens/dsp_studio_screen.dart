import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/dsp_settings.dart';
import '../../state/providers.dart';
import '../theme/sada_theme.dart';
import '../widgets/audio_visualizer.dart';

class DspStudioScreen extends ConsumerWidget {
  const DspStudioScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = SadaStrings.of(context);
    final cs = Theme.of(context).colorScheme;
    final services = ref.watch(sadaServicesProvider);
    final snap = ref.watch(playbackProvider).asData?.value ??
        services.playbackController.state;
    final ctrl = services.playbackController;
    final dsp = snap.dsp;
    final visMode = ref.watch(visualizerModeProvider);

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    s.t('Audiophile DSP & Mastering Studio',
                        'استوديو المعالجة الصوتية المتقدم'),
                    style: Theme.of(context)
                        .textTheme
                        .titleLarge
                        ?.copyWith(fontWeight: FontWeight.w800),
                  ),
                  Text(
                    s.t(
                      'mpv 0.42 + FFmpeg real-time filter graph · EBU R128 loudness & dual-deck crossfade',
                      'معالجة صوتية فورية عبر mpv و FFmpeg · موازنة جهارة الصوت EBU R128',
                    ),
                    style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            TextButton.icon(
              key: const ValueKey('dsp_reset_btn'),
              onPressed: () => ctrl.updateDsp(const DspSettings()),
              icon: const Icon(Icons.restart_alt_rounded),
              label: Text(s.t('Reset Flat', 'إعادة ضبط')),
            ),
          ],
        ),
        const SizedBox(height: 14),

        // Live Visualizer + LUFS Meter Card
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              children: [
                AudioVisualizer(
                  fftBands: snap.fftBands,
                  mode: visMode,
                  isPlaying: snap.isPlaying,
                  height: 130,
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    for (final m in VisualizerMode.values)
                      ChoiceChip(
                        label: Text(m.name),
                        selected: visMode == m,
                        onSelected: (_) =>
                            ref.read(visualizerModeProvider.notifier).setMode(m),
                      ),
                    Chip(
                      label: Text(
                        'M: ${snap.loudness.momentaryLufs.toStringAsFixed(1)} LUFS',
                        style: const TextStyle(
                            fontFeatures: [FontFeature.tabularFigures()], fontSize: 12),
                      ),
                    ),
                    Chip(
                      label: Text(
                        'I: ${snap.loudness.integratedLufs.toStringAsFixed(1)} LUFS · LRA ${snap.loudness.rangeLu.toStringAsFixed(1)}',
                        style: const TextStyle(
                            fontFeatures: [FontFeature.tabularFigures()], fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),

        // 10-Band Parametric Equalizer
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
                        s.t('10-Band Equalizer', 'معادل الصوت ذو 10 نطاقات'),
                        style: Theme.of(context)
                            .textTheme
                            .titleMedium
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                    ),
                    Switch(
                      key: const ValueKey('dsp_eq_switch'),
                      value: dsp.eqEnabled,
                      onChanged: (v) => ctrl.updateDsp(dsp.copyWith(eqEnabled: v)),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    for (final preset in DspPreset.builtIn)
                      ChoiceChip(
                        key: ValueKey('dsp_preset_${preset.id}'),
                        label: Text(s.isArabic ? preset.nameAr : preset.name),
                        selected: dsp.presetId == preset.id,
                        onSelected: (_) => ctrl.updateDsp(
                          dsp.copyWith(
                            presetId: preset.id,
                            bands: DspPreset.defaultBands(preset.gainsDb),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                SizedBox(
                  height: 76,
                  width: double.infinity,
                  child: CustomPaint(
                    painter: _EqCurvePainter(
                      gains: dsp.bands.map((b) => b.gainDb).toList(),
                      accent: dsp.eqEnabled ? cs.primary : cs.onSurfaceVariant,
                      gridColor: cs.outline,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Text(
                      'Preamp ${dsp.preampDb >= 0 ? '+' : ''}${dsp.preampDb.toStringAsFixed(1)} dB',
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                    Expanded(
                      child: Slider(
                        min: -12,
                        max: 12,
                        value: dsp.preampDb.clamp(-12, 12),
                        onChanged: (v) => ctrl.updateDsp(dsp.copyWith(preampDb: v)),
                      ),
                    ),
                  ],
                ),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (var i = 0; i < dsp.bands.length; i++)
                        SizedBox(
                          width: 58,
                          child: Column(
                            children: [
                              Text(
                                '${dsp.bands[i].gainDb >= 0 ? '+' : ''}${dsp.bands[i].gainDb.toStringAsFixed(1)}',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: cs.primary,
                                  fontWeight: FontWeight.w700,
                                  fontFeatures: const [FontFeature.tabularFigures()],
                                ),
                              ),
                              SizedBox(
                                height: 150,
                                child: RotatedBox(
                                  quarterTurns: 3,
                                  child: Slider(
                                    min: -15,
                                    max: 15,
                                    value: dsp.bands[i].gainDb.clamp(-15, 15),
                                    onChanged: dsp.eqEnabled
                                        ? (v) => ctrl.updateDsp(
                                              dsp.copyWith(
                                                presetId: 'custom',
                                                bands: [
                                                  for (var j = 0;
                                                      j < dsp.bands.length;
                                                      j++)
                                                    j == i
                                                        ? dsp.bands[j]
                                                            .copyWith(gainDb: v)
                                                        : dsp.bands[j],
                                                ],
                                              ),
                                            )
                                        : null,
                                  ),
                                ),
                              ),
                              Text(
                                dsp.bands[i].label,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                            ],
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

        // Two-column or stacked cards for Mixing / ReplayGain / Psychoacoustic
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
                        s.t('Transitions, Gapless & Tempo',
                            'الانتقالات والفراغات والسرعة'),
                        style: Theme.of(context)
                            .textTheme
                            .titleSmall
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(s.t('Dual-Deck Crossfade', 'تداخل سلس بين المقاطع')),
                        subtitle: Text('${(dsp.crossfadeDurationMs / 1000).toStringAsFixed(1)}s'),
                        value: dsp.crossfadeEnabled,
                        onChanged: (v) =>
                            ctrl.updateDsp(dsp.copyWith(crossfadeEnabled: v)),
                      ),
                      Slider(
                        min: 0,
                        max: 12000,
                        divisions: 24,
                        value: dsp.crossfadeDurationMs.toDouble(),
                        onChanged: dsp.crossfadeEnabled
                            ? (v) => ctrl.updateDsp(
                                  dsp.copyWith(crossfadeDurationMs: v.round()),
                                )
                            : null,
                      ),
                      Row(
                        children: [
                          Text(s.t('Gapless Playback', 'تشغيل بلا فواصل')),
                          const Spacer(),
                          SegmentedButton<SadaGaplessMode>(
                            segments: const [
                              ButtonSegment(
                                  value: SadaGaplessMode.off, label: Text('Off')),
                              ButtonSegment(
                                  value: SadaGaplessMode.weak, label: Text('Weak')),
                              ButtonSegment(
                                  value: SadaGaplessMode.strict, label: Text('Strict')),
                            ],
                            selected: {dsp.gaplessMode},
                            onSelectionChanged: (sel) => ctrl.updateDsp(
                              dsp.copyWith(gaplessMode: sel.first),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Text('Playback Speed: ${dsp.speed.toStringAsFixed(2)}x'),
                      Slider(
                        min: 0.5,
                        max: 2.5,
                        divisions: 40,
                        value: dsp.speed.clamp(0.5, 2.5),
                        onChanged: (v) => ctrl.updateDsp(dsp.copyWith(speed: v)),
                      ),
                      Text('Pitch Shift: ${dsp.pitch.toStringAsFixed(2)}x'),
                      Slider(
                        min: 0.5,
                        max: 2.0,
                        divisions: 30,
                        value: dsp.pitch.clamp(0.5, 2.0),
                        onChanged: (v) => ctrl.updateDsp(dsp.copyWith(pitch: v)),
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
                        s.t('Loudness & Psychoacoustic DSP',
                            'الجهارة والمعالجة النفسية للصوت'),
                        style: Theme.of(context)
                            .textTheme
                            .titleSmall
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          const Text('ReplayGain'),
                          const Spacer(),
                          SegmentedButton<SadaReplayGainMode>(
                            segments: const [
                              ButtonSegment(
                                  value: SadaReplayGainMode.off, label: Text('Off')),
                              ButtonSegment(
                                  value: SadaReplayGainMode.track, label: Text('Track')),
                              ButtonSegment(
                                  value: SadaReplayGainMode.album, label: Text('Album')),
                            ],
                            selected: {dsp.replayGainMode},
                            onSelectionChanged: (sel) => ctrl.updateDsp(
                              dsp.copyWith(replayGainMode: sel.first),
                            ),
                          ),
                        ],
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(s.t('EBU R128 Volume Leveler (loudnorm)',
                            'موازن الجهارة القياسي EBU R128')),
                        subtitle: Text('${dsp.loudnormTargetLufs.toStringAsFixed(0)} LUFS'),
                        value: dsp.loudnormEnabled,
                        onChanged: (v) =>
                            ctrl.updateDsp(dsp.copyWith(loudnormEnabled: v)),
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(s.t('True-Peak Brickwall Limiter',
                            'محدد الذروة لمنع التشويش')),
                        value: dsp.limiterEnabled,
                        onChanged: (v) =>
                            ctrl.updateDsp(dsp.copyWith(limiterEnabled: v)),
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(s.t('BS2B Headphone Crossfeed',
                            'تقريب الصوت الطبيعي للسماعات')),
                        value: dsp.crossfeedEnabled,
                        onChanged: (v) =>
                            ctrl.updateDsp(dsp.copyWith(crossfeedEnabled: v)),
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(s.t('Dynamic Silence Skipper',
                            'تخطي لحظات الصمت تلقائياً')),
                        value: dsp.silenceSkipperEnabled,
                        onChanged: (v) =>
                            ctrl.updateDsp(dsp.copyWith(silenceSkipperEnabled: v)),
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(s.t('Night Listening Compressor',
                            'ضاغط الاستماع الليلي')),
                        value: dsp.nightModeCompressorEnabled,
                        onChanged: (v) => ctrl.updateDsp(
                          dsp.copyWith(nightModeCompressorEnabled: v),
                        ),
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(s.t('Acoustic Stereo Widener',
                            'توسيع المجال الستيريو')),
                        value: dsp.stereoWidenerEnabled,
                        onChanged: (v) =>
                            ctrl.updateDsp(dsp.copyWith(stereoWidenerEnabled: v)),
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

class _EqCurvePainter extends CustomPainter {
  _EqCurvePainter({
    required this.gains,
    required this.accent,
    required this.gridColor,
  });

  final List<double> gains;
  final Color accent;
  final Color gridColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0 || gains.isEmpty) return;
    final midY = size.height * 0.5;
    canvas.drawLine(
      Offset(0, midY),
      Offset(size.width, midY),
      Paint()
        ..color = gridColor
        ..strokeWidth = 1,
    );

    final path = Path();
    final fillPath = Path();
    for (var i = 0; i < gains.length; i++) {
      final x = (i / math.max(1, gains.length - 1)) * size.width;
      final norm = (-gains[i].clamp(-15.0, 15.0) / 15.0);
      final y = midY + norm * (size.height * 0.42);
      if (i == 0) {
        path.moveTo(x, y);
        fillPath.moveTo(x, midY);
        fillPath.lineTo(x, y);
      } else {
        final prevX = ((i - 1) / math.max(1, gains.length - 1)) * size.width;
        final prevNorm = (-gains[i - 1].clamp(-15.0, 15.0) / 15.0);
        final prevY = midY + prevNorm * (size.height * 0.42);
        final cx = (prevX + x) * 0.5;
        path.cubicTo(cx, prevY, cx, y, x, y);
        fillPath.cubicTo(cx, prevY, cx, y, x, y);
      }
      canvas.drawCircle(Offset(x, y), 3.5, Paint()..color = accent);
    }
    fillPath.lineTo(size.width, midY);
    fillPath.close();

    canvas.drawPath(
      fillPath,
      Paint()..color = accent.withValues(alpha: 0.14),
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = accent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4,
    );
  }

  @override
  bool shouldRepaint(covariant _EqCurvePainter oldDelegate) =>
      oldDelegate.gains != gains || oldDelegate.accent != accent;
}
