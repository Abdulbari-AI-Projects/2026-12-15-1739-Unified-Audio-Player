import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import '../models/dsp_settings.dart';
import '../models/track.dart';
import 'audio_engine_port.dart';
import 'waveform_service.dart';

/// Deterministic headless audio engine used in unit/widget tests and as an
/// instant playback simulation fallback when playing synthetic sample tracks.
class SimulatedAudioEngine implements AudioEnginePort {
  SimulatedAudioEngine({this.tickInterval = const Duration(milliseconds: 200)});

  final Duration tickInterval;

  final _posCtrl = StreamController<Duration>.broadcast();
  final _durCtrl = StreamController<Duration>.broadcast();
  final _playingCtrl = StreamController<bool>.broadcast();
  final _completedCtrl = StreamController<bool>.broadcast();
  final _fftCtrl = StreamController<List<double>>.broadcast();
  final _loudnessCtrl = StreamController<LoudnessReading>.broadcast();
  final _waveCtrl = StreamController<List<double>>.broadcast();
  final _devicesCtrl = StreamController<List<AudioOutputDeviceInfo>>.broadcast();
  final _cmdCtrl = StreamController<MediaCommandEvent>.broadcast();

  Timer? _timer;
  Duration _position = Duration.zero;
  Duration _duration = const Duration(minutes: 3);
  bool _playing = false;
  double _volume = 85.0;
  DspSettings _lastDsp = const DspSettings();
  Duration? _loopA;
  Duration? _loopB;
  int _phase = 0;
  bool _disposed = false;

  final List<String> openedTrackIds = [];
  final List<String> crossfadedTrackIds = [];
  DspSettings get lastAppliedDsp => _lastDsp;
  double get currentVolume => _volume;
  bool get isPlaying => _playing;
  Duration get currentPosition => _position;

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
    if (_disposed) return;
    _devicesCtrl.add(const [
      AudioOutputDeviceInfo(name: 'auto', description: 'System Default Audio'),
      AudioOutputDeviceInfo(name: 'dac_usb', description: 'Hi-Res USB DAC (Simulated)'),
    ]);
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
    openedTrackIds.add(track.id);
    _position = Duration.zero;
    _duration = track.durationMs > 0
        ? track.duration
        : const Duration(minutes: 3, seconds: 15);
    if (!_durCtrl.isClosed) _durCtrl.add(_duration);
    if (!_posCtrl.isClosed) _posCtrl.add(_position);
    if (!_completedCtrl.isClosed) _completedCtrl.add(false);
    final peaks = track.waveformPeaks.isNotEmpty
        ? track.waveformPeaks
        : WaveformService.generateDeterministicPeaks(track.id);
    if (!_waveCtrl.isClosed) _waveCtrl.add(peaks);
    if (autoPlay) {
      await play();
    } else {
      await pause();
    }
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
    crossfadedTrackIds.add(track.id);
    await openTrack(
      track,
      playableUri: playableUri,
      autoPlay: true,
      httpHeaders: httpHeaders,
      coverBytes: coverBytes,
      coverMime: coverMime,
    );
  }

  @override
  Future<void> play() async {
    if (_disposed) return;
    _playing = true;
    if (!_playingCtrl.isClosed) _playingCtrl.add(true);
    _timer?.cancel();
    _timer = Timer.periodic(tickInterval, (_) => _onTick());
  }

  void _onTick() {
    if (!_playing || _disposed) return;
    final stepMs = (tickInterval.inMilliseconds * _lastDsp.speed).round();
    _position += Duration(milliseconds: stepMs);

    if (_loopA != null && _loopB != null && _position >= _loopB!) {
      _position = _loopA!;
    }

    if (_position >= _duration) {
      _position = _duration;
      _playing = false;
      _timer?.cancel();
      if (!_posCtrl.isClosed) _posCtrl.add(_position);
      if (!_playingCtrl.isClosed) _playingCtrl.add(false);
      if (!_completedCtrl.isClosed) _completedCtrl.add(true);
      return;
    }

    _phase++;
    if (!_posCtrl.isClosed) _posCtrl.add(_position);
    if (!_fftCtrl.isClosed) {
      final bands = List<double>.generate(48, (i) {
        final bassBoost = i < 8 ? 0.25 : 0.0;
        final wave =
            0.38 + 0.32 * math.sin(_phase * 0.45 + i * 0.35) + bassBoost;
        return wave.clamp(0.04, 0.98);
      });
      _fftCtrl.add(bands);
    }
    if (!_loudnessCtrl.isClosed) {
      final mom = -16.5 + 2.5 * math.sin(_phase * 0.3);
      _loudnessCtrl.add(
        LoudnessReading(
          momentaryLufs: mom,
          shortTermLufs: -16.2,
          integratedLufs: -15.8,
          rangeLu: 5.4,
        ),
      );
    }
  }

  /// Helper for deterministic unit tests to advance simulated playback.
  void simulateAdvance(Duration delta) {
    _position += delta;
    if (_position >= _duration) {
      _position = _duration;
      _playing = false;
      _timer?.cancel();
      if (!_posCtrl.isClosed) _posCtrl.add(_position);
      if (!_playingCtrl.isClosed) _playingCtrl.add(false);
      if (!_completedCtrl.isClosed) _completedCtrl.add(true);
    } else {
      if (!_posCtrl.isClosed) _posCtrl.add(_position);
    }
  }

  void injectMediaCommand(MediaCommandEvent event) {
    if (!_cmdCtrl.isClosed) _cmdCtrl.add(event);
  }

  @override
  Future<void> pause() async {
    _playing = false;
    _timer?.cancel();
    if (!_playingCtrl.isClosed) _playingCtrl.add(false);
  }

  @override
  Future<void> stop() async {
    _playing = false;
    _timer?.cancel();
    _position = Duration.zero;
    if (!_playingCtrl.isClosed) _playingCtrl.add(false);
    if (!_posCtrl.isClosed) _posCtrl.add(Duration.zero);
  }

  @override
  Future<void> seek(Duration position) async {
    _position = position < Duration.zero
        ? Duration.zero
        : (position > _duration ? _duration : position);
    if (!_posCtrl.isClosed) _posCtrl.add(_position);
  }

  @override
  Future<void> setVolume(double volume0To100) async {
    _volume = volume0To100.clamp(0.0, 100.0);
  }

  @override
  Future<void> applyDsp(DspSettings dsp) async {
    _lastDsp = dsp;
  }

  @override
  Future<void> setAbLoop(Duration? a, Duration? b) async {
    _loopA = a;
    _loopB = b;
  }

  @override
  Future<void> setAudioDevice(String deviceName) async {}

  @override
  Future<void> setExclusiveMode(bool exclusive) async {}

  @override
  Future<void> updateMediaMetadata(
    Track track, {
    Uint8List? coverBytes,
    String coverMime = 'image/jpeg',
  }) async {}

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _timer?.cancel();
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
}
