import 'dart:async';
import 'dart:io';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sinifcepte/core/cloud/bulut_hatasi.dart';
import 'package:sinifcepte/core/support/hata_metni.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Ekrana çıkan hata cümlesi (25 Aralık 2026).
///
/// 52 yerde ekrana "Hata: DatabaseException(UNIQUE constraint failed...)"
/// gibi ham metin basılıyordu. [hataMetni] bunun yerine "ne olmadı + neden +
/// kısa kod" verir; ham metin ekrana hiç çıkmaz.
void main() {
  sqfliteFfiInit();

  Future<Object> gercekVeritabaniHatasi(String sql) async {
    final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    try {
      await db.execute('CREATE TABLE t (no INTEGER UNIQUE)');
      await db.insert('t', {'no': 1});
      await db.rawQuery(sql);
      fail('hata bekleniyordu');
    } catch (e) {
      return e;
    } finally {
      await db.close();
    }
  }

  group('telefondaki hatalar', () {
    test('KRITIK: aynı kayıt (gerçek UNIQUE hatası) anlaşılır cümleye döner', () async {
      final e = await gercekVeritabaniHatasi('INSERT INTO t (no) VALUES (1)');
      final m = hataMetni('Öğrenci güncellenemedi', e);
      expect(m, 'Öğrenci güncellenemedi. Aynı kayıt zaten var. (Kod: KAYIT)');
      expect(m, isNot(contains('UNIQUE')));
    });

    test('başka veritabanı hatası VT kodunu alır, SQL metni sızmaz', () async {
      final e = await gercekVeritabaniHatasi('SELECT * FROM olmayan_tablo');
      final m = hataMetni('Sınıflar yüklenemedi', e);
      expect(m, startsWith('Sınıflar yüklenemedi. '));
      expect(m, endsWith('(Kod: VT)'));
      expect(m, isNot(contains('olmayan_tablo')));
    });

    test('yer kalmadı: ENOSPC (28) YER, başka dosya hatası DOSYA', () {
      const dolu = FileSystemException('yazılamadı', '/x', OSError('No space left on device', 28));
      expect(hataMetni('Kaydedilemedi', dolu), endsWith('(Kod: YER)'));
      const yok = FileSystemException('açılamadı', '/x', OSError('No such file', 2));
      expect(hataMetni('Dosya okunamadı', yok), endsWith('(Kod: DOSYA)'));
    });

    test('biçim, telefon özelliği ve bilinmeyen hata ayrılır', () {
      expect(hataMetni('PDF okunamadı', const FormatException('bad')), 'PDF okunamadı. Dosyanın biçimi tanınmadı. (Kod: BICIM)');
      expect(hataMetni('Paylaşılamadı', PlatformException(code: 'x', message: 'Share failed')), endsWith('(Kod: TELEFON)'));
      final m = hataMetni('Silinemedi', StateError('Bad state: kapalı'));
      expect(m, endsWith('(Kod: BILINMIYOR)'));
      expect(m, isNot(contains('Bad state')));
    });
  });

  group('bulut hataları BulutHatasi biçimini korur', () {
    test('kural reddi, zaman aşımı ve uygulama sınırı kendi kodlarını alır', () {
      expect(
        hataMetni('Bağlantı kurulamadı', FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied')),
        BulutHatasi.izin.metin('Bağlantı kurulamadı'),
      );
      expect(hataMetni('Bilgiler yüklenemedi', TimeoutException('yavaş')), endsWith('(Kod: ZAMAN)'));
      expect(hataMetni('Gönderilemedi', const BulutIstisnasi(BulutHatasi.sinir)), endsWith('(Kod: SINIR)'));
    });

    test('KRITIK: veli ekranı internet varken "internet yok" demez', () {
      // 23 Kasım dersinin aynısı: kural reddi "internet" diye yansımamalı.
      final m = hataMetni('Bilgiler yüklenemedi', FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied'));
      expect(m, isNot(contains('internet')));
      final ag = hataMetni('Bilgiler yüklenemedi', FirebaseException(plugin: 'cloud_firestore', code: 'unavailable'));
      expect(ag, contains('internet'));
    });
  });
}
