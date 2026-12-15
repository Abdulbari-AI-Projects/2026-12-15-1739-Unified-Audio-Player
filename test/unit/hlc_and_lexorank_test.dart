import 'package:flutter_test/flutter_test.dart';
import 'package:sada_audio/core/sync/hlc.dart';
import 'package:sada_audio/core/sync/lexorank.dart';

void main() {
  group('HlcClock & HlcTimestamp', () {
    test('remains monotonic even if local wall clock moves backwards', () {
      var now = 1000000;
      final clock = HlcClock(
        deviceId: 'win-1',
        nowMsProvider: () => now,
      );
      final t1 = clock.tick();
      now = 999000; // wall clock drifted backwards
      final t2 = clock.tick();
      expect(t2.compareTo(t1), greaterThan(0));
      expect(t2.encode().compareTo(t1.encode()), greaterThan(0));

      // Receiving a future remote clock advances local HLC ahead of remote
      final remote = const HlcTimestamp(
        physicalMs: 2000000,
        counter: 3,
        deviceId: 'android-1',
      );
      final t3 = clock.receive(remote.encode());
      expect(t3.compareTo(remote), greaterThan(0));
    });
  });

  group('LexoRank', () {
    test('maintains strict ascending order across 200 sequential & midpoint inserts',
        () {
      final ranks = <String>[LexoRank.initialRank];
      for (var i = 0; i < 60; i++) {
        ranks.add(LexoRank.after(ranks.last));
      }
      for (var i = 0; i < 60; i++) {
        ranks.insert(0, LexoRank.before(ranks.first));
      }
      for (var i = 0; i < 80; i++) {
        final mid = ranks.length ~/ 2;
        final inserted = LexoRank.between(ranks[mid - 1], ranks[mid]);
        ranks.insert(mid, inserted);
      }

      for (var i = 1; i < ranks.length; i++) {
        expect(
          ranks[i - 1].compareTo(ranks[i]),
          lessThan(0),
          reason: '${ranks[i - 1]} should sort strictly before ${ranks[i]}',
        );
      }
    });
  });
}
