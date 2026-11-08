import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:sinifcepte/core/config/app_config.dart';
import 'package:sinifcepte/core/database/database_helper.dart';
import 'package:sinifcepte/core/storage/prefs_service.dart';

/// Paket değişince öğretmenin haftalık notları ve favorileri kaybolmamalı.
///
/// ## Neden bu test var
/// Not ve favoriler dersi (sınıf, ders kodu, yayınevi) ile tutuyor. Kasım
/// 2026 paketinde 34 dersin yayınevi alanı değişti (Fıkıh 10: "" →
/// "Anadolu İmam Hatip Lisesi"; Görgü Kuralları: "" → "I. Düzey" /
/// "II. Düzey"). Eski anahtarla açılan ders boş geliyor (yalnız takvimin
/// 40. hafta kartı), o derse yazılmış notlar görünmez oluyordu.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  AppConfig.testDbNameOverride = 'kazanim_paket_tasima_test.db';
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  final yayinevleri = <String, Set<String>>{
    '10|FIKIH': {'Anadolu İmam Hatip Lisesi'},
    '5|BILISIM': {''},
    '6|GORGU_KURALLARI_VE_NEZAK': {'I. Düzey', 'II. Düzey'},
    '9|BIYOLOJI': {'Anadolu Lisesi', 'Fen Lisesi'},
  };

  group('Ders anahtari esleme', () {
    test('Tek karsiligi olan ders yeni yayinevine tasinir', () {
      expect(DatabaseHelper.yeniYayinevi(yayinevleri, 10, 'FIKIH', ''), 'Anadolu İmam Hatip Lisesi');
    });

    test('Anahtari degismeyen derse dokunulmaz ("MEB Yayinlari" = bos)', () {
      expect(DatabaseHelper.yeniYayinevi(yayinevleri, 5, 'BILISIM', ''), isNull);
      expect(DatabaseHelper.yeniYayinevi(yayinevleri, 5, 'BILISIM', 'MEB Yayınları'), isNull);
      expect(DatabaseHelper.yeniYayinevi(yayinevleri, 9, 'BIYOLOJI', 'Fen Lisesi'), isNull);
    });

    test('Duzeylere bolunen derste hangisi oldugu bilinmez: dokunulmaz', () {
      expect(DatabaseHelper.yeniYayinevi(yayinevleri, 6, 'GORGU_KURALLARI_VE_NEZAK', ''), isNull);
    });

    test('Pakette olmayan ders: dokunulmaz', () {
      expect(DatabaseHelper.yeniYayinevi(yayinevleri, 7, 'ALMANCA', ''), isNull);
    });

    test('Favori anahtari: alt cizgili kod, eski yayinevi, bolunen ders', () {
      String f(String a) => DatabaseHelper.favoriAnahtariniUyarla(a, yayinevleri);
      expect(f('10_FIKIH_'), '10_FIKIH_Anadolu İmam Hatip Lisesi');
      expect(f('5_BILISIM_MEB Yayınları'), '5_BILISIM_');
      expect(f('5_BILISIM_'), '5_BILISIM_');
      expect(f('6_GORGU_KURALLARI_VE_NEZAK_'), '6_GORGU_KURALLARI_VE_NEZAK_');
      expect(f('9_BIYOLOJI_Fen Lisesi'), '9_BIYOLOJI_Fen Lisesi');
      expect(f('7_ALMANCA_'), '7_ALMANCA_');
      expect(f('bozuk'), 'bozuk');
    });
  });

  group('Paket yenilenince', () {
    setUp(() async {
      await DatabaseHelper.instance.resetForTests();
    });

    test('KRITIK: eski anahtarli not ve favori yeni pakette bulunur', () async {
      final h = DatabaseHelper.instance;
      await h.seedCurriculumOutcomesFromAssets();
      final db = await h.database;

      // Yeni pakette Fıkıh 10 yalnız AİHL yayınevli olmalı (kurgu şartı).
      final fikih = await db.rawQuery(
          "SELECT DISTINCT COALESCE(publisher, '') p FROM curriculum_outcomes "
          "WHERE grade_level = 10 AND subject_code = 'FIKIH'");
      expect(fikih.map((r) => r['p']).toList(), ['Anadolu İmam Hatip Lisesi'],
          reason: 'kurgu: paket değişti, test yeniden kurulmalı');

      // Telefondaki durum: eski paketin anahtarıyla yazılmış not ve favori.
      await db.insert('outcome_notes', {
        'grade': 10,
        'subject_code': 'FIKIH',
        'publisher': '',
        'week_number': 3,
        'note_text': 'Eski paketle yazılmış not',
        'updated_at': '2026-10-01T10:00:00',
      });
      SharedPreferences.setMockInitialValues({
        DatabaseHelper.kazanimFavoriAnahtari: ['10_FIKIH_', '5_BILISIM_'],
      });
      PrefsService.resetCache();
      await h.syncMetadataVersionGuncelle('curriculum_asset_version', 1);

      await h.seedCurriculumOutcomesFromAssets();

      final not = await h.getOutcomeNote(
          grade: 10, subjectCode: 'FIKIH', publisher: 'Anadolu İmam Hatip Lisesi', weekNumber: 3);
      expect(not, 'Eski paketle yazılmış not');
      final prefs = await PrefsService.instance();
      expect(prefs!.getStringList(DatabaseHelper.kazanimFavoriAnahtari)!.toSet(),
          {'10_FIKIH_Anadolu İmam Hatip Lisesi', '5_BILISIM_'});
    }, timeout: const Timeout(Duration(minutes: 3)));
  });
}
