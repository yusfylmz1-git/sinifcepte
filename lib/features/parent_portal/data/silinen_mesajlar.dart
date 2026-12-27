import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'repositories/cloud_communication_repository.dart';

/// Bu telefondan silinen sohbet mesajları (27 Aralık 2026).
///
/// ## Yalnız bu telefondan
/// Kullanıcı kararı: silinen mesaj bulutta kalır, karşı taraf görmeye
/// devam eder. Böylece kural değişikliği ve yayın gerekmez, kadrodaki
/// branş öğretmeni de silebilir. Aynı hesap başka telefonda açılırsa orada
/// silinmiş görünmez.
///
/// ## Neden kimlikle, zamanla değil
/// Mesaj zamanı gönderenin telefon saatidir. "Şu andan öncekileri gizle"
/// denseydi, saati geride olan bir velinin silmeden SONRA yazdığı mesaj da
/// gizlenebilirdi: öğretmen bir veli mesajını hiç görmezdi. Kimlik listesi
/// yalnız silinenleri gizler; yeni mesaj her zaman görünür.
///
/// Hesap başına TEK nesne (gelen kutusu deposundaki gibi): sohbet ve
/// gelen kutusu aynı kümeyi görür.
class SilinenMesajlar {
  factory SilinenMesajlar(String uid) => _hesaplar.putIfAbsent(uid, () => SilinenMesajlar._(uid));

  SilinenMesajlar._(this.uid);

  static final _hesaplar = <String, SilinenMesajlar>{};

  /// Testler için: bir sonraki kullanımda kayıt diskten yeniden okunur.
  @visibleForTesting
  static void bellegiBosalt() => _hesaplar.clear();

  final String uid;

  String get _anahtar => 'silinen_mesajlar_v1_$uid';

  final Set<String> _kimlikler = {};

  Future<void>? _yukleme;

  /// Kayıt diskten bir kez okunur; sonraki çağrılar aynı belleği kullanır.
  Future<void> yukle() => _yukleme ??= _oku();

  Future<void> _oku() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _kimlikler.addAll(prefs.getStringList(_anahtar) ?? const []);
    } catch (e) {
      // Okunamazsa hiçbir mesaj gizlenmez: fazladan görünmek, bir mesajı
      // kaybetmekten iyidir.
      debugPrint('Silinen mesajlar okunamadı ($e)');
    }
  }

  bool silindi(String kimlik) => _kimlikler.contains(kimlik);

  /// Silinmemiş mesajlar (sıra korunur). Önce [yukle] beklenmelidir.
  List<CloudMessage> suz(Iterable<CloudMessage> mesajlar) =>
      [for (final m in mesajlar) if (!_kimlikler.contains(m.id)) m];

  /// Mesajları bu telefondan siler. Kaydedilemezse false döner ve bellek
  /// eski hâline döner (ekranda silinmiş görünüp yeniden açılışta geri
  /// gelmesin).
  Future<bool> sil(Iterable<String> kimlikler) async {
    await yukle();
    final yeni = kimlikler.where((k) => !_kimlikler.contains(k)).toList();
    if (yeni.isEmpty) return true;
    _kimlikler.addAll(yeni);
    try {
      final prefs = await SharedPreferences.getInstance();
      final ok = await prefs.setStringList(_anahtar, _kimlikler.toList());
      if (ok) return true;
    } catch (e) {
      debugPrint('Silinen mesajlar kaydedilemedi ($e)');
    }
    _kimlikler.removeAll(yeni);
    return false;
  }
}
