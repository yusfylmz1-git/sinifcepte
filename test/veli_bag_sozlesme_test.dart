import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sinifcepte/features/parent_portal/data/repositories/cloud_token_repository.dart';

/// Uygulama ↔ bulut kuralı sözleşmesi: veli bağlanırken giden yazımlar.
///
/// ## Neden var
///
/// Kural testleri (`test_rules`) kendi elle yazdığı belgeyi gönderiyor,
/// Dart testleri de buluta hiç gitmiyordu. Aradaki tel biçimi hiç
/// sınanmadı: uygulama bağ belgesine `codeHash` yazmıyordu, kural ise
/// onu şart koşuyordu. Sonuç (23 Kasım 2026): veli kodu girince bağ
/// buluta yazılamıyor, öğretmen veliyi görmüyor, mesaj reddediliyor.
///
/// Bu test uygulamanın ÜRETTİĞİ yazımları
/// `test_rules/fixtures/veli_bag_yazimlari.json` dosyasıyla karşılaştırır;
/// kural testi aynı dosyayı kural motoruna verir. Biri değişip öteki
/// değişmezse iki taraftan biri kırılır.
///
/// Dosyayı yenilemek: `GUNCELLE=1 flutter test test/veli_bag_sozlesme_test.dart`
void main() {
  // Kural testindeki sabitlerle aynı (test_rules/rules.test.mjs).
  const ogretmen = 'teacherAhmet';
  const veli1 = 'parentAyse';
  const veli2 = 'parentFatma';
  const sinif = 'cls_${ogretmen}_7';
  const ogrenci = 'stu_${ogretmen}_42';
  final kod = 'b' * 64;
  final simdi = DateTime.utc(2026, 11, 23, 12);

  CloudTokenLookup token(int bagliVeli) => CloudTokenLookup(
        found: true,
        classCloudId: sinif,
        studentCloudId: ogrenci,
        teacherUid: ogretmen,
        schoolId: '999999',
        schoolName: 'Deneme Ortaokulu',
        className: '7-A',
        studentName: 'Ali YILMAZ',
        secondFactorHash: 'c' * 64,
        expiresAt: DateTime.utc(2099, 12, 31),
        linkedParentCount: bagliVeli,
        maxLinkedParents: 2,
      );

  List<Map<String, dynamic>> yazimlar(String veli, int bagliVeli) => [
        for (final e in CloudTokenRepository.veliBagYazimlari(
          parentUid: veli,
          parentName: 'Ayşe YILMAZ',
          relation: 'Anne',
          token: token(bagliVeli),
          codeHash: kod,
          studentNumber: 42,
          simdi: simdi,
        ).entries)
          {'yol': e.key, 'veri': e.value},
      ];

  // Aynı velinin aynı sınıftaki İKİNCİ çocuğu (1 Aralık 2026): erişim
  // kaydı zaten var, yazılmaz.
  const ogrenci2 = 'stu_${ogretmen}_43';
  final kod2 = 'd' * 64;
  List<Map<String, dynamic>> ikinciCocuk() => [
        for (final e in CloudTokenRepository.veliBagYazimlari(
          parentUid: veli1,
          parentName: 'Ayşe YILMAZ',
          relation: 'Anne',
          token: CloudTokenLookup(
            found: true,
            classCloudId: sinif,
            studentCloudId: ogrenci2,
            teacherUid: ogretmen,
            schoolId: '999999',
            schoolName: 'Deneme Ortaokulu',
            className: '7-A',
            studentName: 'Ece YILMAZ',
            secondFactorHash: 'c' * 64,
            expiresAt: DateTime.utc(2099, 12, 31),
            linkedParentCount: 0,
            maxLinkedParents: 2,
          ),
          codeHash: kod2,
          studentNumber: 43,
          simdi: simdi,
          erisimVar: true,
        ).entries)
          {'yol': e.key, 'veri': e.value},
      ];

  // Kalıcı rastgele bulut anahtarı (A1, 1 Aralık 2026): yeni sınıf ve
  // öğrenciler `r…` anahtarlı kimlik alır. Kurallar yalnız `cls_{uid}_`
  // önekine bakar; bu senaryo aynı yazımların rastgele kimlikle de
  // geçtiğini gerçek kurallarla sınar.
  const sinifR = 'cls_${ogretmen}_rk3m9q2x7v1pz';
  const ogrenciR = 'stu_${ogretmen}_r8w2n5c0j4hyt';
  final kodR = 'e' * 64;
  List<Map<String, dynamic>> rastgele() => [
        for (final e in CloudTokenRepository.veliBagYazimlari(
          parentUid: veli1,
          parentName: 'Ayşe YILMAZ',
          relation: 'Anne',
          token: CloudTokenLookup(
            found: true,
            classCloudId: sinifR,
            studentCloudId: ogrenciR,
            teacherUid: ogretmen,
            schoolId: '999999',
            schoolName: 'Deneme Ortaokulu',
            className: '8-C',
            studentName: 'Deniz YILMAZ',
            secondFactorHash: 'c' * 64,
            expiresAt: DateTime.utc(2099, 12, 31),
            linkedParentCount: 0,
            maxLinkedParents: 2,
          ),
          codeHash: kodR,
          studentNumber: 12,
          simdi: simdi,
        ).entries)
          {'yol': e.key, 'veri': e.value},
      ];

  test('veli bağlantı yazımları kural testindeki dosyayla aynı', () {
    final uretilen = {
      'aciklama': 'test/veli_bag_sozlesme_test.dart uretir; elle degistirme.',
      'kod': kod,
      'token': {
        'classCloudId': sinif,
        'studentCloudId': ogrenci,
        'teacherUid': ogretmen,
        'status': 'active',
        'linkedParentCount': 0,
        'maxLinkedParents': 2,
      },
      'senaryolar': [
        {'ad': 'ilk veli', 'veli': veli1, 'yazimlar': yazimlar(veli1, 0)},
        {'ad': 'ikinci veli', 'veli': veli2, 'yazimlar': yazimlar(veli2, 1)},
      ],
      'ikinciCocuk': {
        'kod': kod2,
        'token': {
          'classCloudId': sinif,
          'studentCloudId': ogrenci2,
          'teacherUid': ogretmen,
          'status': 'active',
          'linkedParentCount': 0,
          'maxLinkedParents': 2,
        },
        'veli': veli1,
        'yazimlar': ikinciCocuk(),
      },
      'rastgeleAnahtar': {
        'kod': kodR,
        'token': {
          'classCloudId': sinifR,
          'studentCloudId': ogrenciR,
          'teacherUid': ogretmen,
          'status': 'active',
          'linkedParentCount': 0,
          'maxLinkedParents': 2,
        },
        'veli': veli1,
        'yazimlar': rastgele(),
      },
    };
    final metin = '${const JsonEncoder.withIndent('  ').convert(uretilen)}\n';
    final dosya = File('test_rules/fixtures/veli_bag_yazimlari.json');

    if (Platform.environment['GUNCELLE'] == '1') {
      dosya.parent.createSync(recursive: true);
      dosya.writeAsStringSync(metin);
    }
    expect(dosya.existsSync(), isTrue,
        reason: 'Dosya yok: GUNCELLE=1 ile üretip kural testini çalıştırın.');
    expect(dosya.readAsStringSync().replaceAll('\r\n', '\n'), metin,
        reason: 'Uygulamanın bağ yazımı değişti. GUNCELLE=1 ile dosyayı '
            'yenileyin ve kural testini (test_rules) yeniden çalıştırın.');
  });
}
