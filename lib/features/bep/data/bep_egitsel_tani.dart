/// BEP'in "Eğitsel tanı" seçenekleri.
///
/// ## Kaynak
/// MEB Özel Eğitim Hizmetleri Yönetmeliği (Resmî Gazete 07.07.2018,
/// sayı 30471), Madde 4(1) "Tanımlar". Yazım yönetmelikteki terimin
/// birebir aynısıdır; sıra yönetmeliğin harf sırası değil, aynı
/// grubun düzeyleri yan yana duracak biçimdedir. Her satırın yanında
/// maddenin bendi yazılıdır.
///
/// Metin mevzuat.gov.tr'deki yönetmelik PDF'inden makineyle okundu
/// (23 Kasım 2026); elle yazılmadı.
///
/// ## Listede olmayanlar
/// "Özel öğrenme güçlüğü", "dikkat eksikliği ve hiperaktivite
/// bozukluğu", "dil ve konuşma güçlüğü", "süreğen hastalık" bu
/// yönetmelikte TANIMLANMIYOR. Uydurmamak için listeye konmadı;
/// öğretmen RAM raporundaki ifadeyi kendisi yazar (ekranda ayrı kutu).
library;

const List<({String ad, String bent})> bepEgitselTaniKaynakli = [
  (ad: 'Hafif düzeyde zihinsel engelli birey', bent: '4(1)(n)'),
  (ad: 'Orta düzeyde zihinsel engelli birey', bent: '4(1)(s)'),
  (ad: 'Ağır düzeyde zihinsel engelli birey', bent: '4(1)(b)'),
  (ad: 'Çok ağır düzeyde zihinsel engelli birey', bent: '4(1)(ğ)'),
  (ad: 'Hafif düzeyde otizmi olan birey', bent: '4(1)(m)'),
  (ad: 'Orta düzeyde otizmi olan birey', bent: '4(1)(r)'),
  (ad: 'Ağır düzeyde otizmi olan birey', bent: '4(1)(a)'),
  (ad: 'Görme engelli birey', bent: '4(1)(l)'),
  (ad: 'İşitme engelli birey', bent: '4(1)(o)'),
  (ad: 'Bedensel engelli birey', bent: '4(1)(ç)'),
  (ad: 'Özel yetenekli birey', bent: '4(1)(u)'),
];

/// Çip bankası: yalnız adlar.
final List<String> bepEgitselTaniBankasi = [
  for (final t in bepEgitselTaniKaynakli) t.ad,
];
