import '../models/lesson_model.dart';

/// Haftanın günleri (ders ekleme penceresindeki sırayla).
const haftaninGunleri = [
  'Pazartesi',
  'Salı',
  'Çarşamba',
  'Perşembe',
  'Cuma',
  'Cumartesi',
  'Pazar',
];

const _haftaSonu = {'Cumartesi', 'Pazar'};

const _kisaAdlar = {
  'Pazartesi': 'Pzt',
  'Salı': 'Sal',
  'Çarşamba': 'Çar',
  'Perşembe': 'Per',
  'Cuma': 'Cum',
  'Cumartesi': 'Cmt',
  'Pazar': 'Paz',
};

/// Gün seçicideki kısa ad.
///
/// Elle yazılır (27 Aralık 2026): "ilk üç harf" Cuma ile Cumartesi'yi
/// ("Cum"), Pazartesi ile Pazar'ı ("Paz") aynı gösteriyordu.
String kisaGunAdi(String gun) => _kisaAdlar[gun] ?? gun;

/// Programda gösterilecek günler: hafta içi her zaman, Cumartesi/Pazar
/// yalnız o güne ders eklenmişse (hafta sonu kursu, DYK).
///
/// 27 Aralık 2026: ders ekleme penceresi hafta sonunu seçtiriyordu ama
/// gün listesi, tablo ve PDF yalnız beş günü gösteriyordu; hafta sonu
/// dersi hiçbir yerde görünmüyordu.
///
/// [secili] verilirse o gün de listede kalır: son hafta sonu dersi
/// silinince seçili gün düğmesi birden kaybolmasın.
List<String> programGunleri(Iterable<LessonModel> dersler, {String? secili}) {
  final dolu = {for (final d in dersler) d.day};
  return [
    for (final g in haftaninGunleri)
      if (!_haftaSonu.contains(g) || dolu.contains(g) || g == secili) g,
  ];
}
