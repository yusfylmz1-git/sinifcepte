import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

/// Sınıf ve öğrencinin kalıcı bulut anahtarı (A1, 1 Aralık 2026).
///
/// ## Sorun
/// Bulut kimlikleri yerel sıra numarasından türüyordu: `cls_{uid}_43`,
/// `stu_{uid}_720`. Öğretmen uygulamayı yedeksiz silip yeniden kurunca
/// (ya da telefon değiştirince) numaralar 1'den yeniden başlar; buluttaki
/// eski veli bağları bu kez YENİ ve BAŞKA öğrencilere denk gelir. Bir
/// velinin, başka bir çocuğun sınıfına ve öğretmenine yazabilmesi demekti.
///
/// ## Çözüm
/// Her satırın `bulut_anahtari` sütunu bir kez yazılır, hiç değişmez,
/// veritabanı dosyasıyla (yani yedekle) taşınır:
/// * **Eski satırlar:** anahtar = bugünkü numara (`'43'`). Kimlik birebir
///   aynı kalır; hiçbir bağ kopmaz, hiçbir veli yeniden kod girmez.
/// * **Yeni satırlar:** rastgele, harfle başlayan anahtar (`r…`). Eski
///   sayısal anahtarlarla çakışamaz; yeniden kurulumda yeni öğrenci eski
///   bağı devralamaz.
///
/// Öğretmen öneki kimlikte kaldığı için bulut kuralları değişmez
/// (`cls_{uid}_.*`).
///
/// ## Neden bellekte
/// Kimlik 25 yerde, elde yalnız yerel numara varken ve eşzamanlı üretiliyor
/// (kod kaydı, bağ kaydı, ekran başlıkları). Anahtarlar veritabanı açılırken
/// belleğe yüklenir, her eklemede güncellenir; `CloudIds.classId(numara)`
/// aynı imzayla doğru anahtarı verir. Yerel numara veritabanından geldiği
/// için, kimlik istendiğinde veritabanı (ve bu tablo) zaten açıktır.
///
/// ## Değişmez
/// Anahtarı boş satır ≡ anahtarı numarası olan satır. Depo dışından
/// eklenen (anahtarsız) satır o oturumda numarayla kimliklenir; sonraki
/// açılışta sütuna da numarası yazılır. Böylece bir satırın kimliği hiçbir
/// zaman değişmez.
class BulutAnahtarlari {
  BulutAnahtarlari._();

  /// Açık veritabanı dosyasının hesabı; `null`: ortak ya da test dosyası.
  ///
  /// Anahtarlar yalnız bu hesabın kendi kimlikleri için kullanılır. Başka
  /// bir öğretmenin numarası (veli tarafındaki eski yerel kod yolu) bu
  /// dosyanın satırları değildir; onlar eski biçimde, numarayla kalır.
  static String? _sahip;

  static final Map<int, String> _sinif = {};
  static final Map<int, String> _ogrenci = {};
  static final Map<String, int> _sinifTers = {};
  static final Map<String, int> _ogrenciTers = {};

  static const String sutun = 'bulut_anahtari';

  /// Rastgele anahtar: `r` + 12 küçük harf/rakam (36^12 ≈ 4,7·10^18).
  ///
  /// Harfle başlar: sayısal eski anahtarlarla karışamaz, `int.tryParse`
  /// ile yanlışlıkla yerel numara sanılamaz. Alt çizgi içermez: kimlik
  /// `_` ile bölünüyor.
  static String yeniAnahtar([Random? rastgele]) {
    final r = rastgele ?? Random.secure();
    const harfler = 'abcdefghijklmnopqrstuvwxyz0123456789';
    return 'r${List.generate(12, (_) => harfler[r.nextInt(harfler.length)]).join()}';
  }

  /// Sütunu kurar, anahtarsız satırlara numarasını yazar ve anahtarları
  /// belleğe yükler. Veritabanı her açıldığında çağrılır.
  static Future<void> kurVeYukle(Database db, {String? sahip}) async {
    temizle();
    _sahip = sahip;
    for (final tablo in const ['classes', 'students']) {
      try {
        final bilgi = await db.rawQuery('PRAGMA table_info($tablo)');
        if (!bilgi.any((s) => s['name'] == sutun)) {
          await db.execute('ALTER TABLE $tablo ADD COLUMN $sutun TEXT');
        }
        // Eski satırlar (ve depo dışından eklenenler): kimlik bugünkü
        // numarayla aynı kalsın.
        await db.execute(
          "UPDATE $tablo SET $sutun = CAST(id AS TEXT) WHERE $sutun IS NULL OR $sutun = ''",
        );
        final satirlar = await db.query(tablo, columns: ['id', sutun]);
        for (final s in satirlar) {
          final id = s['id'] as int;
          final anahtar = s[sutun]?.toString() ?? '';
          if (anahtar.isEmpty) continue;
          if (tablo == 'classes') {
            sinifEkle(id, anahtar);
          } else {
            ogrenciEkle(id, anahtar);
          }
        }
      } catch (e, st) {
        // Okunamazsa bellek boş kalır: kimlikler numarayla üretilir (eski
        // davranış). Rastgele anahtarlı satır varsa onun kimliği yanlış
        // olur; bu yüzden hata yüksek sesle yazılır.
        debugPrint('BulutAnahtarlari: $tablo okunamadı: $e\n$st');
      }
    }
  }

  static void sinifEkle(int id, String anahtar) {
    _sinif[id] = anahtar;
    _sinifTers[anahtar] = id;
  }

  static void ogrenciEkle(int id, String anahtar) {
    _ogrenci[id] = anahtar;
    _ogrenciTers[anahtar] = id;
  }

  /// Veritabanı kapanınca ya da başka dosyaya geçilince.
  static void temizle() {
    _sahip = null;
    _sinif.clear();
    _ogrenci.clear();
    _sinifTers.clear();
    _ogrenciTers.clear();
  }

  static bool _benim(String teacherUid) => _sahip == null || _sahip == teacherUid;

  /// Sınıfın kimlikteki anahtarı.
  static String sinif(String teacherUid, int yerelId) =>
      (_benim(teacherUid) ? _sinif[yerelId] : null) ?? '$yerelId';

  /// Öğrencinin kimlikteki anahtarı.
  static String ogrenci(String teacherUid, int yerelId) =>
      (_benim(teacherUid) ? _ogrenci[yerelId] : null) ?? '$yerelId';

  /// Anahtardan yerel numara; bilinmiyorsa `null`.
  ///
  /// Kendi kimliğimde sayısal anahtar ancak o numaralı satırın anahtarı
  /// da oysa (ya da satır henüz bellekte değilse) o satırdır. Yedeksiz
  /// yeniden kurulumda eski `stu_{uid}_43` bağı, rastgele anahtarlı yeni
  /// 43 numaralı öğrenciye eşlenmez.
  static int? yerelKimlik({required bool sinifMi, required String teacherUid, required String anahtar}) {
    final ileri = sinifMi ? _sinif : _ogrenci;
    final ters = sinifMi ? _sinifTers : _ogrenciTers;
    final sayi = int.tryParse(anahtar);
    if (!_benim(teacherUid)) return sayi;
    final bulunan = ters[anahtar];
    if (bulunan != null) return bulunan;
    if (sayi == null) return null;
    final oSatir = ileri[sayi];
    return oSatir == null || oSatir == anahtar ? sayi : null;
  }

  @visibleForTesting
  static String? get sahip => _sahip;
}
