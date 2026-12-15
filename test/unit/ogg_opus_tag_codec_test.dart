import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sada_audio/core/audio/metadata_service.dart';
import 'package:sada_audio/core/audio/ogg_opus_tag_codec.dart';
import 'package:sada_audio/core/models/track.dart';

void main() {
  group('OggOpusTagCodec real ffmpeg + ffprobe round-trip', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('sada_opus_test_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('reads, updates tags + large multi-page cover art + rating, validated by ffprobe',
        () async {
      final opusPath = p.join(tempDir.path, 'sample.opus');
      final gen = await Process.run('ffmpeg', [
        '-y',
        '-f',
        'lavfi',
        '-i',
        'sine=frequency=440:duration=2',
        '-c:a',
        'libopus',
        '-b:a',
        '64k',
        '-metadata',
        'title=Initial Nasheed',
        '-metadata',
        'artist=Initial Artist',
        opusPath,
      ]);
      expect(gen.exitCode, equals(0), reason: gen.stderr.toString());

      final file = File(opusPath);
      final initialDoc = OggOpusTagCodec.readFile(file);
      expect(initialDoc.first('TITLE'), equals('Initial Nasheed'));
      expect(initialDoc.first('ARTIST'), equals('Initial Artist'));
      expect(initialDoc.durationMs, greaterThanOrEqualTo(1800));

      // Create a real >70KB PNG cover image via ffmpeg so OpusTags spans multiple Ogg pages
      // and ffprobe decodes the embedded METADATA_BLOCK_PICTURE with zero errors.
      final coverPath = p.join(tempDir.path, 'cover.png');
      final pngGen = await Process.run('ffmpeg', [
        '-y',
        '-f',
        'lavfi',
        '-i',
        'mandelbrot=size=360x360:rate=1',
        '-frames:v',
        '1',
        coverPath,
      ]);
      expect(pngGen.exitCode, equals(0), reason: pngGen.stderr.toString());
      final fakeCover = await File(coverPath).readAsBytes();
      expect(fakeCover.length, greaterThan(65536));

      final service = MetadataService(artworkCacheDir: Directory(p.join(tempDir.path, 'art')));
      final extracted = await service.extractFromFile(file);
      expect(extracted.track.title, equals('Initial Nasheed'));

      final updated = extracted.track.copyWith(
        title: 'نَشِيدُ الصَّبَاحِ',
        artist: 'مشاري العفاسي',
        album: 'ألبوم التجربة',
        genre: 'Nasheed',
        year: 2026,
        rating: SadaRatings.lovedOverplayed, // 4★
        lyricsLrc: '[00:00.50]بِسْمِ اللَّهِ\n[00:01.50]Peaceful Morning',
      );
      final ok = await service.writeTagsToFile(
        updated,
        newCoverBytes: fakeCover,
        newCoverMime: 'image/png',
      );
      expect(ok, isTrue);

      // Re-read with our pure-Dart codec
      final afterDoc = OggOpusTagCodec.readFile(file);
      expect(afterDoc.first('TITLE'), equals('نَشِيدُ الصَّبَاحِ'));
      expect(afterDoc.first('ARTIST'), equals('مشاري العفاسي'));
      expect(afterDoc.first('FMPS_RATING'), equals('0.8'));
      expect(afterDoc.first('RATING'), equals('80'));

      final reExtracted = await service.extractFromFile(file);
      expect(reExtracted.track.title, equals('نَشِيدُ الصَّبَاحِ'));
      expect(reExtracted.track.rating, equals(SadaRatings.lovedOverplayed));
      expect(reExtracted.artwork, isNotNull);
      expect(reExtracted.artwork!.bytes.length, equals(fakeCover.length));

      // Validate Ogg page integrity & tags with real ffprobe!
      final probe = await Process.run(
        'ffprobe',
        [
          '-v',
          'error',
          '-show_format',
          '-show_streams',
          '-of',
          'json',
          opusPath,
        ],
        stdoutEncoding: utf8,
        stderrEncoding: utf8,
      );
      expect(probe.exitCode, equals(0), reason: probe.stderr.toString());
      expect(probe.stderr.toString().trim(), isEmpty);
      final probeJson = jsonDecode(probe.stdout as String) as Map<String, dynamic>;
      final streams = probeJson['streams'] as List<dynamic>;
      expect(streams, isNotEmpty);
      final tags = (streams.first as Map<String, dynamic>)['tags']
          as Map<String, dynamic>;
      expect(tags['TITLE'] ?? tags['title'], equals('نَشِيدُ الصَّبَاحِ'));
      expect(tags['ARTIST'] ?? tags['artist'], equals('مشاري العفاسي'));
      expect(tags['FMPS_RATING'] ?? tags['fmps_rating'], equals('0.8'));
    });
  });
}
