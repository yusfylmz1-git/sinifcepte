import 'package:flutter_test/flutter_test.dart';

import 'package:sinifcepte/features/classes/data/mezuniyet.dart';
import 'package:sinifcepte/data/models/class_model.dart';
import 'package:sinifcepte/features/parent_portal/data/repositories/cloud_token_repository.dart';
import 'package:sinifcepte/features/parent_portal/data/services/bag_kapanis_metni.dart';

/// Mezuniyet ve nakil (A3, 22 Aralık 2026).
///
/// Kullanıcı kararları: bağ kapanınca veliye SEBEBİYLE bilgi; yıl sonu
/// atlatmada mezun sınıf atlatılmaz, kapanır (okul türüne göre 4/8/12
/// işaretli gelir).
void main() {
  group('velinin "bağlantı kapandı" metni sebebi söyler (V9)', () {
    test('KRITIK: mezun, nakil, silindi, kaldırıldı ayrı ayrı', () {
      expect(bagKapanisMetni([(ad: 'Yusuf Emre', sebep: BagKapanisSebebi.mezun)]), contains('Yusuf Emre mezun oldu'));
      expect(bagKapanisMetni([(ad: 'Yusuf Emre', sebep: BagKapanisSebebi.nakil)]), contains('okulundan ayrıldı'));
      expect(bagKapanisMetni([(ad: 'Ece', sebep: BagKapanisSebebi.subeDegisti)]),
          allOf(contains('başka bir şubeye geçti'), contains('Yeni sınıf öğretmeninden')));
      expect(BagKapanisSebebi.coz('sube'), BagKapanisSebebi.subeDegisti);
      expect(bagKapanisMetni([(ad: 'Ece', sebep: BagKapanisSebebi.tayin)]),
          allOf(contains('başka bir okula atandı'), contains('Yeni sınıf öğretmeninden')));
      expect(BagKapanisSebebi.coz('tayin'), BagKapanisSebebi.tayin);
      expect(bagKapanisMetni([(ad: 'Ece', sebep: BagKapanisSebebi.silindi)]), contains('öğrenci kaydı öğretmen tarafından silindi'));
      expect(bagKapanisMetni([(ad: 'Ece', sebep: BagKapanisSebebi.kaldirildi)]), contains('Öğretmen, Ece için bağlantınızı kaldırdı'));
    });

    test('KRITIK (Ö10): devirde taşınan ve taşınamayan veliye ayrı metin', () {
      expect(bagKapanisMetni([(ad: 'Ali', sebep: BagKapanisSebebi.devredildi)]),
          allOf(contains('sınıf öğretmeni değişti'), contains('yeni öğretmeniyle yazışabilirsiniz')));
      expect(bagKapanisMetni([(ad: 'Can', sebep: BagKapanisSebebi.devirKapandi)]),
          allOf(contains('taşınamadı'), contains('referans kodu isteyin')));
      // Fonksiyonun yazdığı kodlar (functions/devir.js) çözülür.
      expect(BagKapanisSebebi.coz('devir'), BagKapanisSebebi.devredildi);
      expect(BagKapanisSebebi.coz('devir_kapandi'), BagKapanisSebebi.devirKapandi);
    });

    test('sebep bilinmiyorsa genel metin; mezun metni genel metni içermez', () {
      final genel = bagKapanisMetni([(ad: 'Ali', sebep: null)]);
      expect(genel, contains('Ali için bağlantınız artık geçerli değil'));
      expect(bagKapanisMetni([(ad: 'Ali', sebep: BagKapanisSebebi.mezun)]), isNot(contains('geçerli değil')));
    });

    test('aynı sebepteki çocuklar tek paragrafta, farklı sebepler ayrı', () {
      final m = bagKapanisMetni([
        (ad: 'Yusuf Emre', sebep: BagKapanisSebebi.mezun),
        (ad: 'Abdullatif', sebep: BagKapanisSebebi.mezun),
        (ad: 'Ece', sebep: BagKapanisSebebi.nakil),
      ]);
      expect(m, contains('Yusuf Emre ve Abdullatif mezun oldu'));
      expect(m.split('\n\n'), hasLength(2));
    });
  });

  group('mezun sınıf okul türünden', () {
    test('KRITIK: ilkokul 4, ortaokul 8 (imam hatip dahil), lise 12', () {
      expect(mezuniyetSinifi('İlkokul'), 4);
      expect(mezuniyetSinifi('Ortaokul'), 8);
      expect(mezuniyetSinifi('İmam Hatip Ortaokulu'), 8);
      expect(mezuniyetSinifi('Anadolu Lisesi'), 12);
      expect(mezuniyetSinifi('Anadolu İmam Hatip Lisesi'), 12);
      expect(mezuniyetSinifi('Mesleki ve Teknik Anadolu Lisesi'), 12);
    });

    test('tür bilinmiyorsa hiçbiri işaretli gelmez (öğretmen seçer)', () {
      expect(mezuniyetSinifi(null), isNull);
      expect(mezuniyetSinifi(''), isNull);
      expect(mezuniyetSinifi('Diğer'), isNull);
      expect(mezuniyetSinifi('Anaokulu'), isNull);
    });

    test('ortaokulda yalnız 8. sınıflar işaretli gelir', () {
      const siniflar = [
        ClassModel(id: 1, name: '8-A', subject: 'T', academicYear: '2026-2027'),
        ClassModel(id: 2, name: '7-B', subject: 'T', academicYear: '2026-2027'),
        ClassModel(id: 3, name: '8-C', subject: 'T', academicYear: '2026-2027'),
        ClassModel(id: 4, name: 'Seçmeli', subject: 'T', academicYear: '2026-2027'),
      ];
      expect(varsayilanMezunlar(siniflar, 'Ortaokul'), {1, 3});
      expect(varsayilanMezunlar(siniflar, null), isEmpty);
    });
  });

  test('KRITIK A5: yeniden eşleştirmede (tasindi) veli hiçbir şey görmez; öteki sebepler söylenir', () {
    expect(veliyeSoylenir(BagKapanisSebebi.tasindi), isFalse, reason: 'kullanıcı kararı: veli pencere görmez');
    for (final s in BagKapanisSebebi.values.where((s) => s != BagKapanisSebebi.tasindi)) {
      expect(veliyeSoylenir(s), isTrue, reason: s.name);
    }
    expect(veliyeSoylenir(null), isTrue, reason: 'sebep bilinmiyorsa genel uyarı');
    expect(BagKapanisSebebi.coz('tasindi'), BagKapanisSebebi.tasindi, reason: 'fonksiyonun yazdığı kod');
  });
}
