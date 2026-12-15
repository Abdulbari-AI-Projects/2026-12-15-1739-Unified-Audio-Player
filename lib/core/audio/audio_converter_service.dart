import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../models/track.dart';

enum TargetAudioCodec {
  opus('opus', 'Opus (.opus)', 128),
  flac('flac', 'FLAC Lossless (.flac)', 0),
  mp3('mp3', 'MP3 (.mp3)', 320),
  m4a('m4a', 'AAC (.m4a)', 256);

  const TargetAudioCodec(this.extension, this.label, this.defaultBitrateKbps);

  final String extension;
  final String label;
  final int defaultBitrateKbps;
}

class ConversionProgress {
  const ConversionProgress({
    required this.completedCount,
    required this.totalCount,
    required this.currentTitle,
    required this.succeededCount,
    required this.failedCount,
    this.errors = const [],
  });

  final int completedCount;
  final int totalCount;
  final String currentTitle;
  final int succeededCount;
  final int failedCount;
  final List<String> errors;

  double get fraction => totalCount == 0 ? 1.0 : completedCount / totalCount;
}

class AudioConverterService {
  bool _cancelled = false;

  void cancel() {
    _cancelled = true;
  }

  Future<bool> isFfmpegAvailable() async {
    try {
      final res = await Process.run('ffmpeg', ['-version']);
      return res.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  Future<List<String>> convertBatch({
    required List<Track> tracks,
    required Directory outputDir,
    required TargetAudioCodec targetCodec,
    int? bitrateKbps,
    bool preserveMetadata = true,
    void Function(ConversionProgress progress)? onProgress,
  }) async {
    _cancelled = false;
    if (!await outputDir.exists()) {
      await outputDir.create(recursive: true);
    }

    final outputs = <String>[];
    final errors = <String>[];
    var succeeded = 0;
    var failed = 0;

    for (var i = 0; i < tracks.length; i++) {
      if (_cancelled) break;
      final track = tracks[i];
      onProgress?.call(
        ConversionProgress(
          completedCount: i,
          totalCount: tracks.length,
          currentTitle: track.title,
          succeededCount: succeeded,
          failedCount: failed,
          errors: errors,
        ),
      );

      if (track.localPath.isEmpty || !File(track.localPath).existsSync()) {
        failed++;
        errors.add('${track.title}: local source file missing');
        continue;
      }

      final safeName = _sanitizeFileName(
        track.artist.isNotEmpty && track.artist != 'Unknown Artist'
            ? '${track.artist} - ${track.title}'
            : track.title,
      );
      final outPath = p.join(
        outputDir.path,
        '$safeName.${targetCodec.extension}',
      );
      final kbps = bitrateKbps ?? targetCodec.defaultBitrateKbps;
      final args = _buildFfmpegArgs(
        inputPath: track.localPath,
        outputPath: outPath,
        codec: targetCodec,
        bitrateKbps: kbps,
        preserveMetadata: preserveMetadata,
      );

      try {
        final proc = await Process.run(
          'ffmpeg',
          args,
          stdoutEncoding: utf8,
          stderrEncoding: utf8,
        );
        if (proc.exitCode == 0 && File(outPath).existsSync()) {
          succeeded++;
          outputs.add(outPath);
        } else {
          failed++;
          errors.add('${track.title}: ffmpeg exited with ${proc.exitCode}');
        }
      } catch (e) {
        failed++;
        errors.add('${track.title}: $e');
      }
    }

    onProgress?.call(
      ConversionProgress(
        completedCount: tracks.length,
        totalCount: tracks.length,
        currentTitle: _cancelled ? 'Cancelled' : 'Complete',
        succeededCount: succeeded,
        failedCount: failed,
        errors: errors,
      ),
    );
    return outputs;
  }

  List<String> _buildFfmpegArgs({
    required String inputPath,
    required String outputPath,
    required TargetAudioCodec codec,
    required int bitrateKbps,
    required bool preserveMetadata,
  }) {
    final args = <String>['-y', '-i', inputPath, '-vn'];
    if (preserveMetadata) {
      args.addAll(['-map_metadata', '0']);
    }
    switch (codec) {
      case TargetAudioCodec.opus:
        args.addAll([
          '-c:a',
          'libopus',
          '-b:a',
          '${bitrateKbps > 0 ? bitrateKbps : 128}k',
          '-vbr',
          'on',
        ]);
      case TargetAudioCodec.flac:
        args.addAll(['-c:a', 'flac', '-compression_level', '8']);
      case TargetAudioCodec.mp3:
        args.addAll([
          '-c:a',
          'libmp3lame',
          '-b:a',
          '${bitrateKbps > 0 ? bitrateKbps : 320}k',
        ]);
      case TargetAudioCodec.m4a:
        args.addAll([
          '-c:a',
          'aac',
          '-b:a',
          '${bitrateKbps > 0 ? bitrateKbps : 256}k',
        ]);
    }
    args.add(outputPath);
    return args;
  }

  String _sanitizeFileName(String name) =>
      name.replaceAll(RegExp(r'[\\/:*?"<>|]+'), '_').trim();
}
