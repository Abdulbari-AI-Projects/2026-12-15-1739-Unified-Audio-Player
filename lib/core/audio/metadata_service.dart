import 'dart:io';
import 'dart:typed_data';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../models/track.dart';
import 'ogg_opus_tag_codec.dart';

class ExtractedAudioMetadata {
  const ExtractedAudioMetadata({
    required this.track,
    this.artwork,
  });

  final Track track;
  final EmbeddedArtwork? artwork;
}

class MetadataService {
  MetadataService({this.artworkCacheDir});

  final Directory? artworkCacheDir;
  static const _uuid = Uuid();

  static const Set<String> supportedExtensions = {
    '.opus',
    '.ogg',
    '.oga',
    '.mp3',
    '.flac',
    '.m4a',
    '.mp4',
    '.aac',
    '.wav',
    '.wv',
    '.ape',
    '.aiff',
    '.aif',
    '.webm',
    '.mkv',
  };

  static bool isSupportedAudioFile(String filePath) {
    final ext = p.extension(filePath).toLowerCase();
    return supportedExtensions.contains(ext);
  }

  /// Reads full metadata + content SHA-256 + sidecar `.lrc` / folder art.
  Future<ExtractedAudioMetadata> extractFromFile(
    File file, {
    String? existingId,
  }) async {
    final bytes = await file.readAsBytes();
    final contentHash = sha256.convert(bytes).toString();
    final stat = await file.stat();
    final ext = p.extension(file.path).toLowerCase().replaceFirst('.', '');
    final baseName = p.basenameWithoutExtension(file.path);
    final nowMs = DateTime.now().millisecondsSinceEpoch;

    var title = baseName;
    var artist = 'Unknown Artist';
    var album = 'Unknown Album';
    var albumArtist = '';
    var genre = '';
    int? year;
    int? trackNumber;
    int? discNumber;
    var durationMs = 0;
    var bitrate = 0;
    var sampleRate = 48000;
    var channels = 2;
    double? rgTrack;
    double? rgAlbum;
    var rating = SadaRatings.unrated;
    var lyrics = '';
    EmbeddedArtwork? artwork;

    // 1. Parse pure-Dart Opus tags directly if it's an Ogg Opus file.
    if (ext == 'opus' && OggOpusTagCodec.isOggOpusBytes(bytes)) {
      try {
        final opusDoc = OggOpusTagCodec.readBytes(bytes);
        title = _nonEmpty(opusDoc.first('TITLE')) ?? title;
        artist = _nonEmpty(opusDoc.first('ARTIST')) ?? artist;
        album = _nonEmpty(opusDoc.first('ALBUM')) ?? album;
        albumArtist = _nonEmpty(opusDoc.first('ALBUMARTIST')) ?? '';
        genre = _nonEmpty(opusDoc.first('GENRE')) ?? '';
        year = _parseYear(opusDoc.first('DATE') ?? opusDoc.first('YEAR'));
        trackNumber = _parseIntSlash(opusDoc.first('TRACKNUMBER'));
        discNumber = _parseIntSlash(opusDoc.first('DISCNUMBER'));
        durationMs = opusDoc.durationMs;
        sampleRate = opusDoc.sampleRate;
        channels = opusDoc.channels;
        if (durationMs > 0) {
          bitrate = ((bytes.length * 8) ~/ (durationMs / 1000)).round();
        }
        lyrics = _nonEmpty(opusDoc.first('LYRICS')) ??
            _nonEmpty(opusDoc.first('UNSYNCEDLYRICS')) ??
            '';

        rgTrack = _parseReplayGainDb(opusDoc.first('REPLAYGAIN_TRACK_GAIN')) ??
            _parseR128GainDb(opusDoc.first('R128_TRACK_GAIN'));
        rgAlbum = _parseReplayGainDb(opusDoc.first('REPLAYGAIN_ALBUM_GAIN')) ??
            _parseR128GainDb(opusDoc.first('R128_ALBUM_GAIN'));

        rating = _parseVorbisRating(
          fmpsRating: opusDoc.first('FMPS_RATING'),
          ratingTag: opusDoc.first('RATING'),
        );

        final picB64 = opusDoc.first('METADATA_BLOCK_PICTURE');
        if (picB64 != null) {
          final parsedPic = OpusTagPicture.fromBase64VorbisComment(picB64);
          if (parsedPic != null && parsedPic.bytes.isNotEmpty) {
            final artHash = sha256.convert(parsedPic.bytes).toString();
            artwork = EmbeddedArtwork(
              hash: artHash,
              bytes: parsedPic.bytes,
              mimeType: parsedPic.mimeType,
            );
          }
        }
      } catch (_) {
        // Fall through to generic reader below if non-standard Ogg stream.
      }
    }

    // 2. Use audio_metadata_reader for MP3, FLAC, M4A, WAV, APE, OGG, or fallback.
    if (ext != 'opus' || title == baseName) {
      try {
        final meta = readMetadata(file, getImage: artwork == null);
        title = _nonEmpty(meta.title) ?? title;
        artist = _nonEmpty(meta.artist) ?? artist;
        album = _nonEmpty(meta.album) ?? album;
        albumArtist = _nonEmpty(meta.albumArtist) ?? albumArtist;
        if (meta.genres.isNotEmpty) {
          genre = meta.genres.where((g) => g.trim().isNotEmpty).join(', ');
        }
        year = meta.year?.year ?? year;
        trackNumber = meta.trackNumber ?? trackNumber;
        discNumber = meta.discNumber ?? discNumber;
        if (meta.duration != null && meta.duration!.inMilliseconds > 0) {
          durationMs = meta.duration!.inMilliseconds;
        }
        bitrate = meta.bitrate ?? bitrate;
        sampleRate = meta.sampleRate ?? sampleRate;
        if (lyrics.isEmpty && (meta.lyrics?.isNotEmpty ?? false)) {
          lyrics = meta.lyrics!;
        }
        if (artwork == null && meta.pictures.isNotEmpty) {
          final pic = meta.pictures.first;
          if (pic.bytes.isNotEmpty) {
            final artHash = sha256.convert(pic.bytes).toString();
            artwork = EmbeddedArtwork(
              hash: artHash,
              bytes: pic.bytes,
              mimeType: pic.mimetype,
            );
          }
        }
      } catch (_) {}
    }

    // 3. Check for sidecar `.lrc` lyrics file next to audio file.
    if (lyrics.isEmpty) {
      final lrcFile = File('${p.withoutExtension(file.path)}.lrc');
      if (await lrcFile.exists()) {
        try {
          lyrics = await lrcFile.readAsString();
        } catch (_) {}
      }
    }

    // 4. Check for folder cover art (`cover.jpg`/`cover.png`/`folder.jpg`) if none embedded.
    if (artwork == null) {
      for (final candidate in const [
        'cover.jpg',
        'cover.jpeg',
        'cover.png',
        'folder.jpg',
        'folder.png',
      ]) {
        final f = File(p.join(file.parent.path, candidate));
        if (await f.exists()) {
          final imgBytes = await f.readAsBytes();
          if (imgBytes.isNotEmpty) {
            artwork = EmbeddedArtwork(
              hash: sha256.convert(imgBytes).toString(),
              bytes: imgBytes,
              mimeType: candidate.endsWith('.png') ? 'image/png' : 'image/jpeg',
            );
            break;
          }
        }
      }
    }

    // Persist extracted artwork into content-addressed cache if configured.
    if (artwork != null && artworkCacheDir != null) {
      await _persistArtwork(artwork);
    }

    final track = Track(
      id: existingId ?? _uuid.v5(Namespace.url.value, 'sada:$contentHash'),
      contentHash: contentHash,
      title: title,
      artist: artist,
      album: album,
      albumArtist: albumArtist,
      genre: genre,
      year: year,
      trackNumber: trackNumber,
      discNumber: discNumber,
      durationMs: durationMs,
      fileSize: stat.size,
      codec: ext.isEmpty ? 'opus' : ext,
      bitrate: bitrate,
      sampleRate: sampleRate,
      channels: channels,
      replayGainTrackDb: rgTrack,
      replayGainAlbumDb: rgAlbum,
      rating: rating,
      addedAtMs: nowMs,
      modifiedAtMs: stat.modified.millisecondsSinceEpoch,
      lyricsLrc: lyrics,
      artHash: artwork?.hash ?? '',
      sourceType: TrackSourceType.local,
      localPath: file.path,
      isCachedOffline: true,
      cacheLastAccessedAtMs: nowMs,
    );
    return ExtractedAudioMetadata(track: track, artwork: artwork);
  }

  /// Writes updated tags back to the underlying file (supports `.opus`, `.mp3`,
  /// `.flac`, `.m4a`/`.mp4`, `.wav`, `.ape`).
  Future<bool> writeTagsToFile(
    Track track, {
    Uint8List? newCoverBytes,
    String newCoverMime = 'image/jpeg',
  }) async {
    if (track.localPath.isEmpty) return false;
    final file = File(track.localPath);
    if (!await file.exists()) return false;

    final ext = p.extension(file.path).toLowerCase();
    try {
      if (ext == '.opus') {
        final fmps = _ratingToFmps(track.rating);
        final rating100 = _ratingToPercent(track.rating);
        OggOpusTagCodec.updateFile(file, (doc) {
          final updates = <String, List<String>?>{
            'TITLE': [track.title],
            'ARTIST': [track.artist],
            'ALBUM': [track.album],
            'ALBUMARTIST':
                track.albumArtist.isNotEmpty ? [track.albumArtist] : const [],
            'GENRE': track.genre.isNotEmpty ? [track.genre] : const [],
            'DATE': track.year != null ? ['${track.year}'] : const [],
            'TRACKNUMBER':
                track.trackNumber != null ? ['${track.trackNumber}'] : const [],
            'DISCNUMBER':
                track.discNumber != null ? ['${track.discNumber}'] : const [],
            'LYRICS': track.lyricsLrc.isNotEmpty ? [track.lyricsLrc] : const [],
            'FMPS_RATING': fmps != null ? [fmps] : const [],
            'RATING': rating100 != null ? [rating100] : const [],
          };
          if (newCoverBytes != null && newCoverBytes.isNotEmpty) {
            updates['METADATA_BLOCK_PICTURE'] = [
              OpusTagPicture(bytes: newCoverBytes, mimeType: newCoverMime)
                  .toBase64VorbisComment(),
            ];
          }
          return doc.copyWithUpdates(updates);
        });
        return true;
      }

      if (ext == '.mp3' ||
          ext == '.mp4' ||
          ext == '.m4a' ||
          ext == '.flac' ||
          ext == '.wav' ||
          ext == '.ape') {
        updateMetadata(file, (meta) {
          meta.setTitle(track.title);
          meta.setArtist(track.artist);
          meta.setAlbum(track.album);
          if (track.genre.isNotEmpty) {
            meta.setGenres(
              track.genre
                  .split(',')
                  .map((s) => s.trim())
                  .where((s) => s.isNotEmpty)
                  .toList(),
            );
          }
          if (track.year != null) {
            meta.setYear(DateTime(track.year!));
          }
          meta.setTrackNumber(track.trackNumber);
          if (track.lyricsLrc.isNotEmpty) {
            meta.setLyrics(track.lyricsLrc);
          }
          if (newCoverBytes != null && newCoverBytes.isNotEmpty) {
            meta.setPictures([
              Picture(newCoverBytes, newCoverMime, PictureType.coverFront),
            ]);
          }
        });
        return true;
      }
    } catch (_) {
      return false;
    }
    return false;
  }

  Future<void> _persistArtwork(EmbeddedArtwork art) async {
    final dir = artworkCacheDir;
    if (dir == null) return;
    if (!await dir.exists()) await dir.create(recursive: true);
    final file = File(p.join(dir.path, '${art.hash}.img'));
    if (!await file.exists()) {
      await file.writeAsBytes(art.bytes, flush: true);
    }
  }

  File? resolveArtworkFile(String artHash) {
    final dir = artworkCacheDir;
    if (dir == null || artHash.isEmpty) return null;
    final file = File(p.join(dir.path, '$artHash.img'));
    return file.existsSync() ? file : null;
  }

  static String? _nonEmpty(String? s) {
    if (s == null) return null;
    final t = s.trim();
    return t.isEmpty ? null : t;
  }

  static int? _parseYear(String? s) {
    if (s == null) return null;
    final match = RegExp(r'\d{4}').firstMatch(s);
    return match != null ? int.tryParse(match.group(0)!) : null;
  }

  static int? _parseIntSlash(String? s) {
    if (s == null) return null;
    final first = s.split('/').first.trim();
    return int.tryParse(first);
  }

  static double? _parseReplayGainDb(String? raw) {
    if (raw == null) return null;
    final clean = raw.toLowerCase().replaceAll('db', '').trim();
    return double.tryParse(clean);
  }

  static double? _parseR128GainDb(String? raw) {
    if (raw == null) return null;
    final q78 = int.tryParse(raw.trim());
    if (q78 == null) return null;
    return q78 / 256.0;
  }

  static int _parseVorbisRating({String? fmpsRating, String? ratingTag}) {
    if (fmpsRating != null) {
      final f = double.tryParse(fmpsRating.trim());
      if (f != null && f >= 0.0 && f <= 1.0) {
        if (f == 0) return SadaRatings.unrated;
        return (f * 5.0).round().clamp(1, 5);
      }
    }
    if (ratingTag != null) {
      final r = double.tryParse(ratingTag.trim());
      if (r != null) {
        if (r <= 0) return SadaRatings.unrated;
        if (r <= 1.0) return (r * 5.0).round().clamp(1, 5);
        if (r <= 5.0) return r.round().clamp(1, 5);
        if (r <= 100.0) return (r / 20.0).round().clamp(1, 5);
        if (r <= 255.0) return (r / 51.0).round().clamp(1, 5);
      }
    }
    return SadaRatings.unrated;
  }

  static String? _ratingToFmps(int rating) => switch (rating) {
        5 => '1.0',
        4 => '0.8',
        3 => '0.6',
        2 => '0.4',
        1 => '0.2',
        _ => null,
      };

  static String? _ratingToPercent(int rating) => switch (rating) {
        5 => '100',
        4 => '80',
        3 => '60',
        2 => '40',
        1 => '20',
        _ => null,
      };
}
