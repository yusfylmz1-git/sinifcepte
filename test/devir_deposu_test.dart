import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:sinifcepte/data/models/student_model.dart';
import 'package:sinifcepte/features/parent_portal/data/repositories/devir_deposu.dart';

/// Sınıf devri (Ö10, 22 Aralık 2026): sınıf öğretmeni değişince veliler
/// yeni öğretmene taşınır. Eşleştirme yeni öğretmenin telefonunda yapılır;
/// öğrenci listesi buluta gönderilmez. Fonksiyon: `functions/devir.js`.
void main() {
  test('KRITIK: kod özeti fonksiyondakiyle aynı (devir.test.js aynı sabiti bekler)', () {
    expect(DevirDeposu.ozet('k7m2-9qpx'), '92a59b0f990b00e453130344243ee5bfaa32e576e2a9b129688c0bd1789a0a35');
    expect(DevirDeposu.ozet('K7M2 9QPX'), DevirDeposu.ozet('k7m29qpx'));
  });

  test('kod XXXX-XXXX, karışan harfler yok (0/O, 1/I/L)', () {
    final r = Random(3);
    for (var i = 0; i < 500; i++) {
      final k = DevirDeposu.yeniKod(r);
      expect(k, matches(RegExp(r'^[A-HJKMNP-Z2-9]{4}-[A-HJKMNP-Z2-9]{4}$')));
    }
    expect(DevirDeposu.duzle('k7m2 - 9qpx'), 'K7M29QPX');
  });

  group('telefonda eşleştirme', () {
    StudentModel ogr(int id, int no, String ad, String soyad) =>
        StudentModel(id: id, classId: 1, schoolNumber: no, firstName: ad, lastName: soyad);
    DevirOgrencisi eski(int no, String ad) =>
        DevirOgrencisi(eskiOgrenci: 'stu_e_$no', okulNo: no, ad: ad, veliSayisi: 1);

    test('KRITIK: okul no + soyadı tutan eşleşir; Türkçe harf ve büyük-küçük fark etmez', () {
      final s = devirEslestir(
        [eski(452, 'Ali KAYA'), eski(453, 'İrem ŞAHİN'), eski(454, 'Can ÖZ')],
        [ogr(1, 452, 'Ali', 'Kaya'), ogr(2, 453, 'irem', 'şahin'), ogr(3, 999, 'Can', 'ÖZ')],
      );
      expect([for (final e in s.eslesen) e.yeni.id], [1, 2]);
      expect([for (final e in s.eslesmeyen) e.okulNo], [454], reason: 'Can yeni listede yok (nakil)');
    });

    test('KRITIK: numara tutup soyadı tutmazsa eşleşmez (yanlış numara başka çocuğa gitmesin)', () {
      final s = devirEslestir([eski(452, 'Ali KAYA')], [ogr(1, 452, 'Mehmet', 'DEMİR')]);
      expect(s.eslesen, isEmpty);
      expect(s.eslesmeyen, hasLength(1));
    });

    test('iki adlı ve iki soyadlı öğrenciler eşleşir; numarası 0 olan eşleşmez', () {
      final s = devirEslestir(
        [eski(10, 'Yusuf Emre AKBAY'), eski(11, 'Elif KARA DEMİR'), eski(0, 'Numarasız')],
        [ogr(1, 10, 'Yusuf Emre', 'AKBAY'), ogr(2, 11, 'Elif', 'Kara Demir'), ogr(3, 0, 'Numarasız', 'X')],
      );
      expect([for (final e in s.eslesen) e.yeni.id], [1, 2]);
      expect([for (final e in s.eslesmeyen) e.ad], ['Numarasız']);
    });

    test('bir yeni öğrenci iki eski öğrenciye verilmez', () {
      final s = devirEslestir([eski(5, 'Ali KAYA'), eski(5, 'Ali KAYA')], [ogr(1, 5, 'Ali', 'KAYA')]);
      expect(s.eslesen, hasLength(1));
      expect(s.eslesmeyen, hasLength(1));
    });
  });

  group('fonksiyon çağrısı', () {
    DevirDeposu depo(http.Client c) =>
        DevirDeposu(istemci: c, kimlikJetonu: () async => 'jeton', projeKimligi: 'proje');

    test('önizleme yanıtı okunur; istek doğru adrese, jetonla, düzlenmiş kodla gider', () async {
      late http.Request giden;
      final c = MockClient((r) async {
        giden = r;
        return http.Response(
          jsonEncode({
            'result': {
              'sinifAdi': '5-A',
              'eskiOgretmen': 'Ayşe Öğretmen',
              'ogrenciler': [
                {'eskiOgrenci': 'stu_e_1', 'okulNo': 452, 'ad': 'Ali KAYA', 'veliSayisi': 2},
              ],
            },
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      final s = await depo(c).onizle('k7m2-9qpx');
      expect(giden.url.toString(), 'https://europe-west1-proje.cloudfunctions.net/devirOnizle');
      expect(giden.headers['Authorization'], 'Bearer jeton');
      expect(jsonDecode(giden.body), {
        'data': {'kod': 'K7M29QPX'},
      });
      expect(s.hata, isNull);
      expect(s.veri!.eskiOgretmen, 'Ayşe Öğretmen');
      expect(s.veri!.ogrenciler.single.veliSayisi, 2);
    });

    test('KRITIK: sunucunun hata kodu öğretmene anlaşılır metin olur', () async {
      final c = MockClient((r) async => http.Response(
            jsonEncode({
              'error': {
                'status': 'FAILED_PRECONDITION',
                'message': 'x',
                'details': {'kod': 'farkli-okul'},
              },
            }),
            400,
          ));
      final s = await depo(c).onizle('K7M2-9QPX');
      expect(s.veri, isNull);
      expect(s.hata, contains('aynı okulun'));
    });

    test('uygulama yalnız eşleşen çiftleri gönderir; sonuç okunur', () async {
      late Map<String, dynamic> govde;
      final c = MockClient((r) async {
        govde = jsonDecode(r.body) as Map<String, dynamic>;
        return http.Response(jsonEncode({'result': {'tasinan': 3, 'ogrenci': 2, 'kapanan': 1, 'kod': 2}}), 200);
      });
      final s = await depo(c).uygula(
        kod: 'K7M2-9QPX',
        yeniSinif: 'cls_y_r1',
        yeniSinifAdi: '6-A',
        eslesmeler: [(eski: 'stu_e_1', yeni: 'stu_y_r1')],
      );
      expect(govde['data'], {
        'kod': 'K7M29QPX',
        'yeniSinif': 'cls_y_r1',
        'yeniSinifAdi': '6-A',
        'eslesmeler': [
          {'eski': 'stu_e_1', 'yeni': 'stu_y_r1'},
        ],
      });
      expect(s.veri!.tasinan, 3);
      expect(s.veri!.kapanan, 1);
    });

    test('oturum yoksa sunucuya gidilmez', () async {
      var cagrildi = false;
      final d = DevirDeposu(
        istemci: MockClient((r) async {
          cagrildi = true;
          return http.Response('{}', 200);
        }),
        kimlikJetonu: () async => null,
        projeKimligi: 'proje',
      );
      final s = await d.onizle('K7M2-9QPX');
      expect(s.hata, contains('Google ile giriş'));
      expect(cagrildi, isFalse);
    });
  });
}
