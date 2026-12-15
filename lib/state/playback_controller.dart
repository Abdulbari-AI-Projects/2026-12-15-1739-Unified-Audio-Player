import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../core/audio/audio_engine_port.dart';
import '../core/audio/metadata_service.dart';
import '../core/database/sada_database.dart';
import '../core/models/dsp_settings.dart';
import '../core/models/track.dart';
import '../core/services/taste_engine.dart';
import '../core/sync/offline_cache_manager.dart';
import '../core/sync/sync_engine.dart';

enum RepeatMode { off, all, one }

class UndoDislikeInfo {
  const UndoDislikeInfo({
    required this.trackId,
    required this.trackTitle,
    required this.previousRating,
    required this.removedQueueIndex,
  });

  final String trackId;
  final String trackTitle;
  final int previousRating;
  final int removedQueueIndex;
}

class PlaybackSnapshot {
  const PlaybackSnapshot({
    this.queue = const [],
    this.currentIndex = -1,
    this.isPlaying = false,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.volume = 85.0,
    this.repeatMode = RepeatMode.all,
    this.shuffleMode = ShuffleMode.tasteWeighted,
    this.shuffleEnabled = false,
    this.dsp = const DspSettings(),
    this.fftBands = const [],
    this.loudness = LoudnessReading.silent,
    this.waveform = const [],
    this.devices = const [],
    this.abLoopA,
    this.abLoopB,
    this.sleepTimerRemaining,
    this.undoDislike,
    this.statusBanner,
  });

  final List<Track> queue;
  final int currentIndex;
  final bool isPlaying;
  final Duration position;
  final Duration duration;
  final double volume;
  final RepeatMode repeatMode;
  final ShuffleMode shuffleMode;
  final bool shuffleEnabled;
  final DspSettings dsp;
  final List<double> fftBands;
  final LoudnessReading loudness;
  final List<double> waveform;
  final List<AudioOutputDeviceInfo> devices;
  final Duration? abLoopA;
  final Duration? abLoopB;
  final Duration? sleepTimerRemaining;
  final UndoDislikeInfo? undoDislike;
  final String? statusBanner;

  Track? get currentTrack =>
      (currentIndex >= 0 && currentIndex < queue.length)
          ? queue[currentIndex]
          : null;

  PlaybackSnapshot copyWith({
    List<Track>? queue,
    int? currentIndex,
    bool? isPlaying,
    Duration? position,
    Duration? duration,
    double? volume,
    RepeatMode? repeatMode,
    ShuffleMode? shuffleMode,
    bool? shuffleEnabled,
    DspSettings? dsp,
    List<double>? fftBands,
    LoudnessReading? loudness,
    List<double>? waveform,
    List<AudioOutputDeviceInfo>? devices,
    Duration? abLoopA,
    bool clearAbLoopA = false,
    Duration? abLoopB,
    bool clearAbLoopB = false,
    Duration? sleepTimerRemaining,
    bool clearSleepTimer = false,
    UndoDislikeInfo? undoDislike,
    bool clearUndoDislike = false,
    String? statusBanner,
    bool clearStatusBanner = false,
  }) =>
      PlaybackSnapshot(
        queue: queue ?? this.queue,
        currentIndex: currentIndex ?? this.currentIndex,
        isPlaying: isPlaying ?? this.isPlaying,
        position: position ?? this.position,
        duration: duration ?? this.duration,
        volume: volume ?? this.volume,
        repeatMode: repeatMode ?? this.repeatMode,
        shuffleMode: shuffleMode ?? this.shuffleMode,
        shuffleEnabled: shuffleEnabled ?? this.shuffleEnabled,
        dsp: dsp ?? this.dsp,
        fftBands: fftBands ?? this.fftBands,
        loudness: loudness ?? this.loudness,
        waveform: waveform ?? this.waveform,
        devices: devices ?? this.devices,
        abLoopA: clearAbLoopA ? null : (abLoopA ?? this.abLoopA),
        abLoopB: clearAbLoopB ? null : (abLoopB ?? this.abLoopB),
        sleepTimerRemaining: clearSleepTimer
            ? null
            : (sleepTimerRemaining ?? this.sleepTimerRemaining),
        undoDislike:
            clearUndoDislike ? null : (undoDislike ?? this.undoDislike),
        statusBanner:
            clearStatusBanner ? null : (statusBanner ?? this.statusBanner),
      );
}

class PlaybackController {
  PlaybackController({
    required this.db,
    required this.syncEngine,
    required this.cacheManager,
    required this.metadataService,
    required this.engine,
    required this.tasteEngine,
    this.fallbackSampleEngine,
  }) {
    _loadPersistedSettings();
    _wireEngineStreams();
  }

  final SadaDatabase db;
  final SyncEngine syncEngine;
  final OfflineCacheManager cacheManager;
  final MetadataService metadataService;
  final AudioEnginePort engine;
  final AudioEnginePort? fallbackSampleEngine;
  TasteEngine tasteEngine;

  final _stateCtrl = StreamController<PlaybackSnapshot>.broadcast(sync: true);
  PlaybackSnapshot _state = const PlaybackSnapshot();
  PlaybackSnapshot get state => _state;
  Stream<PlaybackSnapshot> get stream => _stateCtrl.stream;

  final List<StreamSubscription<dynamic>> _subs = [];
  Timer? _undoTimer;
  Timer? _sleepTimer;
  Timer? _bannerTimer;
  bool _disposed = false;

  // Active listen tracking for PlayEvent scrobbling
  String? _activeListenTrackId;
  int _activeListenStartMs = 0;
  int _activeListenAccumulatedMs = 0;
  int _lastPositionMs = 0;
  bool _usingFallbackEngine = false;

  AudioEnginePort get _activeEngine =>
      (_usingFallbackEngine && fallbackSampleEngine != null)
          ? fallbackSampleEngine!
          : engine;

  void _emit(PlaybackSnapshot next) {
    _state = next;
    if (!_disposed && !_stateCtrl.isClosed) {
      _stateCtrl.add(next);
    }
  }

  void _loadPersistedSettings() {
    final rawDsp = db.getSetting('dsp_settings');
    final dsp = DspSettings.decode(rawDsp);
    final vol = double.tryParse(db.getSetting('volume') ?? '') ?? 85.0;
    final cooldownDays =
        int.tryParse(db.getSetting('overplayed_cooldown_days') ?? '') ?? 14;
    tasteEngine = TasteEngine(overplayedCooldownDays: cooldownDays);
    _state = _state.copyWith(dsp: dsp, volume: vol.clamp(0.0, 100.0));
  }

  void updateCooldownDays(int days) {
    final clamped = days.clamp(1, 90);
    db.setSetting('overplayed_cooldown_days', '$clamped');
    tasteEngine = TasteEngine(overplayedCooldownDays: clamped);
  }

  void _wireEngineStreams() {
    void attachTo(AudioEnginePort target, {required bool isFallback}) {
      _subs.addAll([
        target.positionStream.listen((pos) {
          if (_usingFallbackEngine != isFallback) return;
          if (_state.isPlaying) {
            final delta = pos.inMilliseconds - _lastPositionMs;
            if (delta > 0 && delta < 2500) {
              _activeListenAccumulatedMs += delta;
            }
          }
          _lastPositionMs = pos.inMilliseconds;
          _emit(_state.copyWith(position: pos));
        }),
        target.durationStream.listen((dur) {
          if (_usingFallbackEngine != isFallback) return;
          if (dur > Duration.zero) {
            _emit(_state.copyWith(duration: dur));
          }
        }),
        target.playingStream.listen((playing) {
          if (_usingFallbackEngine != isFallback) return;
          _emit(_state.copyWith(isPlaying: playing));
        }),
        target.completedStream.listen((done) {
          if (_usingFallbackEngine != isFallback) return;
          if (done) {
            _onTrackCompleted();
          }
        }),
        target.fftStream.listen((bands) {
          if (_usingFallbackEngine != isFallback) return;
          _emit(_state.copyWith(fftBands: bands));
        }),
        target.loudnessStream.listen((l) {
          if (_usingFallbackEngine != isFallback) return;
          _emit(_state.copyWith(loudness: l));
        }),
        target.waveformStream.listen((w) {
          if (_usingFallbackEngine != isFallback) return;
          if (w.isNotEmpty) _emit(_state.copyWith(waveform: w));
        }),
        target.devicesStream.listen((devs) {
          if (_usingFallbackEngine != isFallback) return;
          _emit(_state.copyWith(devices: devs));
        }),
        target.mediaCommandStream.listen((cmd) {
          switch (cmd.command) {
            case MediaControlCommand.play:
              play();
            case MediaControlCommand.pause:
              pause();
            case MediaControlCommand.playPause:
              togglePlayPause();
            case MediaControlCommand.stop:
              stop();
            case MediaControlCommand.next:
              next();
            case MediaControlCommand.previous:
              previous();
            case MediaControlCommand.like:
              final t = _state.currentTrack;
              if (t != null) {
                rateTrack(t.id, SadaRatings.favorite);
              }
            case MediaControlCommand.seekTo:
              if (cmd.position != null) seek(cmd.position!);
            case MediaControlCommand.seekBy:
              if (cmd.position != null) seek(_state.position + cmd.position!);
          }
        }),
      ]);
    }

    attachTo(engine, isFallback: false);
    if (fallbackSampleEngine != null) {
      attachTo(fallbackSampleEngine!, isFallback: true);
    }
  }

  Future<void> playTracks(
    List<Track> tracks, {
    int startIndex = 0,
    bool? shuffle,
    ShuffleMode? shuffleMode,
    bool autoPlay = true,
  }) async {
    final mode = shuffleMode ?? _state.shuffleMode;
    final useShuffle = shuffle ?? _state.shuffleEnabled;
    final playable = tasteEngine.filterPlayable(tracks);
    if (playable.isEmpty) {
      showBanner('No playable tracks (1★ Disliked tracks are excluded)');
      return;
    }

    List<Track> queue;
    int targetIdx;
    if (useShuffle) {
      queue = tasteEngine.buildQueue(playable, mode: mode);
      targetIdx = 0;
    } else {
      queue = playable;
      targetIdx = startIndex.clamp(0, queue.length - 1);
    }

    _emit(
      _state.copyWith(
        queue: queue,
        currentIndex: targetIdx,
        shuffleEnabled: useShuffle,
        shuffleMode: mode,
        clearAbLoopA: true,
        clearAbLoopB: true,
      ),
    );
    await _openIndex(targetIdx, autoPlay: autoPlay, useCrossfade: false);
  }

  Future<void> playQueueIndex(int index) async {
    if (index < 0 || index >= _state.queue.length) return;
    await _openIndex(index, autoPlay: true, useCrossfade: _state.dsp.crossfadeEnabled);
  }

  Future<void> _openIndex(
    int index, {
    required bool autoPlay,
    required bool useCrossfade,
  }) async {
    _flushActiveListen(completed: false);
    if (index < 0 || index >= _state.queue.length) return;
    final track = _state.queue[index];

    String? uri;
    if (track.sourceType == TrackSourceType.sample) {
      uri = 'sample://${track.id}';
      _usingFallbackEngine = fallbackSampleEngine != null;
    } else {
      _usingFallbackEngine = false;
      if (track.localPath.isNotEmpty && File(track.localPath).existsSync()) {
        uri = track.localPath;
      } else {
        uri = await cacheManager.ensureTrackCached(
          track,
          backend: syncEngine.backend,
        );
      }
      if (uri == null || uri.isEmpty) {
        if (track.sourceType == TrackSourceType.local) {
          // Allow simulated fallback if path doesn't exist in test mode
          uri = track.localPath;
        } else {
          showBanner('Track "${track.title}" unavailable offline');
          return;
        }
      }
    }

    Uint8List? artBytes;
    final artFile = metadataService.resolveArtworkFile(track.artHash);
    if (artFile != null) {
      try {
        artBytes = await artFile.readAsBytes();
      } catch (_) {}
    }

    await _activeEngine.initialize();
    await _activeEngine.setVolume(_state.volume);
    await _activeEngine.applyDsp(_state.dsp);

    _activeListenTrackId = track.id;
    _activeListenStartMs = DateTime.now().millisecondsSinceEpoch;
    _activeListenAccumulatedMs = 0;
    _lastPositionMs = 0;

    _emit(
      _state.copyWith(
        currentIndex: index,
        position: Duration.zero,
        duration: track.durationMs > 0 ? track.duration : _state.duration,
        waveform: track.waveformPeaks,
        clearAbLoopA: true,
        clearAbLoopB: true,
      ),
    );

    if (useCrossfade &&
        _state.dsp.crossfadeEnabled &&
        _state.isPlaying &&
        !_usingFallbackEngine) {
      await _activeEngine.crossfadeTo(
        track,
        playableUri: uri,
        durationMs: _state.dsp.crossfadeDurationMs,
        coverBytes: artBytes,
      );
    } else {
      await _activeEngine.openTrack(
        track,
        playableUri: uri,
        autoPlay: autoPlay,
        coverBytes: artBytes,
      );
    }
  }

  void _flushActiveListen({required bool completed}) {
    final tid = _activeListenTrackId;
    if (tid == null) return;
    _activeListenTrackId = null;

    final track = db.getTrackById(tid);
    final durMs = track?.durationMs ?? _state.duration.inMilliseconds;
    final listened = _activeListenAccumulatedMs;
    final qualifiedPlay =
        completed || listened >= 15000 || (durMs > 0 && listened >= durMs * 0.5);
    final skippedEarly = !completed && listened > 500 && listened < 15000;

    if (qualifiedPlay || skippedEarly) {
      syncEngine.recordPlayEventLocal(
        trackId: tid,
        startedAtMs: _activeListenStartMs,
        listenedMs: listened,
        completed: completed,
        skippedEarly: skippedEarly,
      );
      _refreshQueueTracks();
    }
  }

  Future<void> _onTrackCompleted() async {
    _flushActiveListen(completed: true);
    if (_state.repeatMode == RepeatMode.one) {
      await _openIndex(_state.currentIndex, autoPlay: true, useCrossfade: false);
      return;
    }
    final nextIdx = _state.currentIndex + 1;
    if (nextIdx < _state.queue.length) {
      await _openIndex(
        nextIdx,
        autoPlay: true,
        useCrossfade: _state.dsp.crossfadeEnabled,
      );
    } else if (_state.repeatMode == RepeatMode.all && _state.queue.isNotEmpty) {
      await _openIndex(0, autoPlay: true, useCrossfade: _state.dsp.crossfadeEnabled);
    } else {
      _emit(_state.copyWith(isPlaying: false));
    }
  }

  Future<void> play() async => _activeEngine.play();
  Future<void> pause() async => _activeEngine.pause();
  Future<void> togglePlayPause() async =>
      _state.isPlaying ? pause() : play();

  Future<void> stop() async {
    _flushActiveListen(completed: false);
    await _activeEngine.stop();
    _emit(_state.copyWith(isPlaying: false, position: Duration.zero));
  }

  Future<void> seek(Duration position) async {
    await _activeEngine.seek(position);
    _lastPositionMs = position.inMilliseconds;
    _emit(_state.copyWith(position: position));
  }

  Future<void> next() async {
    if (_state.queue.isEmpty) return;
    final nextIdx = _state.currentIndex + 1;
    if (nextIdx < _state.queue.length) {
      await _openIndex(
        nextIdx,
        autoPlay: true,
        useCrossfade: _state.dsp.crossfadeEnabled,
      );
    } else if (_state.repeatMode == RepeatMode.all) {
      await _openIndex(
        0,
        autoPlay: true,
        useCrossfade: _state.dsp.crossfadeEnabled,
      );
    }
  }

  Future<void> previous() async {
    if (_state.queue.isEmpty) return;
    if (_state.position.inSeconds >= 3) {
      await seek(Duration.zero);
      return;
    }
    final prevIdx = _state.currentIndex - 1;
    if (prevIdx >= 0) {
      await _openIndex(prevIdx, autoPlay: true, useCrossfade: false);
    } else if (_state.repeatMode == RepeatMode.all) {
      await _openIndex(
        _state.queue.length - 1,
        autoPlay: true,
        useCrossfade: false,
      );
    }
  }

  void enqueueNext(Track track) {
    if (track.isDisliked) {
      showBanner('Cannot queue 1★ Disliked track');
      return;
    }
    final nextQ = List<Track>.from(_state.queue);
    final insertAt =
        _state.currentIndex >= 0 ? _state.currentIndex + 1 : nextQ.length;
    nextQ.insert(insertAt.clamp(0, nextQ.length), track);
    _emit(_state.copyWith(queue: nextQ));
    showBanner('Queued next: ${track.title}');
  }

  void enqueueEnd(Track track) {
    if (track.isDisliked) {
      showBanner('Cannot queue 1★ Disliked track');
      return;
    }
    final nextQ = List<Track>.from(_state.queue)..add(track);
    _emit(_state.copyWith(queue: nextQ));
    showBanner('Added to queue: ${track.title}');
  }

  void reorderQueue(int oldIndex, int newIndex) {
    final q = List<Track>.from(_state.queue);
    if (oldIndex < 0 ||
        oldIndex >= q.length ||
        newIndex < 0 ||
        newIndex >= q.length ||
        oldIndex == newIndex) {
      return;
    }
    final currentId = _state.currentTrack?.id;
    final moved = q.removeAt(oldIndex);
    q.insert(newIndex, moved);
    final nextCur =
        currentId == null ? -1 : q.indexWhere((t) => t.id == currentId);
    _emit(_state.copyWith(queue: q, currentIndex: nextCur));
  }

  void removeFromQueue(int index) {
    if (index < 0 || index >= _state.queue.length) return;
    final q = List<Track>.from(_state.queue)..removeAt(index);
    var nextCur = _state.currentIndex;
    if (index < nextCur) {
      nextCur--;
    } else if (index == nextCur) {
      nextCur = q.isEmpty ? -1 : nextCur.clamp(0, q.length - 1);
    }
    _emit(_state.copyWith(queue: q, currentIndex: nextCur));
  }

  void cycleRepeatMode() {
    final next = switch (_state.repeatMode) {
      RepeatMode.off => RepeatMode.all,
      RepeatMode.all => RepeatMode.one,
      RepeatMode.one => RepeatMode.off,
    };
    _emit(_state.copyWith(repeatMode: next));
  }

  Future<void> setShuffleMode(ShuffleMode mode, {bool? enabled}) async {
    final en = enabled ?? true;
    final current = _state.currentTrack;
    if (en && _state.queue.length > 1) {
      final rest = _state.queue.where((t) => t.id != current?.id).toList();
      final reordered = tasteEngine.buildQueue(rest, mode: mode);
      final nextQ = current != null ? [current, ...reordered] : reordered;
      _emit(
        _state.copyWith(
          queue: nextQ,
          currentIndex: current != null ? 0 : _state.currentIndex,
          shuffleEnabled: true,
          shuffleMode: mode,
        ),
      );
    } else {
      _emit(_state.copyWith(shuffleEnabled: en, shuffleMode: mode));
    }
  }

  Future<void> setVolume(double vol) async {
    final clamped = vol.clamp(0.0, 100.0);
    db.setSetting('volume', clamped.toStringAsFixed(1), notify: false);
    await _activeEngine.setVolume(clamped);
    _emit(_state.copyWith(volume: clamped));
  }

  Future<void> updateDsp(DspSettings next) async {
    db.setSetting('dsp_settings', next.encode(), notify: false);
    await _activeEngine.applyDsp(next);
    _emit(_state.copyWith(dsp: next));
  }

  /// Rates [trackId] (e.g. via UI, `F8`/`F9`/`F10` shortcuts, or tray).
  ///
  /// When rated `1★` (Disliked):
  /// - Records `1★` in CRDT + file tag + purges offline cache if enabled.
  /// - Removes track from the active queue.
  /// - If it is currently playing, skips immediately to the next playable track!
  /// - Exposes a 5-second [UndoDislikeInfo] action.
  Future<void> rateTrack(String trackId, int rating) async {
    final existing = db.getTrackById(trackId);
    if (existing == null) return;
    final clamped = rating.clamp(0, 5);
    final prevRating = existing.rating;

    final updated = syncEngine.updateTrackRatingLocal(trackId, clamped);
    if (updated != null && updated.localPath.isNotEmpty) {
      unawaited(metadataService.writeTagsToFile(updated));
    }
    if (clamped == SadaRatings.favorite && updated != null) {
      await cacheManager.setTrackPinned(trackId, true);
    }
    if (clamped == SadaRatings.disliked) {
      await cacheManager.enforceBudget();
    }

    _refreshQueueTracks();

    if (clamped == SadaRatings.disliked) {
      final idxInQueue = _state.queue.indexWhere((t) => t.id == trackId);
      final wasPlayingTarget = _state.currentTrack?.id == trackId;
      final nextQueue = List<Track>.from(_state.queue);
      if (idxInQueue >= 0) {
        nextQueue.removeAt(idxInQueue);
      }

      _undoTimer?.cancel();
      final undo = UndoDislikeInfo(
        trackId: trackId,
        trackTitle: existing.title,
        previousRating: prevRating,
        removedQueueIndex: idxInQueue,
      );
      _undoTimer = Timer(const Duration(seconds: 5), () {
        _emit(_state.copyWith(clearUndoDislike: true));
      });

      if (wasPlayingTarget) {
        _activeListenTrackId = null; // Don't count disliked skip as full play
        if (nextQueue.isEmpty) {
          await stop();
          _emit(
            _state.copyWith(
              queue: const [],
              currentIndex: -1,
              undoDislike: undo,
            ),
          );
        } else {
          final nextIdx = idxInQueue.clamp(0, nextQueue.length - 1);
          _emit(
            _state.copyWith(
              queue: nextQueue,
              currentIndex: nextIdx,
              undoDislike: undo,
            ),
          );
          await _openIndex(nextIdx, autoPlay: _state.isPlaying || true, useCrossfade: false);
        }
      } else {
        var newCur = _state.currentIndex;
        if (idxInQueue >= 0 && idxInQueue < newCur) {
          newCur--;
        }
        _emit(
          _state.copyWith(
            queue: nextQueue,
            currentIndex: newCur,
            undoDislike: undo,
          ),
        );
      }
      return;
    }

    if (updated != null && _state.currentTrack?.id == trackId) {
      await _activeEngine.updateMediaMetadata(updated);
    }
    showBanner(
      'Rated "${existing.title}": ${SadaRatings.label(clamped)}',
    );
  }

  Future<void> undoLastDislike() async {
    final undo = _state.undoDislike;
    if (undo == null) return;
    _undoTimer?.cancel();
    syncEngine.updateTrackRatingLocal(undo.trackId, undo.previousRating);
    final restored = db.getTrackById(undo.trackId);
    final nextQ = List<Track>.from(_state.queue);
    var nextCur = _state.currentIndex;
    if (restored != null && !restored.isDisliked) {
      final insertIdx = undo.removedQueueIndex >= 0
          ? undo.removedQueueIndex.clamp(0, nextQ.length)
          : 0;
      nextQ.insert(insertIdx, restored);
      if (nextCur >= insertIdx) nextCur++;
    }
    _emit(
      _state.copyWith(
        queue: nextQ,
        currentIndex: nextCur,
        clearUndoDislike: true,
        statusBanner: 'Restored "${undo.trackTitle}"',
      ),
    );
  }

  Future<void> setAbLoopA(Duration? pos) async {
    final nextA = pos ?? _state.position;
    await _activeEngine.setAbLoop(nextA, _state.abLoopB);
    _emit(_state.copyWith(abLoopA: nextA));
  }

  Future<void> setAbLoopB(Duration? pos) async {
    final nextB = pos ?? _state.position;
    await _activeEngine.setAbLoop(_state.abLoopA, nextB);
    _emit(_state.copyWith(abLoopB: nextB));
  }

  Future<void> clearAbLoop() async {
    await _activeEngine.setAbLoop(null, null);
    _emit(_state.copyWith(clearAbLoopA: true, clearAbLoopB: true));
  }

  void addBookmarkAtCurrentPosition({String? label}) {
    final t = _state.currentTrack;
    if (t == null) return;
    final posMs = _state.position.inMilliseconds;
    final bm = AudioBookmark(
      id: 'bm-${DateTime.now().microsecondsSinceEpoch}',
      positionMs: posMs,
      label: (label == null || label.trim().isEmpty)
          ? 'Bookmark ${_formatDur(_state.position)}'
          : label.trim(),
      createdAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    final nextList = [...t.bookmarks, bm]
      ..sort((a, b) => a.positionMs.compareTo(b.positionMs));
    syncEngine.updateTrackFieldLocal(
      t.id,
      'bookmarks',
      nextList.map((b) => b.toJson()).toList(),
    );
    _refreshQueueTracks();
    showBanner('Saved bookmark at ${_formatDur(_state.position)}');
  }

  void startSleepTimer(Duration duration) {
    _sleepTimer?.cancel();
    var remaining = duration;
    _emit(_state.copyWith(sleepTimerRemaining: remaining));
    _sleepTimer = Timer.periodic(const Duration(seconds: 1), (timer) async {
      remaining -= const Duration(seconds: 1);
      if (remaining <= Duration.zero) {
        timer.cancel();
        await pause();
        _emit(_state.copyWith(clearSleepTimer: true));
      } else {
        // Gentle volume fade in final 10 seconds
        if (remaining.inSeconds <= 10) {
          final factor = remaining.inSeconds / 10.0;
          await _activeEngine.setVolume(_state.volume * factor);
        }
        _emit(_state.copyWith(sleepTimerRemaining: remaining));
      }
    });
  }

  void cancelSleepTimer() {
    _sleepTimer?.cancel();
    _emit(_state.copyWith(clearSleepTimer: true));
  }

  void _refreshQueueTracks() {
    if (_state.queue.isEmpty) return;
    final refreshed = _state.queue.map((t) => db.getTrackById(t.id) ?? t).toList();
    _emit(_state.copyWith(queue: refreshed));
  }

  void showBanner(String msg) {
    _bannerTimer?.cancel();
    _emit(_state.copyWith(statusBanner: msg));
    _bannerTimer = Timer(const Duration(seconds: 4), () {
      if (!_disposed) {
        _emit(_state.copyWith(clearStatusBanner: true));
      }
    });
  }

  static String _formatDur(Duration d) {
    final m = d.inMinutes.toString().padLeft(2, '0');
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _undoTimer?.cancel();
    _sleepTimer?.cancel();
    _bannerTimer?.cancel();
    for (final s in _subs) {
      await s.cancel();
    }
    await _stateCtrl.close();
  }
}
