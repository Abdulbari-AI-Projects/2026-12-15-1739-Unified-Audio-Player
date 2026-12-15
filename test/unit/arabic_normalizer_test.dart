import 'package:flutter_test/flutter_test.dart';
import 'package:sada_audio/core/database/arabic_normalizer.dart';

void main() {
  group('ArabicNormalizer', () {
    test('strips tashkeel, tatweel and normalizes alef/teh/ya', () {
      expect(
        ArabicNormalizer.normalize('مَشَـارِي الْعَفَاسِيّ'),
        equals('مشاري العفاسي'),
      );
      expect(
        ArabicNormalizer.normalize('إِبْرَاهِيمُ وَأَحْمَدُ آلْـعَلِيّ'),
        equals('ابراهيم واحمد العلي'),
      );
      expect(
        ArabicNormalizer.normalize('القَاهِرَةُ الْمُضِيئَةُ ١٤٤٨'),
        equals('القاهره المضييه 1448'),
      );
    });

    test('folds Latin diacritics and case', () {
      expect(
        ArabicNormalizer.normalize('Café del Mar — Étude № 4'),
        equals('cafe del mar — etude № 4'),
      );
    });

    test('builds safe FTS5 prefix query', () {
      expect(
        ArabicNormalizer.buildFtsQuery('مَشَارِي "العفاسي": *'),
        equals('"مشاري"* "العفاسي"*'),
      );
      expect(ArabicNormalizer.buildFtsQuery('   '), isEmpty);
    });

    test('detects RTL vs LTR script accurately', () {
      expect(ArabicNormalizer.isRtlText('أنشودة الفجر الجميل'), isTrue);
      expect(ArabicNormalizer.isRtlText('Midnight Acoustics'), isFalse);
      expect(ArabicNormalizer.isRtlText('صدى Sada'), isFalse); // equal count 3 rtl vs 4 ltr
      expect(ArabicNormalizer.isRtlText('أهلاً يا صديقي Sada'), isTrue);
    });
  });
}
