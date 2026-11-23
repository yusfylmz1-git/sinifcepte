import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sinifcepte/features/bep/data/bep_egitsel_tani.dart';

/// Eğitsel tanı seçenekleri yönetmelik metnine karşı denetlenir.
///
/// Liste elle yazıldı; bu test onu yazandan bağımsız olarak
/// yönetmeliğin kendi metniyle (makineyle okunmuş Madde 4) karşılaştırır.
/// Her ad, metinde "`bent) ad:`" biçiminde, yani TANIM olarak geçmeli.
void main() {
  final metin = File('test/fixtures/ozel_egitim_yonetmeligi_madde4.txt')
      .readAsStringSync()
      .replaceAll(RegExp(r'\s+'), ' ');

  test('her tanı yönetmelikte, yazdığı bentte tanım olarak geçiyor', () {
    for (final t in bepEgitselTaniKaynakli) {
      final harf = RegExp(r'\(([a-zçğıöşü]+)\)$').firstMatch(t.bent)!.group(1);
      expect(metin.contains('$harf) ${t.ad}:'), isTrue,
          reason: '${t.ad} (${t.bent}) yönetmelik metninde tanım olarak yok');
    }
  });

  test('yönetmelikteki her "birey" kategorisi listede (şemsiye terim hariç)', () {
    // Bir kategori atlanırsa öğretmen kendi öğrencisininkini bulamaz.
    final tanimlar = RegExp(r' [a-zçğıöşü]{1,2}\) ([^:]{3,60} birey):')
        .allMatches(metin)
        .map((m) => m.group(1)!)
        .where((ad) => ad != 'Özel eğitim ihtiyacı olan birey')
        .toSet();
    expect(tanimlar, isNotEmpty);
    expect(bepEgitselTaniBankasi.toSet(), tanimlar);
  });

  test('yönetmelikte tanımlanmayanlar uydurulmadı', () {
    for (final yok in ['Özel öğrenme güçlüğü', 'Dikkat eksikliği', 'Süreğen hastalık']) {
      expect(metin.toLowerCase().contains(yok.toLowerCase()), isFalse,
          reason: 'metinde varmış; listeye alınabilir: $yok');
      expect(bepEgitselTaniBankasi.any((a) => a.contains(yok)), isFalse);
    }
  });
}
