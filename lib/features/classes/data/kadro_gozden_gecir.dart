import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/storage/prefs_service.dart';

/// Yıl sonu atlatmadan sonra kadro uyarısı (Ö8, 22 Aralık 2026).
///
/// Sınıf bir üst sınıfa geçince bulut odası ve kadrosu aynen sürer; ders
/// öğretmenleri ise yeni yılda değişebilir. Veliler geçen yılın
/// öğretmenlerini görmeye ve onlara yazmaya devam ediyordu. Atlatılan
/// sınıflar işaretlenir; Veliler sayfası öğretmen "Gözden geçirdim" diyene
/// kadar uyarır. Yalnız bu telefonda tutulur.
class KadroGozdenGecir {
  KadroGozdenGecir._();

  static String _anahtar(int sinifId) => 'kadro_gozden_gecir_$sinifId';

  static Future<void> isaretle(Iterable<int> siniflar) async {
    final prefs = await PrefsService.instance();
    if (prefs == null) return;
    for (final id in siniflar) {
      await prefs.setBool(_anahtar(id), true);
    }
  }

  static Future<bool> gerekli(int sinifId) async {
    final prefs = await PrefsService.instance();
    return prefs?.getBool(_anahtar(sinifId)) ?? false;
  }

  static Future<void> tamam(int sinifId) async {
    final prefs = await PrefsService.instance();
    await prefs?.remove(_anahtar(sinifId));
  }
}

final kadroGozdenGecirProvider =
    FutureProvider.family<bool, int>((ref, sinifId) => KadroGozdenGecir.gerekli(sinifId));
