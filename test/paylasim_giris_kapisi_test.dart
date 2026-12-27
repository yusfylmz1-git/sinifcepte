import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// WhatsApp'tan açılan belge ikinci bir uygulama başlatmamalı (27 Aralık 2026).
///
/// ## Yaşanan
/// > "sınıfları yükledim sonra sayfalar arasında gezerken sınıflardaki
/// > öğrenciler bir anda kayboldu. sonra uygulamayı kapayıp açtım geldi."
///
/// Redmi 12'nin sistem günlüğü: öğretmen uygulamayı ana simgeden açıp giriş
/// yaptı (yığın 8430). Sonra WhatsApp'ta e-Okul PDF'ini SınıfCepte ile açtı;
/// Android, WhatsApp'ın yığınında (8431) İKİNCİ bir MainActivity başlattı.
/// Sınıflar o ikinci örnekte yüklendi ve telefona doğru yazıldı. İkinci
/// örnek kapanınca öğretmen asıl pencereye döndü; o pencerenin belleği
/// yüklemeden önceki boş hâldeydi. Uygulama kapatılıp açılınca kayıtlar geldi.
///
/// ## Sebep
/// Belge filtreleri MainActivity üzerindeydi. `singleTop` yalnız AYNI
/// yığının en üstündeki örneği yeniden kullanır; WhatsApp belgeyi kendi
/// yığınında açtığı için her seferinde yeni örnek (yeni Flutter motoru,
/// ayrı bellek) oluşuyordu.
///
/// ## Düzeltme
/// Filtreler görünmeyen bir giriş kapısına (ShareEntryActivity) taşındı.
/// Kapı belgeyi önbelleğe kopyalar ve çalışan pencereye iletir.
///
/// Bu davranış Dart testiyle çalıştırılamaz; testler kapının yapısını
/// korur. Asıl doğrulama telefonda yapıldı (bkz. commit mesajı).
void main() {
  final manifest =
      File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
  const kotlinDizini = 'android/app/src/main/kotlin/com/sinifcepte/sinifcepte';
  final kapi = File('$kotlinDizini/ShareEntryActivity.kt').readAsStringSync();
  final anaPencere = File('$kotlinDizini/MainActivity.kt').readAsStringSync();

  /// Manifestte adı verilen `<activity>` öğesinin tamamı.
  String etkinlik(String ad) {
    final m = RegExp(
      '<activity\\s[^>]*android:name="\\.$ad"[\\s\\S]*?</activity>',
    ).firstMatch(manifest);
    expect(m, isNotNull, reason: '$ad manifestte bulunamadı');
    return m!.group(0)!;
  }

  bool filtreVar(String blok, String eylem) =>
      RegExp('<action\\s+android:name="android\\.intent\\.action\\.$eylem"')
          .hasMatch(blok);

  test('KRITIK: ana pencerede belge filtresi yok', () {
    final ana = etkinlik('MainActivity');
    expect(filtreVar(ana, 'SEND'), isFalse,
        reason: 'Paylaş filtresi ana pencerede olursa WhatsApp kendi '
            'yığınında ikinci bir uygulama açar');
    expect(filtreVar(ana, 'VIEW'), isFalse,
        reason: '"Birlikte aç" filtresi ana pencerede olursa aynı sorun');
    expect(filtreVar(ana, 'MAIN'), isTrue,
        reason: 'ana simgeden açılış ana pencerede kalmalı');
  });

  test('KRITIK: belge filtreleri giriş kapısında', () {
    final giris = etkinlik('ShareEntryActivity');
    expect(filtreVar(giris, 'SEND'), isTrue);
    expect(filtreVar(giris, 'VIEW'), isTrue);
    expect(giris, contains('android:exported="true"'),
        reason: 'başka uygulamalar kapıya ulaşabilmeli');
    for (final tur in [
      'application/pdf',
      'application/vnd.ms-excel',
      'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    ]) {
      expect(giris, contains('android:mimeType="$tur"'),
          reason: '$tur kapıda karşılanmalı');
    }
  });

  test('giriş kapısı son uygulamalarda ayrı pencere olarak görünmez', () {
    final giris = etkinlik('ShareEntryActivity');
    expect(giris, contains('android:excludeFromRecents="true"'));
    expect(giris, contains('android:noHistory="true"'));
  });

  test('KRITIK: kapı belgeyi var olan pencereye iletir ve kapanır', () {
    // NEW_TASK: uygulamanın kendi yığınını bulur (WhatsApp'ınkini değil).
    // CLEAR_TOP + SINGLE_TOP: var olan pencere onNewIntent ile alır;
    // yeni pencere açılmaz.
    for (final bayrak in [
      'FLAG_ACTIVITY_NEW_TASK',
      'FLAG_ACTIVITY_CLEAR_TOP',
      'FLAG_ACTIVITY_SINGLE_TOP',
    ]) {
      expect(kapi, contains('Intent.$bayrak'), reason: '$bayrak eksik');
    }
    expect(kapi, contains('Intent(this, MainActivity::class.java)'));
    expect(kapi, contains('finish()'),
        reason: 'kapı açık kalırsa WhatsApp\'ın üstünde boş ekran kalır');
    expect(kapi, contains('MainActivity.EXTRA_SHARED_PATH'));
  });

  test('KRITIK: kapı belgeyi izni varken kopyalar', () {
    // WhatsApp'ın okuma izni belgeyi alan ekrana verilir; kapı kapanınca
    // düşebilir. Kopya kapıda alınıp yol iletilmeli.
    final onCreate = RegExp(r'override fun onCreate[\s\S]*?startActivity\(forward\)')
        .firstMatch(kapi)
        ?.group(0);
    expect(onCreate, isNotNull);
    expect(onCreate, contains('SharedFile.copyToCache(this, intent)'));
  });

  test('bozuk paylaşım uygulamayı çökertmez: ad sorgusu korunuyor', () {
    // `queryDisplayName` izin reddinde SecurityException fırlatır; kapı
    // onCreate içinde çöktüğünde bütün uygulama kapanırdı.
    final ad = RegExp(r'val name = try \{\s*WhatsAppDocuments\.queryDisplayName'
            r'[\s\S]*?catch \(_: Exception\)')
        .hasMatch(kapi);
    expect(ad, isTrue);
  });

  test('ana pencere iletilen yolu hem açılışta hem açıkken alır', () {
    expect(anaPencere, contains('intent.getStringExtra(EXTRA_SHARED_PATH)'));
    final yeniNiyet = RegExp(r'override fun onNewIntent[\s\S]*?\n    }')
        .firstMatch(anaPencere)
        ?.group(0);
    expect(yeniNiyet, isNotNull);
    expect(yeniNiyet, contains('captureShare(intent)'),
        reason: 'uygulama açıkken gelen belge onNewIntent ile gelir');
    final olusum = RegExp(r'override fun onCreate[\s\S]*?\n    }')
        .firstMatch(anaPencere)
        ?.group(0);
    expect(olusum, contains('captureShare(intent)'),
        reason: 'uygulama kapalıyken gelen belge açılış niyetinde gelir');
  });

  test('ana pencere "tek örnek" kipinden standarda düşmedi', () {
    // Standart kipte uygulama içinden kendine yapılan her açılış da yeni
    // pencere doğururdu.
    expect(etkinlik('MainActivity'), contains('android:launchMode="singleTop"'));
  });
}
