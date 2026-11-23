import 'dart:async';

import 'package:firebase_core/firebase_core.dart';

/// Bulut işleminin NEDEN başarısız olduğu.
///
/// ## Neden var
///
/// Eskiden her bulut hatası kullanıcıya "İnternet bağlantınızı kontrol
/// edin" diye yansıyordu. 23 Kasım 2026'da veli, interneti açıkken bu
/// yazıyı gördü; gerçek sebep kuralın yazımı reddetmesiydi. Yanlış
/// teşhis hem kullanıcıyı boşuna uğraştırıyor hem de sahadan gelen
/// bildirimi işe yaramaz kılıyordu. Her türün kısa bir [kod]u var:
/// öğretmen ekranda gördüğünü yazınca sebep hemen bilinir.
enum BulutHatasi {
  /// Firebase hiç başlatılamadı (uygulama buluta bağlanamadı).
  hazirDegil('HAZIR'),

  /// Uygulamanın kendi günlük yazma sınırı (bütçe freni).
  sinir('SINIR'),

  /// Kural motoru reddetti (`permission-denied`).
  izin('IZIN'),

  /// Oturum yok ya da süresi doldu (`unauthenticated`).
  oturum('OTURUM'),

  /// Sunucuya ulaşılamadı (`unavailable`): gerçek "internet yok".
  ulasilamadi('AG'),

  /// Sunucu süresi içinde yanıt vermedi.
  zamanAsimi('ZAMAN'),

  /// Sunucu tarafı başka bir hata (indeks, kota vb.).
  sunucu('SUNUCU'),

  /// Sınıflandırılamayan hata.
  bilinmiyor('BILINMIYOR');

  const BulutHatasi(this.kod);

  /// Ekranda gösterilen kısa kod.
  final String kod;

  /// Yakalanan istisnayı türe çevirir.
  static BulutHatasi siniflandir(Object hata) {
    if (hata is BulutIstisnasi) return hata.tur;
    if (hata is TimeoutException) return BulutHatasi.zamanAsimi;
    if (hata is FirebaseException) {
      switch (hata.code) {
        case 'permission-denied':
          return BulutHatasi.izin;
        case 'unauthenticated':
          return BulutHatasi.oturum;
        case 'unavailable':
          return BulutHatasi.ulasilamadi;
        case 'deadline-exceeded':
          return BulutHatasi.zamanAsimi;
        default:
          return BulutHatasi.sunucu;
      }
    }
    return BulutHatasi.bilinmiyor;
  }

  /// Kullanıcıya gösterilecek metin: "[eylem]. [sebep] (Kod: X)".
  ///
  /// [eylem] olumsuz fiil cümlesidir: "Mesaj gönderilemedi".
  String metin(String eylem) => '$eylem. $_sebep (Kod: $kod)';

  String get _sebep => switch (this) {
        BulutHatasi.hazirDegil =>
          'Uygulama buluta bağlanamadı; uygulamayı kapatıp yeniden açın.',
        BulutHatasi.sinir =>
          'Günlük işlem sınırına ulaşıldı; yarın yeniden deneyin.',
        BulutHatasi.izin => 'Sunucu bu işleme izin vermedi.',
        BulutHatasi.oturum =>
          'Oturumunuz kapanmış; çıkış yapıp Google ile yeniden girin.',
        BulutHatasi.ulasilamadi =>
          'Sunucuya ulaşılamadı; internet bağlantınızı kontrol edin.',
        BulutHatasi.zamanAsimi =>
          'Bağlantı yavaş, sunucu zamanında yanıt vermedi; biraz sonra yeniden deneyin.',
        BulutHatasi.sunucu => 'Sunucu hatası.',
        BulutHatasi.bilinmiyor => 'Beklenmeyen bir hata oluştu.',
      };
}

/// Hatayı türüyle birlikte yukarı taşımak için.
class BulutIstisnasi implements Exception {
  const BulutIstisnasi(this.tur);

  final BulutHatasi tur;

  @override
  String toString() => 'BulutIstisnasi(${tur.kod})';
}
