import 'dart:convert';

enum SadaGaplessMode { off, weak, strict }

enum SadaReplayGainMode { off, track, album }

enum VisualizerMode { auroraBars, radialPulse, oscilloscope }

enum ShuffleMode { standard, tasteWeighted, rediscoverOverplayed, discovery }

class EqBand {
  const EqBand({
    required this.frequencyHz,
    required this.label,
    this.gainDb = 0.0,
    this.qFactor = 1.41,
  });

  final double frequencyHz;
  final String label;
  final double gainDb;
  final double qFactor;

  EqBand copyWith({double? gainDb, double? qFactor}) => EqBand(
        frequencyHz: frequencyHz,
        label: label,
        gainDb: (gainDb ?? this.gainDb).clamp(-15.0, 15.0),
        qFactor: qFactor ?? this.qFactor,
      );

  Map<String, dynamic> toJson() => {
        'f': frequencyHz,
        'l': label,
        'g': gainDb,
        'q': qFactor,
      };

  factory EqBand.fromJson(Map<String, dynamic> json) => EqBand(
        frequencyHz: (json['f'] as num).toDouble(),
        label: json['l'] as String? ?? '${json['f']}',
        gainDb: (json['g'] as num?)?.toDouble() ?? 0.0,
        qFactor: (json['q'] as num?)?.toDouble() ?? 1.41,
      );
}

class DspPreset {
  const DspPreset({
    required this.id,
    required this.name,
    required this.nameAr,
    required this.gainsDb,
  });

  final String id;
  final String name;
  final String nameAr;
  final List<double> gainsDb;

  static const List<double> standardFrequencies = [
    31,
    62,
    125,
    250,
    500,
    1000,
    2000,
    4000,
    8000,
    16000,
  ];

  static const List<String> standardLabels = [
    '31',
    '62',
    '125',
    '250',
    '500',
    '1K',
    '2K',
    '4K',
    '8K',
    '16K',
  ];

  static List<EqBand> defaultBands([List<double>? gains]) {
    final g = gains ?? List<double>.filled(10, 0.0);
    return List.generate(
      10,
      (i) => EqBand(
        frequencyHz: standardFrequencies[i],
        label: standardLabels[i],
        gainDb: i < g.length ? g[i] : 0.0,
      ),
    );
  }

  static const List<DspPreset> builtIn = [
    DspPreset(
      id: 'flat',
      name: 'Flat Reference',
      nameAr: 'مرجعي مسطح',
      gainsDb: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
    ),
    DspPreset(
      id: 'audiophile_warm',
      name: 'Audiophile Warm',
      nameAr: 'دافئ احترافي',
      gainsDb: [2.5, 2.0, 1.2, 0.4, -0.3, 0.0, 0.8, 1.5, 2.0, 1.8],
    ),
    DspPreset(
      id: 'vocal_clarity',
      name: 'Vocal & Spoken Clarity',
      nameAr: 'وضوح الصوت والكلمات',
      gainsDb: [-2.0, -1.5, -0.5, 0.8, 2.2, 3.2, 3.5, 2.5, 1.0, 0.0],
    ),
    DspPreset(
      id: 'nasheed_acoustic',
      name: 'Acoustic & Oud Studio',
      nameAr: 'استوديو صوتي نقي',
      gainsDb: [1.5, 1.2, 0.8, 0.5, 1.0, 1.8, 2.4, 2.8, 2.2, 1.5],
    ),
    DspPreset(
      id: 'deep_bass',
      name: 'Sub-Bass Punch',
      nameAr: 'باس عميق',
      gainsDb: [5.5, 4.5, 3.0, 1.0, -0.5, 0.0, 0.5, 1.5, 2.0, 1.5],
    ),
    DspPreset(
      id: 'late_night',
      name: 'Late Night Comfort',
      nameAr: 'استماع ليلي هادئ',
      gainsDb: [2.0, 1.5, 0.5, 0.0, 1.0, 1.5, 1.0, -0.5, -1.5, -2.5],
    ),
    DspPreset(
      id: 'podcast_speech',
      name: 'Podcast / Lecture Boost',
      nameAr: 'بودكاست ومحاضرات',
      gainsDb: [-5.0, -3.0, -1.0, 1.5, 3.0, 4.0, 4.5, 3.0, 1.0, -1.0],
    ),
  ];
}

class DspSettings {
  const DspSettings({
    this.eqEnabled = true,
    this.presetId = 'flat',
    this.bands = const [
      EqBand(frequencyHz: 31, label: '31'),
      EqBand(frequencyHz: 62, label: '62'),
      EqBand(frequencyHz: 125, label: '125'),
      EqBand(frequencyHz: 250, label: '250'),
      EqBand(frequencyHz: 500, label: '500'),
      EqBand(frequencyHz: 1000, label: '1K'),
      EqBand(frequencyHz: 2000, label: '2K'),
      EqBand(frequencyHz: 4000, label: '4K'),
      EqBand(frequencyHz: 8000, label: '8K'),
      EqBand(frequencyHz: 16000, label: '16K'),
    ],
    this.preampDb = 0.0,
    this.crossfadeEnabled = true,
    this.crossfadeDurationMs = 3500,
    this.gaplessMode = SadaGaplessMode.weak,
    this.replayGainMode = SadaReplayGainMode.track,
    this.replayGainPreampDb = 0.0,
    this.replayGainFallbackDb = -2.0,
    this.preventClipping = true,
    this.loudnormEnabled = false,
    this.loudnormTargetLufs = -16.0,
    this.limiterEnabled = true,
    this.speed = 1.0,
    this.pitch = 1.0,
    this.pitchCorrection = true,
    this.crossfeedEnabled = false,
    this.crossfeedStrength = 0.25,
    this.silenceSkipperEnabled = false,
    this.silenceThresholdDb = -46.0,
    this.nightModeCompressorEnabled = false,
    this.stereoWidenerEnabled = false,
    this.stereoWidth = 0.35,
  });

  final bool eqEnabled;
  final String presetId;
  final List<EqBand> bands;
  final double preampDb;
  final bool crossfadeEnabled;
  final int crossfadeDurationMs;
  final SadaGaplessMode gaplessMode;
  final SadaReplayGainMode replayGainMode;
  final double replayGainPreampDb;
  final double replayGainFallbackDb;
  final bool preventClipping;
  final bool loudnormEnabled;
  final double loudnormTargetLufs;
  final bool limiterEnabled;
  final double speed;
  final double pitch;
  final bool pitchCorrection;
  final bool crossfeedEnabled;
  final double crossfeedStrength;
  final bool silenceSkipperEnabled;
  final double silenceThresholdDb;
  final bool nightModeCompressorEnabled;
  final bool stereoWidenerEnabled;
  final double stereoWidth;

  DspSettings copyWith({
    bool? eqEnabled,
    String? presetId,
    List<EqBand>? bands,
    double? preampDb,
    bool? crossfadeEnabled,
    int? crossfadeDurationMs,
    SadaGaplessMode? gaplessMode,
    SadaReplayGainMode? replayGainMode,
    double? replayGainPreampDb,
    double? replayGainFallbackDb,
    bool? preventClipping,
    bool? loudnormEnabled,
    double? loudnormTargetLufs,
    bool? limiterEnabled,
    double? speed,
    double? pitch,
    bool? pitchCorrection,
    bool? crossfeedEnabled,
    double? crossfeedStrength,
    bool? silenceSkipperEnabled,
    double? silenceThresholdDb,
    bool? nightModeCompressorEnabled,
    bool? stereoWidenerEnabled,
    double? stereoWidth,
  }) =>
      DspSettings(
        eqEnabled: eqEnabled ?? this.eqEnabled,
        presetId: presetId ?? this.presetId,
        bands: bands ?? this.bands,
        preampDb: (preampDb ?? this.preampDb).clamp(-12.0, 12.0),
        crossfadeEnabled: crossfadeEnabled ?? this.crossfadeEnabled,
        crossfadeDurationMs:
            (crossfadeDurationMs ?? this.crossfadeDurationMs).clamp(0, 12000),
        gaplessMode: gaplessMode ?? this.gaplessMode,
        replayGainMode: replayGainMode ?? this.replayGainMode,
        replayGainPreampDb:
            (replayGainPreampDb ?? this.replayGainPreampDb).clamp(-15.0, 15.0),
        replayGainFallbackDb: (replayGainFallbackDb ?? this.replayGainFallbackDb)
            .clamp(-15.0, 15.0),
        preventClipping: preventClipping ?? this.preventClipping,
        loudnormEnabled: loudnormEnabled ?? this.loudnormEnabled,
        loudnormTargetLufs:
            (loudnormTargetLufs ?? this.loudnormTargetLufs).clamp(-28.0, -8.0),
        limiterEnabled: limiterEnabled ?? this.limiterEnabled,
        speed: (speed ?? this.speed).clamp(0.5, 3.0),
        pitch: (pitch ?? this.pitch).clamp(0.5, 2.0),
        pitchCorrection: pitchCorrection ?? this.pitchCorrection,
        crossfeedEnabled: crossfeedEnabled ?? this.crossfeedEnabled,
        crossfeedStrength:
            (crossfeedStrength ?? this.crossfeedStrength).clamp(0.0, 1.0),
        silenceSkipperEnabled:
            silenceSkipperEnabled ?? this.silenceSkipperEnabled,
        silenceThresholdDb:
            (silenceThresholdDb ?? this.silenceThresholdDb).clamp(-65.0, -20.0),
        nightModeCompressorEnabled:
            nightModeCompressorEnabled ?? this.nightModeCompressorEnabled,
        stereoWidenerEnabled:
            stereoWidenerEnabled ?? this.stereoWidenerEnabled,
        stereoWidth: (stereoWidth ?? this.stereoWidth).clamp(0.0, 0.8),
      );

  Map<String, dynamic> toJson() => {
        'eqEnabled': eqEnabled,
        'presetId': presetId,
        'bands': bands.map((b) => b.toJson()).toList(),
        'preampDb': preampDb,
        'crossfadeEnabled': crossfadeEnabled,
        'crossfadeDurationMs': crossfadeDurationMs,
        'gaplessMode': gaplessMode.name,
        'replayGainMode': replayGainMode.name,
        'replayGainPreampDb': replayGainPreampDb,
        'replayGainFallbackDb': replayGainFallbackDb,
        'preventClipping': preventClipping,
        'loudnormEnabled': loudnormEnabled,
        'loudnormTargetLufs': loudnormTargetLufs,
        'limiterEnabled': limiterEnabled,
        'speed': speed,
        'pitch': pitch,
        'pitchCorrection': pitchCorrection,
        'crossfeedEnabled': crossfeedEnabled,
        'crossfeedStrength': crossfeedStrength,
        'silenceSkipperEnabled': silenceSkipperEnabled,
        'silenceThresholdDb': silenceThresholdDb,
        'nightModeCompressorEnabled': nightModeCompressorEnabled,
        'stereoWidenerEnabled': stereoWidenerEnabled,
        'stereoWidth': stereoWidth,
      };

  factory DspSettings.fromJson(Map<String, dynamic> json) {
    final rawBands = json['bands'] as List<dynamic>?;
    final parsedBands = rawBands != null && rawBands.length == 10
        ? rawBands
            .whereType<Map<String, dynamic>>()
            .map(EqBand.fromJson)
            .toList()
        : DspPreset.defaultBands();

    return DspSettings(
      eqEnabled: json['eqEnabled'] as bool? ?? true,
      presetId: json['presetId'] as String? ?? 'flat',
      bands: parsedBands.length == 10 ? parsedBands : DspPreset.defaultBands(),
      preampDb: (json['preampDb'] as num?)?.toDouble() ?? 0.0,
      crossfadeEnabled: json['crossfadeEnabled'] as bool? ?? true,
      crossfadeDurationMs:
          (json['crossfadeDurationMs'] as num?)?.toInt() ?? 3500,
      gaplessMode: SadaGaplessMode.values.firstWhere(
        (m) => m.name == json['gaplessMode'],
        orElse: () => SadaGaplessMode.weak,
      ),
      replayGainMode: SadaReplayGainMode.values.firstWhere(
        (m) => m.name == json['replayGainMode'],
        orElse: () => SadaReplayGainMode.track,
      ),
      replayGainPreampDb:
          (json['replayGainPreampDb'] as num?)?.toDouble() ?? 0.0,
      replayGainFallbackDb:
          (json['replayGainFallbackDb'] as num?)?.toDouble() ?? -2.0,
      preventClipping: json['preventClipping'] as bool? ?? true,
      loudnormEnabled: json['loudnormEnabled'] as bool? ?? false,
      loudnormTargetLufs:
          (json['loudnormTargetLufs'] as num?)?.toDouble() ?? -16.0,
      limiterEnabled: json['limiterEnabled'] as bool? ?? true,
      speed: (json['speed'] as num?)?.toDouble() ?? 1.0,
      pitch: (json['pitch'] as num?)?.toDouble() ?? 1.0,
      pitchCorrection: json['pitchCorrection'] as bool? ?? true,
      crossfeedEnabled: json['crossfeedEnabled'] as bool? ?? false,
      crossfeedStrength:
          (json['crossfeedStrength'] as num?)?.toDouble() ?? 0.25,
      silenceSkipperEnabled: json['silenceSkipperEnabled'] as bool? ?? false,
      silenceThresholdDb:
          (json['silenceThresholdDb'] as num?)?.toDouble() ?? -46.0,
      nightModeCompressorEnabled:
          json['nightModeCompressorEnabled'] as bool? ?? false,
      stereoWidenerEnabled: json['stereoWidenerEnabled'] as bool? ?? false,
      stereoWidth: (json['stereoWidth'] as num?)?.toDouble() ?? 0.35,
    );
  }

  String encode() => jsonEncode(toJson());

  static DspSettings decode(String? raw) {
    if (raw == null || raw.isEmpty) return const DspSettings();
    try {
      return DspSettings.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return const DspSettings();
    }
  }
}
