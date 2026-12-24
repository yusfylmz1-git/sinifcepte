import 'package:flutter/foundation.dart';

import '../../../../core/cloud/bulut_hatasi.dart';
import '../repositories/cloud_token_repository.dart';
import '../repositories/parent_token_repository.dart';

/// Velinin çocuk listesini bulutla eşitler (A2, 1 Aralık 2026).
///
/// ## Neden
/// Bağın asıl kaydı bulutta (`parent_links`), telefondaki liste yalnız
/// internetsiz görünüm için kopya. Liste yalnız telefondan okunduğu için
/// veli telefon değiştirince ya da uygulamayı silip kurunca çocukları
/// görünmüyordu, oysa bağlar yerinde duruyordu (VELI_BAG_TASARIMI V2).
///
/// ## Ne yapar
/// * Bulutta olup telefonda olmayan bağ telefona yazılır.
/// * Bulutta sınıfı değişmiş bağ (öğretmen öğrenciyi kendi başka
///   şubesine taşıdı, Ö4) telefonda da yeni sınıfa geçer; yoksa veli eski
///   şubenin odasına yazar, yeni şubenin duyurularını görmezdi.
/// * Veli bağı telefonda kaldırmış (arşiv) ama bulutta hâlâ duruyorsa:
///   eski sürüm yalnız telefonda kaldırıyordu (V1). Bağ geri getirilmez,
///   buluttan da kaldırılır; velinin isteği yerine gelir.
/// * Bulut okunamazsa (internet yok, kural henüz yayında değil) hiçbir
///   şey değişmez.
///
/// Bulutta olmayan telefon bağlarına burada dokunulmaz; onları ana
/// kabuktaki denetim (`veliBaginiDenetle`) işler.
class VeliBagEsitleme {
  VeliBagEsitleme({required this.yerel, required this.bulut});

  final ParentTokenRepository yerel;
  final CloudTokenRepository bulut;

  Future<({int eklenen, int kapatilan, int guncellenen, BulutHatasi? hata})> esitle(String parentUid) async {
    final sonuc = await bulut.velininBaglari(parentUid);
    if (sonuc.hata != null) {
      debugPrint('TESHIS veli esitleme: bulut okunamadi (${sonuc.hata!.kod})');
      return (eklenen: 0, kapatilan: 0, guncellenen: 0, hata: sonuc.hata);
    }

    final telefonda = {for (final l in await yerel.velininButunBaglari(parentUid)) l.id: l};
    var eklenen = 0;
    var kapatilan = 0;
    var guncellenen = 0;

    for (final b in sonuc.baglar) {
      final l = telefonda[b.bag.id];
      if (l == null) {
        await yerel.cacheParentLinkLocally(b.bag);
        eklenen++;
        continue;
      }
      if (l.status == 'archived') {
        // Aynı sınıfta etkin başka bağ varsa duyuru erişimi kalır.
        final kardes = sonuc.baglar.any((o) =>
            o.bag.id != b.bag.id &&
            o.bag.classCloudId == b.bag.classCloudId &&
            telefonda[o.bag.id]?.status != 'archived');
        // Veli kodu kapatamaz (kural); kod yalnız öğretmende kapanır.
        final hata = await bulut.bagiKaldir(
          BulutVeliBagi(bag: b.bag, codeHash: ''),
          erisimKalsin: kardes,
        );
        if (hata == null) kapatilan++;
        continue;
      }
      // Şube değişti (Ö4) ya da öğretmen adı/numarayı düzeltti (Ö11).
      final adDegisti = b.bag.studentName.isNotEmpty &&
          (l.studentName != b.bag.studentName ||
              (b.bag.studentNumber > 0 && l.studentNumber != b.bag.studentNumber));
      if (b.bag.classCloudId.isNotEmpty &&
          (l.classCloudId != b.bag.classCloudId || l.className != b.bag.className || adDegisti)) {
        // Telefondaki öteki alanlar (kayıtlı kod) korunur.
        await yerel.cacheParentLinkLocally(l.copyWith(
          classCloudId: b.bag.classCloudId,
          className: b.bag.className,
          classId: b.bag.classId,
          studentName: adDegisti ? b.bag.studentName : null,
          studentNumber: adDegisti && b.bag.studentNumber > 0 ? b.bag.studentNumber : null,
        ));
        guncellenen++;
      }
    }
    debugPrint('TESHIS veli esitleme: bulut=${sonuc.baglar.length} '
        'eklenen=$eklenen kapatilan=$kapatilan guncellenen=$guncellenen');
    return (eklenen: eklenen, kapatilan: kapatilan, guncellenen: guncellenen, hata: null);
  }
}
