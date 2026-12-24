import 'dart:async';
import 'dart:io';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:sqflite/sqflite.dart';

import '../cloud/bulut_hatasi.dart';

/// Öğretmene gösterilecek hata cümlesi: "[eylem]. [sebep] (Kod: X)".
///
/// ## Neden var (25 Aralık 2026)
/// 52 yerde ekrana ham istisna basılıyordu: "Hata: DatabaseException(UNIQUE
/// constraint failed: students.id)", "Paylaşılamadı: PlatformException(...)".
/// Öğretmen bundan ne olduğunu anlamıyor, sahadan gelen bildirim de işe
/// yaramıyordu. Bulut hataları için 23 Kasım'da kurulan biçim ([BulutHatasi])
/// telefondaki işlemlere de uygulanır: ne olmadığı, anlaşılır sebep ve kısa
/// kod. Ham metin yalnız günlüğe yazılır.
///
/// [eylem] olumsuz fiil cümlesidir: "Öğrenciler yüklenemedi".
String hataMetni(String eylem, Object hata) {
  debugPrint('$eylem: $hata');
  final tur = YerelHata.siniflandir(hata);
  if (tur == null) return BulutHatasi.siniflandir(hata).metin(eylem);
  return '$eylem. ${tur.sebep} (Kod: ${tur.kod})';
}

/// Telefonda (bulut dışında) olan hatanın türü.
enum YerelHata {
  /// Aynı kayıt zaten var (tekillik kısıtı).
  ayniKayit('KAYIT', 'Aynı kayıt zaten var.'),

  /// Telefondaki veritabanı okunamadı ya da yazılamadı.
  veritabani('VT', 'Telefondaki kayıtlara ulaşılamadı; uygulamayı kapatıp yeniden açın.'),

  /// Telefonda yer kalmadı.
  yer('YER', 'Telefonda yer kalmamış olabilir; biraz yer açıp yeniden deneyin.'),

  /// Dosya okunamadı ya da yazılamadı.
  dosya('DOSYA', 'Dosyaya ulaşılamadı; dosyanın telefonda durduğundan emin olun.'),

  /// Dosyanın biçimi beklenen gibi değil.
  bicim('BICIM', 'Dosyanın biçimi tanınmadı.'),

  /// Telefonun bir özelliği (paylaşım, kamera, dosya seçici) işi bitiremedi.
  telefon('TELEFON', 'Telefon bu işlemi tamamlayamadı; yeniden deneyin.'),

  /// Sınıflandırılamayan yerel hata.
  bilinmiyor('BILINMIYOR', 'Beklenmeyen bir hata oluştu; yeniden deneyin.');

  const YerelHata(this.kod, this.sebep);

  final String kod;
  final String sebep;

  /// Bulut hatasıysa `null` (onu [BulutHatasi] anlatır).
  static YerelHata? siniflandir(Object hata) {
    if (hata is BulutIstisnasi || hata is FirebaseException || hata is TimeoutException) return null;
    if (hata is DatabaseException) {
      if (hata.isUniqueConstraintError()) return YerelHata.ayniKayit;
      if (_yerYok(hata.toString())) return YerelHata.yer;
      return YerelHata.veritabani;
    }
    if (hata is FileSystemException) {
      // ENOSPC: Linux/Android'de 28.
      if (hata.osError?.errorCode == 28 || _yerYok(hata.toString())) return YerelHata.yer;
      return YerelHata.dosya;
    }
    if (hata is FormatException) return YerelHata.bicim;
    if (hata is PlatformException || hata is MissingPluginException) return YerelHata.telefon;
    return YerelHata.bilinmiyor;
  }

  static bool _yerYok(String metin) {
    final m = metin.toLowerCase(); // denetim: turkce-kucuk — İngilizce sistem iletisi
    return m.contains('no space left') || m.contains('sqlite_full') || m.contains('disk is full');
  }
}
