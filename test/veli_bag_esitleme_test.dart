import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:sinifcepte/core/cloud/bulut_hatasi.dart';
import 'package:sinifcepte/core/storage/prefs_service.dart';
import 'package:sinifcepte/features/parent_portal/data/models/parent_link_model.dart';
import 'package:sinifcepte/features/parent_portal/data/repositories/cloud_token_repository.dart';
import 'package:sinifcepte/features/parent_portal/data/repositories/parent_token_repository.dart';
import 'package:sinifcepte/features/parent_portal/data/services/veli_bag_esitleme.dart';

/// Velinin çocuk listesi bulutla eşitlenir (A2, 1 Aralık 2026).
///
/// V2: çocuk listesi yalnız telefondan okunuyordu; veli telefon
/// değiştirince ya da uygulamayı silip kurunca çocukları görünmüyordu,
/// oysa bağlar bulutta duruyordu. V1: eski sürüm "bağlantıyı kaldır"ı yalnız
/// telefonda yapıyordu; eşitleme o çocuğu geri getirmemeli.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const veli = 'veliAyse';
  const ogretmen = 'teacherAhmet';
  const sinif = 'cls_${ogretmen}_43';

  ParentLinkModel bag(String ogrenci, {String sinifId = sinif, String durum = 'active'}) => ParentLinkModel(
        id: '${veli}_stu_${ogretmen}_$ogrenci',
        parentUserId: veli,
        parentName: 'Ayşe AKBAY',
        studentId: 0,
        studentName: 'Öğrenci $ogrenci',
        studentNumber: 1,
        schoolId: '1',
        schoolName: 'Okul',
        classId: 0,
        className: '5-A',
        relation: 'Anne',
        linkedAt: DateTime(2026, 11, 1),
        linkedViaTokenCode: '',
        status: durum,
        classCloudId: sinifId,
        studentCloudId: 'stu_${ogretmen}_$ogrenci',
        teacherUid: ogretmen,
      );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PrefsService.resetCache();
  });

  test('KRITIK (V2): yeni telefonda buluttaki çocuklar listeye gelir', () async {
    final yerel = ParentTokenRepository();
    final bulut = _SahteBulut([bag('r1abc'), bag('r2def')]);

    final sonuc = await VeliBagEsitleme(yerel: yerel, bulut: bulut).esitle(veli);

    expect(sonuc.eklenen, 2);
    expect(sonuc.hata, isNull);
    final cocuklar = await yerel.getMyConnectedChildren(parentUid: veli);
    expect([for (final c in cocuklar) c.studentCloudId]..sort(),
        ['stu_${ogretmen}_r1abc', 'stu_${ogretmen}_r2def']);
  });

  test('telefonda olan bağ ikinci kez eklenmez (kimlik aynı)', () async {
    final yerel = ParentTokenRepository();
    await yerel.cacheParentLinkLocally(bag('r1abc'));
    final bulut = _SahteBulut([bag('r1abc')]);

    final sonuc = await VeliBagEsitleme(yerel: yerel, bulut: bulut).esitle(veli);

    expect(sonuc.eklenen, 0);
    expect(await yerel.getMyConnectedChildren(parentUid: veli), hasLength(1));
    expect(bulut.kaldirilan, isEmpty);
  });

  test('KRITIK (V1): telefonda kaldırılmış bağ geri gelmez, buluttan da kaldırılır', () async {
    final yerel = ParentTokenRepository();
    await yerel.cacheParentLinkLocally(bag('r1abc', durum: 'archived'));
    final bulut = _SahteBulut([bag('r1abc')]);

    final sonuc = await VeliBagEsitleme(yerel: yerel, bulut: bulut).esitle(veli);

    expect(sonuc.eklenen, 0);
    expect(sonuc.kapatilan, 1);
    expect(await yerel.getMyConnectedChildren(parentUid: veli), isEmpty, reason: 'velinin isteği');
    expect(bulut.kaldirilan, ['${veli}_stu_${ogretmen}_r1abc']);
    expect(bulut.erisimKaldi, [false]);
    expect(bulut.kodlar, [''], reason: 'veli kodu kapatamaz; kural izin vermez');
    expect(bulut.sebepler, [null], reason: 'velinin kendi kaldırması; sebep notu yok');
  });

  test('kaldırılan çocuğun kardeşi aynı sınıftaysa duyuru erişimi kalır', () async {
    final yerel = ParentTokenRepository();
    await yerel.cacheParentLinkLocally(bag('r1abc', durum: 'archived'));
    await yerel.cacheParentLinkLocally(bag('r2def'));
    final bulut = _SahteBulut([bag('r1abc'), bag('r2def')]);

    await VeliBagEsitleme(yerel: yerel, bulut: bulut).esitle(veli);

    expect(bulut.kaldirilan, ['${veli}_stu_${ogretmen}_r1abc']);
    expect(bulut.erisimKaldi, [true]);
  });

  test('KRITIK (Ö4, A5): öğretmen öğrenciyi başka şubesine taşıyınca velinin telefonu da yeni şubeye geçer', () async {
    final yerel = ParentTokenRepository();
    await yerel.cacheParentLinkLocally(bag('r1abc').copyWith(linkedViaTokenCode: 'KOD-1234'));
    final yeniSube = bag('r1abc', sinifId: 'cls_${ogretmen}_44').copyWith(className: '5-B');
    final bulut = _SahteBulut([yeniSube]);

    final sonuc = await VeliBagEsitleme(yerel: yerel, bulut: bulut).esitle(veli);

    expect(sonuc.guncellenen, 1);
    expect(sonuc.eklenen, 0);
    final cocuk = (await yerel.getMyConnectedChildren(parentUid: veli)).single;
    expect(cocuk.classCloudId, 'cls_${ogretmen}_44', reason: 'yoksa veli eski şubenin odasına yazardı');
    expect(cocuk.className, '5-B');
    expect(cocuk.linkedViaTokenCode, 'KOD-1234', reason: 'telefondaki kayıtlı kod korunur');

    // İkinci eşitlemede değişiklik yok.
    expect((await VeliBagEsitleme(yerel: yerel, bulut: bulut).esitle(veli)).guncellenen, 0);
  });

  test('KRITIK (Ö11): öğretmen adı/numarayı düzeltince velinin telefonunda da düzelir', () async {
    final yerel = ParentTokenRepository();
    await yerel.cacheParentLinkLocally(bag('r1abc').copyWith(linkedViaTokenCode: 'KOD-1234'));
    final duzeltilen = bag('r1abc').copyWith(studentName: 'Ali Can KAYA', studentNumber: 462);
    final bulut = _SahteBulut([duzeltilen]);

    final sonuc = await VeliBagEsitleme(yerel: yerel, bulut: bulut).esitle(veli);

    expect(sonuc.guncellenen, 1);
    final cocuk = (await yerel.getMyConnectedChildren(parentUid: veli)).single;
    expect(cocuk.studentName, 'Ali Can KAYA');
    expect(cocuk.studentNumber, 462);
    expect(cocuk.className, '5-A');
    expect(cocuk.linkedViaTokenCode, 'KOD-1234');
    expect((await VeliBagEsitleme(yerel: yerel, bulut: bulut).esitle(veli)).guncellenen, 0);
  });

  test('buluttaki bağda ad boşsa (eski kayıt) telefondaki ad silinmez', () async {
    final yerel = ParentTokenRepository();
    await yerel.cacheParentLinkLocally(bag('r1abc'));
    final bulut = _SahteBulut([bag('r1abc').copyWith(studentName: '', studentNumber: 0)]);

    expect((await VeliBagEsitleme(yerel: yerel, bulut: bulut).esitle(veli)).guncellenen, 0);
    expect((await yerel.getMyConnectedChildren(parentUid: veli)).single.studentName, 'Öğrenci r1abc');
  });

  test('KRITIK: bulut okunamazsa (internet yok, kural yayında değil) liste olduğu gibi kalır', () async {
    final yerel = ParentTokenRepository();
    await yerel.cacheParentLinkLocally(bag('r1abc'));
    final bulut = _SahteBulut(const [], okumaHatasi: BulutHatasi.izin);

    final sonuc = await VeliBagEsitleme(yerel: yerel, bulut: bulut).esitle(veli);

    expect(sonuc.hata, BulutHatasi.izin);
    expect(await yerel.getMyConnectedChildren(parentUid: veli), hasLength(1));
    expect(bulut.kaldirilan, isEmpty);
  });
}

class _SahteBulut extends CloudTokenRepository {
  _SahteBulut(this.baglar, {this.okumaHatasi});

  final List<ParentLinkModel> baglar;
  final BulutHatasi? okumaHatasi;
  final kaldirilan = <String>[];
  final erisimKaldi = <bool>[];
  final sebepler = <BagKapanisSebebi?>[];
  final kodlar = <String>[];

  @override
  Future<({List<BulutVeliBagi> baglar, BulutHatasi? hata})> velininBaglari(String parentUid) async {
    if (okumaHatasi != null) return (baglar: const <BulutVeliBagi>[], hata: okumaHatasi);
    return (
      baglar: [for (final b in baglar) BulutVeliBagi(bag: b, codeHash: 'h_${b.id}')],
      hata: null,
    );
  }

  @override
  Future<BulutHatasi?> bagiKaldir(BulutVeliBagi b, {required bool erisimKalsin, BagKapanisSebebi? sebep}) async {
    sebepler.add(sebep);
    kaldirilan.add(b.bag.id);
    erisimKaldi.add(erisimKalsin);
    kodlar.add(b.codeHash);
    return null;
  }
}
