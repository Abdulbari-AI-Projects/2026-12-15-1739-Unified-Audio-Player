import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

class OpusTagPicture {
  const OpusTagPicture({
    required this.bytes,
    required this.mimeType,
    this.pictureType = 3,
    this.description = '',
  });

  final Uint8List bytes;
  final String mimeType;
  final int pictureType;
  final String description;

  /// Encodes as a FLAC METADATA_BLOCK_PICTURE binary payload base64-encoded.
  String toBase64VorbisComment() {
    final mimeBytes = utf8.encode(mimeType);
    final descBytes = utf8.encode(description);
    final builder = BytesBuilder(copy: false);

    void writeU32Be(int v) {
      builder.add([
        (v >> 24) & 0xFF,
        (v >> 16) & 0xFF,
        (v >> 8) & 0xFF,
        v & 0xFF,
      ]);
    }

    writeU32Be(pictureType);
    writeU32Be(mimeBytes.length);
    builder.add(mimeBytes);
    writeU32Be(descBytes.length);
    builder.add(descBytes);
    writeU32Be(0); // width
    writeU32Be(0); // height
    writeU32Be(0); // color depth
    writeU32Be(0); // indexed colors
    writeU32Be(bytes.length);
    builder.add(bytes);
    return base64Encode(builder.toBytes());
  }

  static OpusTagPicture? fromBase64VorbisComment(String b64) {
    try {
      final data = base64Decode(b64.trim());
      if (data.length < 32) return null;
      final bd = ByteData.sublistView(data);
      var offset = 0;
      final picType = bd.getUint32(offset, Endian.big);
      offset += 4;
      final mimeLen = bd.getUint32(offset, Endian.big);
      offset += 4;
      if (offset + mimeLen + 4 > data.length) return null;
      final mime = utf8.decode(data.sublist(offset, offset + mimeLen));
      offset += mimeLen;
      final descLen = bd.getUint32(offset, Endian.big);
      offset += 4;
      if (offset + descLen + 20 > data.length) return null;
      final desc = utf8.decode(data.sublist(offset, offset + descLen));
      offset += descLen;
      offset += 16; // width, height, depth, colors
      final dataLen = bd.getUint32(offset, Endian.big);
      offset += 4;
      if (offset + dataLen > data.length) return null;
      return OpusTagPicture(
        bytes: Uint8List.fromList(data.sublist(offset, offset + dataLen)),
        mimeType: mime,
        pictureType: picType,
        description: desc,
      );
    } catch (_) {
      return null;
    }
  }
}

class OpusTagDocument {
  const OpusTagDocument({
    required this.vendor,
    required this.comments,
    this.sampleRate = 48000,
    this.channels = 2,
    this.outputGainQ78 = 0,
    this.durationMs = 0,
  });

  final String vendor;
  final List<MapEntry<String, String>> comments;
  final int sampleRate;
  final int channels;
  final int outputGainQ78;
  final int durationMs;

  String? first(String key) {
    final upper = key.toUpperCase();
    for (final entry in comments) {
      if (entry.key.toUpperCase() == upper) return entry.value;
    }
    return null;
  }

  List<String> all(String key) {
    final upper = key.toUpperCase();
    return [
      for (final entry in comments)
        if (entry.key.toUpperCase() == upper) entry.value,
    ];
  }

  OpusTagDocument copyWithUpdates(Map<String, List<String>?> updates) {
    final removeKeys = updates.keys.map((k) => k.toUpperCase()).toSet();
    final next = <MapEntry<String, String>>[
      for (final c in comments)
        if (!removeKeys.contains(c.key.toUpperCase())) c,
    ];
    for (final entry in updates.entries) {
      final values = entry.value;
      if (values == null) continue;
      for (final v in values) {
        if (v.isNotEmpty) {
          next.add(MapEntry(entry.key.toUpperCase(), v));
        }
      }
    }
    return OpusTagDocument(
      vendor: vendor,
      comments: next,
      sampleRate: sampleRate,
      channels: channels,
      outputGainQ78: outputGainQ78,
      durationMs: durationMs,
    );
  }
}

class _OggPage {
  const _OggPage({
    required this.headerTypeFlag,
    required this.granulePosition,
    required this.serialNumber,
    required this.sequenceNumber,
    required this.segmentTable,
    required this.body,
  });

  final int headerTypeFlag;
  final int granulePosition;
  final int serialNumber;
  final int sequenceNumber;
  final Uint8List segmentTable;
  final Uint8List body;

  Uint8List encodeWithSequence(int newSequenceNumber) {
    final headerLen = 27 + segmentTable.length;
    final out = Uint8List(headerLen + body.length);
    final bd = ByteData.sublistView(out);
    out[0] = 0x4F; // 'O'
    out[1] = 0x67; // 'g'
    out[2] = 0x67; // 'g'
    out[3] = 0x53; // 'S'
    out[4] = 0; // version
    out[5] = headerTypeFlag;
    bd.setInt64(6, granulePosition, Endian.little);
    bd.setUint32(14, serialNumber, Endian.little);
    bd.setUint32(18, newSequenceNumber, Endian.little);
    bd.setUint32(22, 0, Endian.little); // CRC zeroed before computation
    out[26] = segmentTable.length;
    out.setRange(27, headerLen, segmentTable);
    out.setRange(headerLen, out.length, body);

    final crc = OggOpusTagCodec.oggCrc32(out);
    bd.setUint32(22, crc, Endian.little);
    return out;
  }
}

/// Pure-Dart RFC 3533 + RFC 7845 Ogg Opus `OpusHead` & `OpusTags` reader/writer.
///
/// Enables full read & atomic write-back of VorbisComment tags (TITLE, ARTIST,
/// ALBUM, RATING, FMPS_RATING, LYRICS, REPLAYGAIN_*, R128_*, METADATA_BLOCK_PICTURE)
/// in `.opus` files on Windows, Android, Linux, and macOS with zero native tools.
abstract final class OggOpusTagCodec {
  static final Uint32List _crcTable = _buildOggCrcTable();

  static Uint32List _buildOggCrcTable() {
    const poly = 0x04C11DB7;
    final table = Uint32List(256);
    for (var i = 0; i < 256; i++) {
      var r = i << 24;
      for (var j = 0; j < 8; j++) {
        if ((r & 0x80000000) != 0) {
          r = ((r << 1) ^ poly) & 0xFFFFFFFF;
        } else {
          r = (r << 1) & 0xFFFFFFFF;
        }
      }
      table[i] = r;
    }
    return table;
  }

  /// Unreflected MSB-first Ogg CRC-32 (polynomial `0x04C11DB7`, init 0, xor 0).
  static int oggCrc32(Uint8List data) {
    var crc = 0;
    for (var i = 0; i < data.length; i++) {
      crc = ((crc << 8) ^ _crcTable[((crc >>> 24) ^ data[i]) & 0xFF]) &
          0xFFFFFFFF;
    }
    return crc;
  }

  static bool isOggOpusBytes(Uint8List bytes) {
    if (bytes.length < 47) return false;
    if (bytes[0] != 0x4F ||
        bytes[1] != 0x67 ||
        bytes[2] != 0x67 ||
        bytes[3] != 0x53) {
      return false;
    }
    final segCount = bytes[26];
    final bodyOffset = 27 + segCount;
    if (bodyOffset + 8 > bytes.length) return false;
    return utf8.decode(
          bytes.sublist(bodyOffset, bodyOffset + 8),
          allowMalformed: true,
        ) ==
        'OpusHead';
  }

  static List<(_OggPage page, int startOffset, int endOffset)> _parsePages(
    Uint8List bytes,
  ) {
    final result = <(_OggPage, int, int)>[];
    var offset = 0;
    final bd = ByteData.sublistView(bytes);
    while (offset + 27 <= bytes.length) {
      if (bytes[offset] != 0x4F ||
          bytes[offset + 1] != 0x67 ||
          bytes[offset + 2] != 0x67 ||
          bytes[offset + 3] != 0x53) {
        throw FormatException('Invalid OggS page magic at offset $offset');
      }
      final headerType = bytes[offset + 5];
      final granule = bd.getInt64(offset + 6, Endian.little);
      final serial = bd.getUint32(offset + 14, Endian.little);
      final seq = bd.getUint32(offset + 18, Endian.little);
      final segCount = bytes[offset + 26];
      final segStart = offset + 27;
      final bodyStart = segStart + segCount;
      if (bodyStart > bytes.length) {
        throw const FormatException('Truncated Ogg segment table');
      }
      var bodyLen = 0;
      for (var i = 0; i < segCount; i++) {
        bodyLen += bytes[segStart + i];
      }
      final bodyEnd = bodyStart + bodyLen;
      if (bodyEnd > bytes.length) {
        throw const FormatException('Truncated Ogg page body');
      }
      final page = _OggPage(
        headerTypeFlag: headerType,
        granulePosition: granule,
        serialNumber: serial,
        sequenceNumber: seq,
        segmentTable: Uint8List.fromList(bytes.sublist(segStart, bodyStart)),
        body: Uint8List.fromList(bytes.sublist(bodyStart, bodyEnd)),
      );
      result.add((page, offset, bodyEnd));
      offset = bodyEnd;
    }
    return result;
  }

  static OpusTagDocument readBytes(Uint8List bytes) {
    final parsed = _parsePages(bytes);
    if (parsed.length < 2) {
      throw const FormatException('Not a valid Ogg Opus file (<2 pages)');
    }
    final headBody = parsed[0].$1.body;
    if (headBody.length < 19 ||
        utf8.decode(headBody.sublist(0, 8), allowMalformed: true) != 'OpusHead') {
      throw const FormatException('Missing OpusHead packet on page 0');
    }
    final headBd = ByteData.sublistView(headBody);
    final channels = headBody[9];
    final preSkip = headBd.getUint16(10, Endian.little);
    final inputSampleRate = headBd.getUint32(12, Endian.little);
    final outputGainQ78 = headBd.getInt16(16, Endian.little);

    // Reassemble the OpusTags packet starting on page 1 until a segment < 255.
    final tagPacket = BytesBuilder(copy: false);
    var pageIdx = 1;
    var packetDone = false;
    while (pageIdx < parsed.length && !packetDone) {
      final page = parsed[pageIdx].$1;
      tagPacket.add(page.body);
      for (final seg in page.segmentTable) {
        if (seg < 255) {
          packetDone = true;
          break;
        }
      }
      pageIdx++;
    }

    final tagBytes = tagPacket.toBytes();
    if (tagBytes.length < 16 ||
        utf8.decode(tagBytes.sublist(0, 8), allowMalformed: true) != 'OpusTags') {
      throw const FormatException('Missing OpusTags packet on page 1');
    }
    final tagBd = ByteData.sublistView(tagBytes);
    var pos = 8;
    final vendorLen = tagBd.getUint32(pos, Endian.little);
    pos += 4;
    final vendor = utf8.decode(
      tagBytes.sublist(pos, pos + vendorLen),
      allowMalformed: true,
    );
    pos += vendorLen;

    final commentCount = tagBd.getUint32(pos, Endian.little);
    pos += 4;
    final comments = <MapEntry<String, String>>[];
    for (var i = 0; i < commentCount; i++) {
      if (pos + 4 > tagBytes.length) break;
      final len = tagBd.getUint32(pos, Endian.little);
      pos += 4;
      if (pos + len > tagBytes.length) break;
      final raw = utf8.decode(
        tagBytes.sublist(pos, pos + len),
        allowMalformed: true,
      );
      pos += len;
      final eq = raw.indexOf('=');
      if (eq > 0) {
        comments.add(MapEntry(raw.substring(0, eq), raw.substring(eq + 1)));
      }
    }

    // Duration from last valid granule position at 48 kHz Opus clock.
    var maxGranule = 0;
    for (var i = parsed.length - 1; i >= pageIdx; i--) {
      final g = parsed[i].$1.granulePosition;
      if (g > 0) {
        maxGranule = g;
        break;
      }
    }
    final pcmSamples = maxGranule > preSkip ? maxGranule - preSkip : 0;
    final durationMs = (pcmSamples * 1000) ~/ 48000;

    return OpusTagDocument(
      vendor: vendor,
      comments: comments,
      sampleRate: inputSampleRate > 0 ? inputSampleRate : 48000,
      channels: channels > 0 ? channels : 2,
      outputGainQ78: outputGainQ78,
      durationMs: durationMs,
    );
  }

  static OpusTagDocument readFile(File file) =>
      readBytes(file.readAsBytesSync());

  static Uint8List _encodeOpusTagsPacket(OpusTagDocument doc) {
    final builder = BytesBuilder(copy: false);
    builder.add(utf8.encode('OpusTags'));
    final vendorBytes = utf8.encode(doc.vendor);
    final headerBd = ByteData(4);
    headerBd.setUint32(0, vendorBytes.length, Endian.little);
    builder.add(headerBd.buffer.asUint8List());
    builder.add(vendorBytes);

    final countBd = ByteData(4);
    countBd.setUint32(0, doc.comments.length, Endian.little);
    builder.add(countBd.buffer.asUint8List());

    for (final entry in doc.comments) {
      final line = utf8.encode('${entry.key.toUpperCase()}=${entry.value}');
      final lenBd = ByteData(4);
      lenBd.setUint32(0, line.length, Endian.little);
      builder.add(lenBd.buffer.asUint8List());
      builder.add(line);
    }
    return builder.toBytes();
  }

  static Uint8List writeBytes(Uint8List originalBytes, OpusTagDocument newDoc) {
    final parsed = _parsePages(originalBytes);
    if (parsed.length < 2) {
      throw const FormatException('Not a valid Ogg Opus file');
    }
    final headPage = parsed[0].$1;
    final serial = headPage.serialNumber;

    // Locate where the original OpusTags packet ends.
    var audioStartPageIdx = 1;
    var packetDone = false;
    while (audioStartPageIdx < parsed.length && !packetDone) {
      final p = parsed[audioStartPageIdx].$1;
      for (final seg in p.segmentTable) {
        if (seg < 255) {
          packetDone = true;
          break;
        }
      }
      audioStartPageIdx++;
    }

    // Build segment lacing table for the new OpusTags packet.
    final tagPacket = _encodeOpusTagsPacket(newDoc);
    final segments = <int>[];
    var remaining = tagPacket.length;
    while (remaining >= 255) {
      segments.add(255);
      remaining -= 255;
    }
    segments.add(remaining); // Always ends with a value < 255 (even 0).

    final out = BytesBuilder(copy: false);
    // Page 0: OpusHead verbatim (seq 0)
    out.add(headPage.encodeWithSequence(0));

    // Page 1..K: OpusTags chunked at max 255 segments per Ogg page.
    var seq = 1;
    var segOffset = 0;
    var byteOffset = 0;
    while (segOffset < segments.length) {
      final endSeg = (segOffset + 255) < segments.length
          ? segOffset + 255
          : segments.length;
      final pageSegs = Uint8List.fromList(segments.sublist(segOffset, endSeg));
      var pageBodyLen = 0;
      for (final s in pageSegs) {
        pageBodyLen += s;
      }
      final isFirstTagPage = segOffset == 0;
      final isLastTagPage = endSeg == segments.length;
      final flag = isFirstTagPage ? 0x00 : 0x01;
      final granule = isLastTagPage ? 0 : -1;
      final body = Uint8List.sublistView(
        tagPacket,
        byteOffset,
        byteOffset + pageBodyLen,
      );
      final tagPage = _OggPage(
        headerTypeFlag: flag,
        granulePosition: granule,
        serialNumber: serial,
        sequenceNumber: seq,
        segmentTable: pageSegs,
        body: body,
      );
      out.add(tagPage.encodeWithSequence(seq));
      seq++;
      segOffset = endSeg;
      byteOffset += pageBodyLen;
    }

    // Remaining audio pages: renumber sequence and recompute CRC.
    for (var i = audioStartPageIdx; i < parsed.length; i++) {
      final audioPage = parsed[i].$1;
      out.add(audioPage.encodeWithSequence(seq));
      seq++;
    }
    return out.toBytes();
  }

  /// Atomically updates tags on [file] via temp file + rename.
  static void updateFile(
    File file,
    OpusTagDocument Function(OpusTagDocument current) transform,
  ) {
    final raw = file.readAsBytesSync();
    final current = readBytes(raw);
    final updated = transform(current);
    final encoded = writeBytes(raw, updated);
    final temp = File('${file.path}.sada.tmp');
    temp.writeAsBytesSync(encoded, flush: true);
    temp.renameSync(file.path);
  }
}
