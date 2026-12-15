import 'dart:async';
import 'dart:typed_data';

import '../models/dsp_settings.dart';
import '../models/track.dart';

enum MediaControlCommand {
  play,
  pause,
  playPause,
  stop,
  next,
  previous,
  like,
  seekTo,
  seekBy,
}

class MediaCommandEvent {
  const MediaCommandEvent(this.command, {this.position});

  final MediaControlCommand command;
  final Duration? position;
}

class AudioOutputDeviceInfo {
  const AudioOutputDeviceInfo({
    required this.name,
    required this.description,
  });

  final String name;
  final String description;
}

class LoudnessReading {
  const LoudnessReading({
    required this.momentaryLufs,
    required this.shortTermLufs,
    required this.integratedLufs,
    required this.rangeLu,
  });

  final double momentaryLufs;
  final double shortTermLufs;
  final double integratedLufs;
  final double rangeLu;

  static const LoudnessReading silent = LoudnessReading(
    momentaryLufs: -70.0,
    shortTermLufs: -70.0,
    integratedLufs: -70.0,
    rangeLu: 0.0,
  );
}

abstract interface class AudioEnginePort {
  Stream<Duration> get positionStream;
  Stream<Duration> get durationStream;
  Stream<bool> get playingStream;
  Stream<bool> get completedStream;
  Stream<List<double>> get fftStream;
  Stream<LoudnessReading> get loudnessStream;
  Stream<List<double>> get waveformStream;
  Stream<List<AudioOutputDeviceInfo>> get devicesStream;
  Stream<MediaCommandEvent> get mediaCommandStream;

  Future<void> initialize();

  Future<void> openTrack(
    Track track, {
    required String playableUri,
    bool autoPlay = true,
    Map<String, String>? httpHeaders,
    Uint8List? coverBytes,
    String coverMime = 'image/jpeg',
  });

  Future<void> crossfadeTo(
    Track track, {
    required String playableUri,
    required int durationMs,
    Map<String, String>? httpHeaders,
    Uint8List? coverBytes,
    String coverMime = 'image/jpeg',
  });

  Future<void> play();
  Future<void> pause();
  Future<void> stop();
  Future<void> seek(Duration position);
  Future<void> setVolume(double volume0To100);
  Future<void> applyDsp(DspSettings dsp);
  Future<void> setAbLoop(Duration? a, Duration? b);
  Future<void> setAudioDevice(String deviceName);
  Future<void> setExclusiveMode(bool exclusive);
  Future<void> updateMediaMetadata(
    Track track, {
    Uint8List? coverBytes,
    String coverMime = 'image/jpeg',
  });

  Future<void> dispose();
}
