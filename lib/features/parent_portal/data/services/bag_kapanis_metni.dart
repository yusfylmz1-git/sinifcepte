import '../repositories/cloud_token_repository.dart';

/// Kapanan bir bağ: çocuğun adı ve (biliniyorsa) sebebi.
typedef KapananBag = ({String ad, BagKapanisSebebi? sebep});

/// Kapanış veliye söylenir mi? Yeniden eşleştirmede (A5) bağ aynı çocuğun
/// yeni kaydına taşındı; kullanıcı kararı (23 Aralık 2026): veli hiçbir şey
/// görmez, eski kayıt sessizce düşer.
bool veliyeSoylenir(BagKapanisSebebi? sebep) => sebep != BagKapanisSebebi.tasindi;

/// Velinin "bağlantı kapandı" uyarısının metni (V9, 22 Aralık 2026).
///
/// Eskiden her durumda aynı metin vardı ("öğretmen kaldırmış ya da kayıt
/// değişmiş olabilir"); mezun olan çocuğun velisi neyin olduğunu
/// anlamıyordu. Kullanıcı kararı: bağ kapanınca veliye sebebiyle bilgi.
/// Aynı sebepteki çocuklar tek paragrafta; sebep bilinmiyorsa genel metin.
String bagKapanisMetni(List<KapananBag> baglar) {
  final gruplar = <BagKapanisSebebi?, List<String>>{};
  for (final b in baglar) {
    (gruplar[b.sebep] ??= []).add(b.ad.isEmpty ? 'Çocuğunuz' : b.ad);
  }
  String adlar(List<String> l) => l.length == 1 ? l.first : '${l.sublist(0, l.length - 1).join(', ')} ve ${l.last}';

  final paragraflar = <String>[];
  for (final sebep in [
    BagKapanisSebebi.devredildi,
    BagKapanisSebebi.devirKapandi,
    BagKapanisSebebi.mezun,
    BagKapanisSebebi.nakil,
    BagKapanisSebebi.subeDegisti,
    BagKapanisSebebi.tayin,
    BagKapanisSebebi.silindi,
    BagKapanisSebebi.kaldirildi,
    null,
  ]) {
    final l = gruplar[sebep];
    if (l == null) continue;
    final a = adlar(l);
    paragraflar.add(switch (sebep) {
      BagKapanisSebebi.devredildi => '$a için sınıf öğretmeni değişti; artık yeni öğretmeniyle '
          'yazışabilirsiniz. Önceki öğretmeninizle yazışmalarınız bu sınıfta kapandı.',
      BagKapanisSebebi.devirKapandi => '$a için sınıf öğretmeni değişti; bağlantınız yeni öğretmene '
          'taşınamadı. Yazışmaya devam etmek için yeni sınıf öğretmeninden referans kodu isteyin.',
      BagKapanisSebebi.mezun => '$a mezun oldu; bu sınıfla bağlantınız kapandı. Sınıfın duyuruları '
          've öğretmen mesajları artık görünmez. Yeni okulundaki öğretmeninden kod isteyerek '
          'yeniden bağlanabilirsiniz.',
      BagKapanisSebebi.nakil => '$a okulundan ayrıldı (nakil); bağlantınız kapandı. Yeni okulundaki '
          'öğretmeninden kod isteyerek bağlanabilirsiniz.',
      BagKapanisSebebi.subeDegisti => '$a okulda başka bir şubeye geçti; bu sınıfla bağlantınız '
          'kapandı. Yeni sınıf öğretmeninden referans kodu isteyerek bağlanabilirsiniz.',
      BagKapanisSebebi.tayin => '$a için sınıf öğretmeni başka bir okula atandı; bu sınıfla '
          'bağlantınız kapandı. Yeni sınıf öğretmeninden referans kodu isteyerek bağlanabilirsiniz.',
      BagKapanisSebebi.silindi => '$a için öğrenci kaydı öğretmen tarafından silindi; bağlantınız '
          'kapandı. Bir yanlışlık olduğunu düşünüyorsanız öğretmeninizden yeni referans kodu isteyin.',
      BagKapanisSebebi.kaldirildi => 'Öğretmen, $a için bağlantınızı kaldırdı. Devam etmek için '
          'öğretmeninizden yeni referans kodu isteyin.',
      // Veliye gösterilmez (ana kabuk ayıklar); sıra listesinde de yok.
      BagKapanisSebebi.tasindi => '$a için bağlantınız sürüyor.',
      null => '$a için bağlantınız artık geçerli değil. Öğretmen bağlantıyı kaldırmış ya da öğrenci '
          'kaydı değişmiş olabilir. Mesajlaşmaya devam etmek için öğretmeninizden yeni referans '
          'kodu isteyin.',
    });
  }
  return paragraflar.join('\n\n');
}
