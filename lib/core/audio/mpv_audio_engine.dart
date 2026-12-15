import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:mpv_audio_kit/mpv_audio_kit.dart' hide Track;

import '../models/dsp_settings.dart';
import '../models/track.dart';
import 'audio_engine_port.dart';

class MpvAudioEngine implements AudioEnginePort {
  MpvAudioEngine({this.enableMediaSession = true});

  final bool enableMediaSession;

  Player? _deckA;
  Player? _deckB;
  final List<StreamSubscription<dynamic>> _subs = [];
  Timer? _crossfadeTimer;
  double _masterVolume = 85.0;
  bool _initialized = false;
  bool _disposed = false;
  DspSettings _lastDsp = const DspSettings();
  Track? _currentTrack;
  String _currentPlayableUri = '';
  Uint8List? _currentCoverBytes;
  String _currentCoverMime = 'image/jpeg';

  final _posCtrl = StreamController<Duration>.broadcast();
  final _durCtrl = StreamController<Duration>.broadcast();
  final _playingCtrl = StreamController<bool>.broadcast();
  final _completedCtrl = StreamController<bool>.broadcast();
  final _fftCtrl = StreamController<List<double>>.broadcast();
  final _loudnessCtrl = StreamController<LoudnessReading>.broadcast();
  final _waveCtrl = StreamController<List<double>>.broadcast();
  final _devicesCtrl = StreamController<List<AudioOutputDeviceInfo>>.broadcast();
  final _cmdCtrl = StreamController<MediaCommandEvent>.broadcast();

  @override
  Stream<Duration> get positionStream => _posCtrl.stream;
  @override
  Stream<Duration> get durationStream => _durCtrl.stream;
  @override
  Stream<bool> get playingStream => _playingCtrl.stream;
  @override
  Stream<bool> get completedStream => _completedCtrl.stream;
  @override
  Stream<List<double>> get fftStream => _fftCtrl.stream;
  @override
  Stream<LoudnessReading> get loudnessStream => _loudnessCtrl.stream;
  @override
  Stream<List<double>> get waveformStream => _waveCtrl.stream;
  @override
  Stream<List<AudioOutputDeviceInfo>> get devicesStream => _devicesCtrl.stream;
  @override
  Stream<MediaCommandEvent> get mediaCommandStream => _cmdCtrl.stream;

  @override
  Future<void> initialize() async {
    if (_initialized || _disposed) return;
    MpvAudioKit.ensureInitialized();
    _deckA = Player(
      configuration: const PlayerConfiguration(
        autoPlay: false,
        initialVolume: 85.0,
        logLevel: LogLevel.warn,
        resumePlayback: false,
      ),
    );
    await _deckA!.initialized;
    _wireDeckA(_deckA!);
    if (enableMediaSession) {
      try {
        await _deckA!.setMediaSession(
          const MediaSession(
            appName: 'Sada',
            desktopEntry: 'com.abdulbari.sada',
            autoApplyPlaylistNavigation: false,
            actions: {
              MediaAction.play,
              MediaAction.pause,
              MediaAction.playPause,
              MediaAction.next,
              MediaAction.previous,
              MediaAction.seek,
              MediaAction.like,
            },
          ),
        );
      } catch (_) {
        // Headless Linux containers without D-Bus MPRIS may fail gracefully.
      }
    }
    await applyDsp(_lastDsp);
    _initialized = true;
  }

  void _wireDeckA(Player p) {
    _subs.addAll([
      p.stream.position.listen((d) {
        if (!_posCtrl.isClosed) _posCtrl.add(d);
      }),
      p.stream.duration.listen((d) {
        if (!_durCtrl.isClosed) _durCtrl.add(d);
      }),
      p.stream.playing.listen((v) {
        if (!_playingCtrl.isClosed) _playingCtrl.add(v);
      }),
      p.stream.completed.listen((v) {
        if (!_completedCtrl.isClosed) _completedCtrl.add(v);
      }),
      p.stream.fft.listen((frame) {
        if (!_fftCtrl.isClosed) {
          _fftCtrl.add(
            frame.bands.map((e) => e.toDouble().clamp(0.0, 1.0)).toList(),
          );
        }
      }),
      p.stream.loudnessMeter.listen((l) {
        if (!_loudnessCtrl.isClosed) {
          _loudnessCtrl.add(
            LoudnessReading(
              momentaryLufs: (l.momentary ?? -70.0).clamp(-70.0, 0.0),
              shortTermLufs: (l.shortTerm ?? -70.0).clamp(-70.0, 0.0),
              integratedLufs: (l.integrated ?? -70.0).clamp(-70.0, 0.0),
              rangeLu: (l.range ?? 0.0).clamp(0.0, 40.0),
            ),
          );
        }
      }),
      p.stream.waveform.listen((wave) {
        if (wave != null && !_waveCtrl.isClosed && wave.bins > 0) {
          final peaks = _downsampleWaveform(wave, 96);
          _waveCtrl.add(peaks);
        }
      }),
      p.stream.audioDevices.listen((devs) {
        if (!_devicesCtrl.isClosed) {
          _devicesCtrl.add(
            devs
                .map(
                  (d) => AudioOutputDeviceInfo(
                    name: d.name,
                    description: d.description,
                  ),
                )
                .toList(),
          );
        }
      }),
      p.stream.mediaSessionCommands.listen((cmd) {
        if (_cmdCtrl.isClosed) return;
        switch (cmd) {
          case MediaSessionCommandPlay():
            _cmdCtrl.add(const MediaCommandEvent(MediaControlCommand.play));
          case MediaSessionCommandPause():
            _cmdCtrl.add(const MediaCommandEvent(MediaControlCommand.pause));
          case MediaSessionCommandPlayPause():
            _cmdCtrl
                .add(const MediaCommandEvent(MediaControlCommand.playPause));
          case MediaSessionCommandStop():
            _cmdCtrl.add(const MediaCommandEvent(MediaControlCommand.stop));
          case MediaSessionCommandNext():
            _cmdCtrl.add(const MediaCommandEvent(MediaControlCommand.next));
          case MediaSessionCommandPrevious():
            _cmdCtrl
                .add(const MediaCommandEvent(MediaControlCommand.previous));
          case MediaSessionCommandLike():
            _cmdCtrl.add(const MediaCommandEvent(MediaControlCommand.like));
          case MediaSessionCommandSeekTo(:final position):
            _cmdCtrl.add(
              MediaCommandEvent(
                MediaControlCommand.seekTo,
                position: position,
              ),
            );
          case MediaSessionCommandSeekBy(:final offset):
            _cmdCtrl.add(
              MediaCommandEvent(
                MediaControlCommand.seekBy,
                position: offset,
              ),
            );
          default:
            break;
        }
      }),
    ]);
  }

  List<double> _downsampleWaveform(WaveformData data, int targetBars) {
    final bins = data.bins;
    if (bins == 0) return const [];
    final step = math.max(1, bins ~/ targetBars);
    final out = <double>[];
    for (var i = 0; i < bins && out.length < targetBars; i += step) {
      var peak = 0.0;
      final end = math.min(bins, i + step);
      for (var j = i; j < end; j++) {
        final v = data.rms != null
            ? data.rms![j].abs()
            : math.max(data.min[j].abs(), data.max[j].abs());
        if (v > peak) peak = v;
      }
      out.add(peak.clamp(0.05, 1.0));
    }
    return out;
  }

  Media _buildMedia(
    Track track,
    String playableUri,
    Map<String, String>? httpHeaders,
  ) {
    return Media(
      playableUri,
      httpHeaders: httpHeaders,
      extras: {
        'title': track.title,
        'artist': track.displayArtist,
        'album': track.displayAlbum,
      },
    );
  }

  @override
  Future<void> openTrack(
    Track track, {
    required String playableUri,
    bool autoPlay = true,
    Map<String, String>? httpHeaders,
    Uint8List? coverBytes,
    String coverMime = 'image/jpeg',
  }) async {
    await initialize();
    _crossfadeTimer?.cancel();
    _currentTrack = track;
    _currentPlayableUri = playableUri;
    _currentCoverBytes = coverBytes;
    _currentCoverMime = coverMime;

    await _deckA!.setVolume(_masterVolume);
    await _deckA!.open(
      _buildMedia(track, playableUri, httpHeaders),
      play: autoPlay,
    );
    await updateMediaMetadata(
      track,
      coverBytes: coverBytes,
      coverMime: coverMime,
    );
  }

  @override
  Future<void> crossfadeTo(
    Track track, {
    required String playableUri,
    required int durationMs,
    Map<String, String>? httpHeaders,
    Uint8List? coverBytes,
    String coverMime = 'image/jpeg',
  }) async {
    await initialize();
    if (durationMs <= 100 ||
        _currentTrack == null ||
        _currentPlayableUri.isEmpty) {
      await openTrack(
        track,
        playableUri: playableUri,
        autoPlay: true,
        httpHeaders: httpHeaders,
        coverBytes: coverBytes,
        coverMime: coverMime,
      );
      return;
    }

    // Move outgoing track to Deck B (no MediaSession on Deck B!) at current position.
    _crossfadeTimer?.cancel();
    final outgoingPos = _deckA!.state.playback.position;
    _deckB ??= Player(
      configuration: const PlayerConfiguration(
        autoPlay: false,
        initialVolume: 85.0,
        logLevel: LogLevel.warn,
        resumePlayback: false,
      ),
    );
    await _deckB!.initialized;
    await _deckB!.setVolume(_masterVolume);
    await _deckB!.open(
      Media(_currentPlayableUri, start: outgoingPos),
      play: true,
    );

    // Start incoming track on Deck A (keeps single MediaSession) fading in from 0.
    _currentTrack = track;
    _currentPlayableUri = playableUri;
    _currentCoverBytes = coverBytes;
    _currentCoverMime = coverMime;
    await _deckA!.setVolume(0.0);
    await _deckA!.open(
      _buildMedia(track, playableUri, httpHeaders),
      play: true,
    );
    await updateMediaMetadata(
      track,
      coverBytes: coverBytes,
      coverMime: coverMime,
    );

    const steps = 20;
    final stepMs = math.max(25, durationMs ~/ steps);
    var tick = 0;
    _crossfadeTimer = Timer.periodic(Duration(milliseconds: stepMs), (timer) async {
      tick++;
      final progress = (tick / steps).clamp(0.0, 1.0);
      // Equal-power fade curve
      final inVol = _masterVolume * math.sin(progress * math.pi / 2);
      final outVol = _masterVolume * math.cos(progress * math.pi / 2);
      try {
        await _deckA?.setVolume(inVol);
        await _deckB?.setVolume(outVol);
      } catch (_) {}
      if (progress >= 1.0) {
        timer.cancel();
        try {
          await _deckB?.stop();
        } catch (_) {}
      }
    });
  }

  @override
  Future<void> play() async => _deckA?.play();

  @override
  Future<void> pause() async {
    _crossfadeTimer?.cancel();
    await _deckB?.pause();
    await _deckA?.pause();
  }

  @override
  Future<void> stop() async {
    _crossfadeTimer?.cancel();
    await _deckB?.stop();
    await _deckA?.stop();
  }

  @override
  Future<void> seek(Duration position) async {
    await _deckA?.seek(position);
  }

  @override
  Future<void> setVolume(double volume0To100) async {
    _masterVolume = volume0To100.clamp(0.0, 100.0);
    await _deckA?.setVolume(_masterVolume);
  }

  @override
  Future<void> applyDsp(DspSettings dsp) async {
    _lastDsp = dsp;
    final player = _deckA;
    if (player == null) return;

    await player.setVolumeGain(dsp.preampDb);
    await player.setRate(dsp.speed);
    await player.setPitch(dsp.pitch);
    await player.setPitchCorrection(dsp.pitchCorrection);
    await player.setGapless(
      switch (dsp.gaplessMode) {
        SadaGaplessMode.off => Gapless.no,
        SadaGaplessMode.weak => Gapless.weak,
        SadaGaplessMode.strict => Gapless.yes,
      },
    );
    await player.setReplayGain(
      ReplayGainSettings(
        mode: switch (dsp.replayGainMode) {
          SadaReplayGainMode.off => ReplayGain.no,
          SadaReplayGainMode.track => ReplayGain.track,
          SadaReplayGainMode.album => ReplayGain.album,
        },
        preamp: dsp.replayGainPreampDb,
        clip: !dsp.preventClipping,
        fallback: dsp.replayGainFallbackDb,
      ),
    );

    final fx = <AudioEffect>[];
    if (dsp.eqEnabled) {
      for (final band in dsp.bands) {
        if (band.gainDb.abs() >= 0.05) {
          fx.add(
            EqualizerEffect(
              frequency: band.frequencyHz,
              width: band.qFactor,
              widthType: EqualizerWidthType.q,
              gain: band.gainDb,
            ),
          );
        }
      }
    }
    if (dsp.loudnormEnabled) {
      fx.add(LoudnormEffect(i: dsp.loudnormTargetLufs, linear: false));
    }
    if (dsp.nightModeCompressorEnabled) {
      fx.add(
        const AcompressorEffect(
          threshold: 0.1,
          ratio: 4.5,
          attack: 12.0,
          release: 200.0,
          makeup: 1.8,
        ),
      );
    }
    if (dsp.crossfeedEnabled) {
      fx.add(CrossfeedEffect(strength: dsp.crossfeedStrength));
    }
    if (dsp.stereoWidenerEnabled) {
      fx.add(StereowidenEffect(crossfeed: dsp.stereoWidth));
    }
    if (dsp.silenceSkipperEnabled) {
      final thresholdRatio = math.pow(10.0, dsp.silenceThresholdDb / 20.0).toDouble();
      fx.add(
        SilenceremoveEffect(
          startPeriods: 1,
          startThreshold: thresholdRatio,
          stopPeriods: -1,
          stopDuration: const Duration(milliseconds: 350),
          stopThreshold: thresholdRatio,
        ),
      );
    }
    if (dsp.limiterEnabled) {
      fx.add(const AlimiterEffect(limit: 0.96, level: false));
    }
    // Keep EBU R128 loudness meter active for live metering.
    fx.add(const Ebur128Effect(metadata: true));

    await player.setAudioEffects(fx);
  }

  @override
  Future<void> setAbLoop(Duration? a, Duration? b) async {
    await _deckA?.setAbLoopA(a);
    await _deckA?.setAbLoopB(b);
  }

  @override
  Future<void> setAudioDevice(String deviceName) async {
    final player = _deckA;
    if (player == null) return;
    final match = player.state.output.audioDevices
        .where((d) => d.name == deviceName)
        .firstOrNull;
    if (match != null) {
      await player.setAudioDevice(match);
    }
  }

  @override
  Future<void> setExclusiveMode(bool exclusive) async {
    await _deckA?.setAudioExclusive(exclusive);
  }

  @override
  Future<void> updateMediaMetadata(
    Track track, {
    Uint8List? coverBytes,
    String coverMime = 'image/jpeg',
  }) async {
    if (!enableMediaSession || _deckA == null) return;
    final current = _deckA!.state.settings.mediaSession ?? const MediaSession();
    final bytes = coverBytes ?? _currentCoverBytes;
    final mime = coverBytes != null ? coverMime : _currentCoverMime;
    final artwork = (bytes != null && bytes.isNotEmpty)
        ? MediaSessionArtwork.custom(CoverArt(bytes: bytes, mimeType: mime))
        : MediaSessionArtwork.embedded;
    try {
      await _deckA!.setMediaSession(
        current.copyWith(
          title: track.title,
          artist: track.displayArtist,
          album: track.displayAlbum,
          duration: track.durationMs > 0 ? track.duration : null,
          isFavorite: track.rating == SadaRatings.favorite,
          artwork: artwork,
        ),
      );
    } catch (_) {}
  }

  /// Helper for real native Linux verification without needing sound card.
  Future<void> enableNullOutputUntimedForTest() async {
    await _deckA?.setAudioNullUntimed(true);
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _crossfadeTimer?.cancel();
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    await _deckB?.dispose();
    await _deckA?.dispose();
    await _posCtrl.close();
    await _durCtrl.close();
    await _playingCtrl.close();
    await _completedCtrl.close();
    await _fftCtrl.close();
    await _loudnessCtrl.close();
    await _waveCtrl.close();
    await _devicesCtrl.close();
    await _cmdCtrl.close();
  }

  static bool get isAudioHardwareSupported =>
      Platform.isAndroid ||
      Platform.isWindows ||
      Platform.isLinux ||
      Platform.isMacOS;
}
