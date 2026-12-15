import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sada_audio/core/audio/mpv_audio_engine.dart';
import 'package:sada_audio/core/models/dsp_settings.dart';
import 'package:sada_audio/core/models/track.dart';

void main() {
  test(
    'MpvAudioEngine real native Linux playback decodes ffmpeg-generated .opus with EQ + loudnorm + limiter',
    () async {
      final tmpDir =
          await Directory.systemTemp.createTemp('sada_mpv_real_test_');
      final opusPath = p.join(tmpDir.path, 'tone_440hz.opus');

      try {
        final ff = await Process.run('ffmpeg', [
          '-y',
          '-f',
          'lavfi',
          '-i',
          'sine=frequency=440:duration=2.5',
          '-c:a',
          'libopus',
          '-b:a',
          '96k',
          opusPath,
        ]);
        expect(ff.exitCode, 0, reason: 'ffmpeg failed: ${ff.stderr}');
        expect(File(opusPath).existsSync(), isTrue);

        final engine = MpvAudioEngine(enableMediaSession: false);
        await engine.initialize();
        await engine.enableNullOutputUntimedForTest();

        await engine.applyDsp(
          DspSettings(
            eqEnabled: true,
            presetId: 'audiophile_warm',
            bands: DspPreset.defaultBands(DspPreset.builtIn[1].gainsDb),
            loudnormEnabled: true,
            limiterEnabled: true,
          ),
        );

        Duration observedDuration = Duration.zero;
        Duration maxPosition = Duration.zero;
        final durSub = engine.durationStream.listen((d) {
          if (d > observedDuration) observedDuration = d;
        });
        final posSub = engine.positionStream.listen((pos) {
          if (pos > maxPosition) maxPosition = pos;
        });

        final track = Track(
          id: 'real-opus-1',
          contentHash: 'real-opus-hash',
          title: 'Real 440Hz Opus Tone',
          localPath: opusPath,
          codec: 'opus',
          durationMs: 2500,
          addedAtMs: 1700000000000,
          modifiedAtMs: 1700000000000,
        );

        await engine.openTrack(track, playableUri: opusPath, autoPlay: true);

        final deadline = DateTime.now().add(const Duration(seconds: 6));
        while (DateTime.now().isBefore(deadline) &&
            (observedDuration == Duration.zero ||
                maxPosition < const Duration(milliseconds: 200))) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }

        expect(observedDuration.inMilliseconds, greaterThan(1500));
        expect(maxPosition.inMilliseconds, greaterThan(0));

        await engine.seek(const Duration(milliseconds: 800));
        await Future<void>.delayed(const Duration(milliseconds: 150));
        await engine.pause();
        await durSub.cancel();
        await posSub.cancel();
        await engine.dispose();
      } finally {
        if (await tmpDir.exists()) {
          await tmpDir.delete(recursive: true);
        }
      }
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );
}
