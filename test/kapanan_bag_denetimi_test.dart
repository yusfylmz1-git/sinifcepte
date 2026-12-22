import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:sinifcepte/core/cloud/bulut_hatasi.dart';
import 'package:sinifcepte/core/storage/prefs_service.dart';
import 'package:sinifcepte/features/parent_portal/data/models/parent_link_model.dart';
import 'package:sinifcepte/features/parent_portal/data/repositories/cloud_token_repository.dart';
import 'package:sinifcepte/features/parent_portal/data/repositories/parent_token_repository.dart';
import 'package:sinifcepte/features/parent_portal/data/services/kapanan_bag_denetimi.dart';

/// Veli kabuğunun açılış denetimi: bulutta olmayan bağ telefondan düşer,
/// sebebi veliye söylenir (1 Aralık 2026, V9). Taşınan bağ (A5, 23 Aralık
/// 2026) sessiz düşer: kullanıcı kararı "veli hiçbir şey görmez".
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const veli = 'veliAyse';
  const ogretmen = 'teacherAhmet';
  const sinif = 'cls_${ogretmen}_43';

  ParentLinkModel bag(String ogrenci, {String ad = ''}) => ParentLinkModel(
        id: '${veli}_stu_${ogretmen}_$ogrenci',
        parentUserId: veli,
        parentName: 'Ayşe AKBAY',
        studentId: 0,
        studentName: ad.isEmpty ? 'Öğrenci $ogrenci' : ad,
        studentNumber: 1,
        schoolId: '1',
        schoolName: 'Okul',
        classId: 0,
        className: '5-A',
        relation: 'Anne',
        linkedAt: DateTime(2026, 11, 1),
        linkedViaTokenCode: '',
        status: 'active',
        classCloudId: sinif,
        studentCloudId: 'stu_${ogretmen}_$ogrenci',
        teacherUid: ogretmen,
      );

  late ParentTokenRepository yerel;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PrefsService.resetCache();
    yerel = ParentTokenRepository();
  });

  Future<List<String>> telefondakiler() async => [
        for (final c in await yerel.getMyConnectedChildren(parentUid: veli)) c.studentCloudId,
      ];

  test('KRITIK (A5): yeni kayda taşınan bağ sessiz düşer, liste yine de yenilenir', () async {
    final eski = bag('r1eski', ad: 'Elif KAYA');
    final yeni = bag('r2yeni', ad: 'Elif KAYA');
    await yerel.cacheParentLinkLocally(eski);
    await yerel.cacheParentLinkLocally(yeni);
    final bulut = _SahteBulut(
      durumlar: {eski.studentCloudId: BagDurumu.kaldirilmis, yeni.studentCloudId: BagDurumu.buluttaVar},
      sebepler: {eski.id: BagKapanisSebebi.tasindi},
    );

    final sonuc = await kapananBaglariDenetle(cocuklar: [eski, yeni], yerel: yerel, bulut: bulut);

    expect(sonuc.bildirilecek, isEmpty, reason: 'kullanıcı kararı: veliye hiçbir şey söylenmez');
    expect(sonuc.degisti, isTrue, reason: 'yenilenmezse veli aynı çocuğu iki kez görür');
    expect(await telefondakiler(), [yeni.studentCloudId]);
    expect(bulut.silinenNotlar, [eski.id], reason: 'not bulutta kalmasın');
  });

  test('KRITIK (V9): mezun olan çocuğun bağı düşer, sebebi veliye söylenir', () async {
    final b = bag('r1abc', ad: 'Ali VELİ');
    await yerel.cacheParentLinkLocally(b);
    final bulut = _SahteBulut(
      durumlar: {b.studentCloudId: BagDurumu.kaldirilmis},
      sebepler: {b.id: BagKapanisSebebi.mezun},
    );

    final sonuc = await kapananBaglariDenetle(cocuklar: [b], yerel: yerel, bulut: bulut);

    expect(sonuc.degisti, isTrue);
    expect(sonuc.bildirilecek, [(ad: 'Ali VELİ', sebep: BagKapanisSebebi.mezun)]);
    expect(await telefondakiler(), isEmpty);
    expect(bulut.silinenNotlar, [b.id]);
  });

  test('sebep notu yoksa yine söylenir (sebepsiz), silinecek not aranmaz', () async {
    final b = bag('r1abc');
    await yerel.cacheParentLinkLocally(b);
    final bulut = _SahteBulut(durumlar: {b.studentCloudId: BagDurumu.kaldirilmis});

    final sonuc = await kapananBaglariDenetle(cocuklar: [b], yerel: yerel, bulut: bulut);

    expect(sonuc.bildirilecek, [(ad: b.studentName, sebep: null)]);
    expect(bulut.silinenNotlar, isEmpty);
  });

  test('bulutta duran, kurulan ya da okunamayan bağa dokunulmaz', () async {
    final a = bag('r1aaa');
    final k = bag('r2kur');
    final o = bag('r3oku');
    for (final b in [a, k, o]) {
      await yerel.cacheParentLinkLocally(b);
    }
    final bulut = _SahteBulut(durumlar: {
      a.studentCloudId: BagDurumu.buluttaVar,
      k.studentCloudId: BagDurumu.kuruldu,
      o.studentCloudId: BagDurumu.okunamadi,
    });

    final sonuc = await kapananBaglariDenetle(cocuklar: [a, k, o], yerel: yerel, bulut: bulut);

    expect(sonuc.degisti, isFalse);
    expect(sonuc.bildirilecek, isEmpty);
    expect(await telefondakiler(), hasLength(3));
  });
}

class _SahteBulut extends CloudTokenRepository {
  _SahteBulut({required this.durumlar, this.sebepler = const {}});

  final Map<String, BagDurumu> durumlar;
  final Map<String, BagKapanisSebebi> sebepler;
  final silinenNotlar = <String>[];

  @override
  Future<BagDurumu> veliBaginiDenetle({
    required String parentUid,
    required String parentName,
    required String relation,
    required String studentCloudId,
    required int studentNumber,
    required String kod,
  }) async =>
      durumlar[studentCloudId] ?? BagDurumu.okunamadi;

  @override
  Future<({BagKapanisSebebi? sebep, BulutHatasi? hata})> bagKapanisi(String linkId) async =>
      (sebep: sebepler[linkId], hata: null);

  @override
  Future<bool> bagKapanisiniSil(String linkId) async {
    silinenNotlar.add(linkId);
    return true;
  }
}
