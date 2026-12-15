import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sada_audio/core/audio/lyrics_parser.dart';
import 'package:sada_audio/core/security/secure_vault.dart';

void main() {
  group('LyricsParser', () {
    test('parses synced LRC, detects RTL, and resolves active line by timestamp',
        () {
      const lrc = '''
[ti:Morning Light]
[offset:0]
[00:01.00]First English line
[00:04.50]بِسْمِ اللَّهِ السَّلَامُ عَلَيْكُمْ
[00:08.250]Final chorus
''';
      final parsed = LyricsParser.parse(lrc);
      expect(parsed.isSynced, isTrue);
      expect(parsed.lines.length, equals(3));
      expect(parsed.lines[0].isRtl, isFalse);
      expect(parsed.lines[1].isRtl, isTrue);
      expect(parsed.activeIndexAt(500), equals(-1));
      expect(parsed.activeIndexAt(1500), equals(0));
      expect(parsed.activeIndexAt(5000), equals(1));
      expect(parsed.activeIndexAt(9000), equals(2));

      final shifted = LyricsParser.shiftAndSerialize(lrc, 500);
      final reparsed = LyricsParser.parse(shifted);
      expect(reparsed.lines.first.timestampMs, equals(1500));
    });
  });

  group('SecureVault', () {
    test('encrypts and decrypts secrets round-trip without storing plaintext',
        () async {
      final dir = await Directory.systemTemp.createTemp('sada_vault_test_');
      try {
        final vault = SecureVault(dir);
        await vault.write('r2_secret', 'super-secret-r2-token-123');
        expect(
          await vault.read('r2_secret'),
          equals('super-secret-r2-token-123'),
        );

        final rawJson =
            await File('${dir.path}/sada_vault.json').readAsString();
        expect(rawJson, isNot(contains('super-secret-r2-token-123')));

        await vault.delete('r2_secret');
        expect(await vault.read('r2_secret'), isNull);
      } finally {
        await dir.delete(recursive: true);
      }
    });
  });
}
