import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:sinifcepte/core/cloud/bulut_hatasi.dart';
import 'package:sinifcepte/core/storage/prefs_service.dart';
import 'package:sinifcepte/features/parent_portal/data/models/parent_link_model.dart';
import 'package:sinifcepte/features/parent_portal/data/repositories/cloud_token_repository.dart';
import 'package:sinifcepte/features/parent_portal/data/services/student_lifecycle_coordinator.dart';
import 'package:sinifcepte/features/parent_portal/data/services/student_lifecycle_policy.dart';

/// Öğrenci ya da sınıf silinince velinin BULUTTAKİ bağı kaldırılır.
///
/// 1 Aralık 2026, telefonda: sınıf silme yalnız telefondaki satırı
/// siliyordu; öğrenci silmede de bağlar öğretmenin CİHAZINDA aranıyordu
/// (bağ velinin cihazında tutulur, öğretmeninkinde liste boş). Sonuç:
/// veli silinmiş sınıfın kutusuna yazıyor, mesajlar öğretmene hiç
/// ulaşmıyor, silinmiş öğrencinin velisi erişimini koruyordu.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const ogretmen = 'teacherAhmet';
  const eskiSinif = 'cls_${ogretmen}_28';
  const yeniSinif = 'cls_${ogretmen}_43';

  BulutVeliBagi bag(String veli, int ogrenci, String sinif, {String kod = ''}) =>
      BulutVeliBagi(
        bag: ParentLinkModel(
          id: '${veli}_stu_${ogretmen}_$ogrenci',
          parentUserId: veli,
          parentName: 'Veli',
          studentId: ogrenci,
          studentName: 'Öğrenci $ogrenci',
          studentNumber: ogrenci,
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
        ),
        codeHash: kod,
      );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PrefsService.resetCache();
  });

  test('KRITIK: öğrenci silinince buluttaki bağ BULUTTAN bulunup kaldırılır',
      () async {
    final bulut = _SahteBulut([
      bag('veliA', 363, eskiSinif, kod: 'h363'),
      bag('veliB', 720, yeniSinif),
    ]);
    final k = StudentLifecycleCoordinator(cloud: bulut);

    final sonuc = await k.handleDeparture(
      studentId: 363,
      reason: DepartureReason.deleted,
      teacherUid: ogretmen,
    );

    expect(bulut.kaldirilan, ['veliA_stu_${ogretmen}_363'],
        reason: 'bağ cihazda arandığı için bulutta kalıyordu');
    expect(bulut.erisimKaldi, [false]);
    expect(bulut.sebepler, [BagKapanisSebebi.silindi], reason: 'veliye sebep söylenir (V9)');
    expect(sonuc.affectedParents, 1);
    expect(sonuc.cloudSynced, isTrue);
  });

  test('aynı sınıfta başka çocuğu olan velinin duyuru erişimi korunur', () async {
    final bulut = _SahteBulut([
      bag('veliA', 363, yeniSinif),
      bag('veliA', 364, yeniSinif), // kardeş
    ]);
    final k = StudentLifecycleCoordinator(cloud: bulut);

    await k.handleDeparture(
      studentId: 363,
      reason: DepartureReason.deleted,
      teacherUid: ogretmen,
    );

    expect(bulut.kaldirilan, ['veliA_stu_${ogretmen}_363']);
    expect(bulut.erisimKaldi, [true], reason: 'kardeşin duyuruları kesilirdi');
  });

  test('KRITIK: sınıf silinince her öğrencinin bağı kalkar, bağlar bir kez okunur',
      () async {
    final bulut = _SahteBulut([
      bag('veliA', 1, eskiSinif),
      bag('veliB', 2, eskiSinif),
      bag('veliC', 9, yeniSinif), // başka sınıf: dokunulmaz
    ]);
    final k = StudentLifecycleCoordinator(cloud: bulut);

    final sonuc = await k.handleClassDeletion(
      studentIds: [1, 2],
      teacherUid: ogretmen,
    );

    expect(bulut.kaldirilan.toSet(), {
      'veliA_stu_${ogretmen}_1',
      'veliB_stu_${ogretmen}_2',
    });
    expect(bulut.sorguSayisi, 1, reason: 'öğrenci başına ayrı sorgu olmasın');
    expect(sonuc.affectedParents, 2);
  });

  test('bulut okunamazsa "buluta ulaşılamadı" denir', () async {
    final bulut = _SahteBulut(const [], okumaHatasi: BulutHatasi.ulasilamadi);
    final k = StudentLifecycleCoordinator(cloud: bulut);

    final sonuc = await k.handleClassDeletion(studentIds: [1], teacherUid: ogretmen);

    expect(sonuc.cloudSynced, isFalse);
  });
}

class _SahteBulut extends CloudTokenRepository {
  _SahteBulut(this.baglar, {this.okumaHatasi});

  final List<BulutVeliBagi> baglar;
  final BulutHatasi? okumaHatasi;
  final kaldirilan = <String>[];
  final erisimKaldi = <bool>[];
  final sebepler = <BagKapanisSebebi?>[];
  var sorguSayisi = 0;

  @override
  Future<({List<BulutVeliBagi> baglar, BulutHatasi? hata})> ogretmeninBaglari(
    String teacherUid, {
    bool sunucudan = false,
  }) async {
    sorguSayisi++;
    if (okumaHatasi != null) {
      return (baglar: const <BulutVeliBagi>[], hata: okumaHatasi);
    }
    return (baglar: baglar, hata: null);
  }

  @override
  Future<BulutHatasi?> bagiKaldir(BulutVeliBagi b, {required bool erisimKalsin, BagKapanisSebebi? sebep}) async {
    sebepler.add(sebep);
    kaldirilan.add(b.bag.id);
    erisimKaldi.add(erisimKalsin);
    return null;
  }

  @override
  Future<bool> revokeToken(String codeHash) async => true;

  @override
  Future<bool> unlinkParent({
    required String parentUid,
    required String studentCloudId,
    required String classCloudId,
  }) async =>
      true;
}
