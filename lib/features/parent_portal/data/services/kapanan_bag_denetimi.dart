import 'package:flutter/foundation.dart';

import '../models/parent_link_model.dart';
import '../repositories/cloud_token_repository.dart';
import '../repositories/parent_token_repository.dart';
import 'bag_kapanis_metni.dart';

/// Velinin telefonundaki her bağı bulutla karşılaştırır (çocuk başına 1
/// okuma). Veli kabuğu açılışta bir kez çağırır.
///
/// * Yalnız cihazda kalmış bağ (eski sürümlerin sahte "bağlandı"sı,
///   23 Kasım 2026) kayıtlı kodla buluta kurulur.
/// * Bulutta olmayan ve kurulamayan bağ (öğretmen kaldırmış, sınıf silinmiş,
///   kod kapanmış) listeden düşer ve veliye söylenir (1 Aralık 2026).
///   Eskiden veli bu çocuğu görmeye devam ediyor, yazdığı mesajlar silinmiş
///   sınıfın kutusunda kayboluyordu. Öğretmen sebebi not ettiyse (mezun,
///   nakil, kayıt silindi, kaldırıldı) veliye o söylenir; not okununca
///   silinir (V9, 22 Aralık 2026).
/// * Öğretmen kayıtları yeniledi ve bağ aynı çocuğun yeni kaydına taşındıysa
///   (A5, 23 Aralık 2026) eski satır listeden düşer ama veli hiçbir şey
///   görmez (kullanıcı kararı); yeni satırı eşitleme getirir.
///
/// [degisti]: telefondaki çocuk listesi değişti, ekran yenilenmeli (sessiz
/// düşen satır da sayılır; yoksa veli aynı çocuğu iki kez görürdü).
/// [bildirilecek]: veliye söylenecek kapanışlar.
Future<({bool degisti, List<KapananBag> bildirilecek})> kapananBaglariDenetle({
  required List<ParentLinkModel> cocuklar,
  required ParentTokenRepository yerel,
  required CloudTokenRepository bulut,
}) async {
  var degisti = false;
  final bildirilecek = <KapananBag>[];
  for (final child in cocuklar) {
    if (!child.hasCloudBinding) {
      debugPrint('TESHIS veli bag: bulut kimligi yok '
          '(sinif="${child.classCloudId}" ogrenci="${child.studentCloudId}")');
      continue;
    }
    final durum = await bulut.veliBaginiDenetle(
      parentUid: child.parentUserId,
      parentName: child.parentName,
      relation: child.relation,
      studentCloudId: child.studentCloudId,
      studentNumber: child.studentNumber,
      kod: child.linkedViaTokenCode,
    );
    debugPrint('TESHIS veli bag: ogrenci=${child.studentCloudId} '
        'sinif=${child.classCloudId} ogretmen=${child.teacherUid} '
        'kodVar=${child.linkedViaTokenCode.isNotEmpty} '
        'durum=${durum.name}');
    if (durum != BagDurumu.kaldirilmis) continue;

    await yerel.removeParentLink(
      child.id,
      actorId: child.parentUserId,
      actorRole: 'system',
      reason: 'Bulutta bağ yok: öğretmen kaldırmış ya da kod kapanmış',
    );
    degisti = true;
    final kapanis = await bulut.bagKapanisi(child.id);
    if (kapanis.sebep != null) await bulut.bagKapanisiniSil(child.id);
    if (!veliyeSoylenir(kapanis.sebep)) continue;
    bildirilecek.add((ad: child.studentName, sebep: kapanis.sebep));
  }
  return (degisti: degisti, bildirilecek: bildirilecek);
}
