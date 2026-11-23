import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sinifcepte/core/cloud/bulut_hatasi.dart';

/// 23 Kasım 2026: veli interneti açıkken "İnternet bağlantınızı kontrol
/// edin" gördü; gerçek sebep kuralın reddiydi. Bu testler her hatanın
/// kendi adıyla söylenmesini, "internet"in yalnız gerçekten sunucuya
/// ulaşılamadığında geçmesini şart koşar.
void main() {
  FirebaseException fb(String kod) =>
      FirebaseException(plugin: 'cloud_firestore', code: kod);

  test('Firestore hata kodları doğru türe çevrilir', () {
    expect(BulutHatasi.siniflandir(fb('permission-denied')), BulutHatasi.izin);
    expect(BulutHatasi.siniflandir(fb('unauthenticated')), BulutHatasi.oturum);
    expect(BulutHatasi.siniflandir(fb('unavailable')), BulutHatasi.ulasilamadi);
    expect(BulutHatasi.siniflandir(fb('deadline-exceeded')), BulutHatasi.zamanAsimi);
    expect(BulutHatasi.siniflandir(fb('failed-precondition')), BulutHatasi.sunucu);
    expect(BulutHatasi.siniflandir(TimeoutException('x')), BulutHatasi.zamanAsimi);
    expect(BulutHatasi.siniflandir(StateError('x')), BulutHatasi.bilinmiyor);
    expect(
      BulutHatasi.siniflandir(const BulutIstisnasi(BulutHatasi.izin)),
      BulutHatasi.izin,
    );
  });

  test('"internet" yalnız sunucuya ulaşılamadığında söylenir', () {
    for (final h in BulutHatasi.values) {
      final m = h.metin('Mesaj gönderilemedi').toLowerCase();
      if (h == BulutHatasi.ulasilamadi) {
        expect(m, contains('internet'));
      } else {
        expect(m, isNot(contains('internet')), reason: h.name);
      }
    }
  });

  test('her metin eylemi ve kısa kodu taşır', () {
    final kodlar = <String>{};
    for (final h in BulutHatasi.values) {
      final m = h.metin('Mesaj gönderilemedi');
      expect(m, startsWith('Mesaj gönderilemedi. '));
      expect(m, endsWith('(Kod: ${h.kod})'));
      kodlar.add(h.kod);
    }
    expect(kodlar.length, BulutHatasi.values.length, reason: 'kodlar benzersiz');
  });
}
