import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:sinifcepte/core/cloud/bulut_hatasi.dart';
import 'package:sinifcepte/core/storage/prefs_service.dart';
import 'package:sinifcepte/features/auth_profile/data/repositories/school_directory_repository.dart';
import 'package:sinifcepte/features/parent_portal/data/models/parent_link_model.dart';
import 'package:sinifcepte/features/parent_portal/data/models/parent_token_model.dart';
import 'package:sinifcepte/features/parent_portal/data/repositories/cloud_communication_repository.dart';
import 'package:sinifcepte/features/parent_portal/data/repositories/cloud_token_repository.dart';
import 'package:sinifcepte/features/parent_portal/data/repositories/devir_deposu.dart';
import 'package:sinifcepte/features/parent_portal/data/repositories/parent_token_repository.dart';
import 'package:sinifcepte/features/parent_portal/data/services/bekleyen_veli_isleri.dart';
import 'package:sinifcepte/features/parent_portal/data/services/student_lifecycle_coordinator.dart';
import 'package:sinifcepte/features/parent_portal/data/services/student_lifecycle_policy.dart';

/// İnternet yokken yarım kalan veli işleri (A5, H9, 23 Aralık 2026).
///
/// Eskiden öğrenci internetsizken silinir, mezun edilir ya da şubesi
/// değişirse bulut adımı düşüyor ve bir daha denenmiyordu: mezun ve tayinde
/// veli bağı süresiz açık kalıyordu. Çevrimdışı önbellek yüzünden bağ sorgusu
/// internetsizken BOŞ dönüp "kapatılacak bağ yok" dedirtiyordu.
///
/// Ayrıca şube taşıma (Ö4) hiç çalışmıyordu: bağlar öğretmenin telefonunda
/// aranıyordu (orada boş) ve kural öğretmene velinin bağını değiştirtmiyordu.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const ogretmen = 'teacherAhmet';
  const baskaOgretmen = 'teacherBaskaa';
  const sinif5A = 'cls_${ogretmen}_28';
  const sinif5B = 'cls_${ogretmen}_29';

  BulutVeliBagi bag(String veli, int ogrenci, {String sinif = sinif5A, String kod = ''}) => BulutVeliBagi(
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

  BekleyenVeliIsleri kuyruk(
    _SahteBulut bulut, {
    _SahteIletisim? iletisim,
    _SahteTasima? tasima,
    _SahteDizin? dizin,
    List<int> eskiOkul = const [],
  }) =>
      BekleyenVeliIsleri(
        bulut: bulut,
        iletisim: iletisim ?? _SahteIletisim(),
        tasima: tasima ?? _SahteTasima(),
        dizin: dizin ?? _SahteDizin(),
        eskiOkulOgrencileri: () async => eskiOkul,
      );

  group('ayrılış (silme, mezuniyet, nakil)', () {
    test('KRITIK: internetsiz silinen öğrencinin bağı ve kodu internet gelince kapanır', () async {
      final bulut = _SahteBulut([bag('veliA', 7, kod: 'h7')], okumaHatasi: BulutHatasi.ulasilamadi);
      final bekleyen = kuyruk(bulut);
      final k = StudentLifecycleCoordinator(
        cloud: bulut,
        tokens: _SahteYerel({7: ['h7', 'h7b']}),
        bekleyen: bekleyen,
      );

      final sonuc = await k.handleDeparture(studentId: 7, reason: DepartureReason.deleted, teacherUid: ogretmen);

      expect(sonuc.cloudSynced, isFalse);
      expect(sonuc.bekliyor, isTrue);
      expect(sonuc.summary, contains('internet gelince kendiliğinden kapanacak'));
      expect(bulut.kaldirilan, isEmpty);
      final isler = await bekleyen.liste();
      expect(isler, hasLength(1));
      expect(isler.single.veri['ogrenciler'], ['stu_${ogretmen}_7']);
      expect(isler.single.veri['sebep'], 'silindi');
      expect(isler.single.veri['kodlar'], ['h7', 'h7b'], reason: 'öğrenci silinince kod özetleri kaybolur');

      // İnternet geldi.
      bulut.okumaHatasi = null;
      expect(await bekleyen.calistir(ogretmen), 0);
      expect(bulut.kaldirilan, ['veliA_stu_${ogretmen}_7']);
      expect(bulut.sebepler, [BagKapanisSebebi.silindi], reason: 'veliye sebep yine söylenir');
      expect(bulut.sunucudanOkundu, everyElement(isTrue), reason: 'önbellek internetsizken boş döner');
      expect(bulut.kapatilanKodlar, ['h7', 'h7b']);
      expect(await bekleyen.liste(), isEmpty);
    });

    test('KRITIK: internetsiz mezuniyette her öğrenci saklanır, sebep "mezun"', () async {
      final bulut = _SahteBulut(
        [bag('veliA', 1), bag('veliB', 2), bag('veliC', 9, sinif: sinif5B)],
        okumaHatasi: BulutHatasi.zamanAsimi,
      );
      final bekleyen = kuyruk(bulut);
      final k = StudentLifecycleCoordinator(cloud: bulut, tokens: _SahteYerel(const {}), bekleyen: bekleyen);

      final sonuc = await k.handleClassGraduation(studentIds: [1, 2], teacherUid: ogretmen);
      expect(sonuc.cloudSynced, isFalse);
      expect(sonuc.bekliyor, isTrue);
      expect(await bekleyen.liste(), hasLength(2));

      bulut.okumaHatasi = null;
      expect(await bekleyen.calistir(ogretmen), 0);
      expect(bulut.kaldirilan.toSet(), {'veliA_stu_${ogretmen}_1', 'veliB_stu_${ogretmen}_2'});
      expect(bulut.sebepler, everyElement(BagKapanisSebebi.mezun));
      expect(bulut.sorguSayisi, 2, reason: 'mezuniyette 1, iki iş için tek okuma');
    });

    test('internet hâlâ yoksa iş kalır (deneme sayısı artar); bağ zaten kapanmışsa iş biter', () async {
      final bulut = _SahteBulut(const [], okumaHatasi: BulutHatasi.ulasilamadi);
      final bekleyen = kuyruk(bulut);
      await bekleyen.kapatEkle(uid: ogretmen, ogrenciler: ['stu_${ogretmen}_7'], sebep: BagKapanisSebebi.nakil);

      expect(await bekleyen.calistir(ogretmen), 1);
      expect((await bekleyen.liste()).single.deneme, 1);

      bulut.okumaHatasi = null; // bağ bu arada başka yoldan kapanmış
      expect(await bekleyen.calistir(ogretmen), 0);
      expect(bulut.kaldirilan, isEmpty);
      expect(await bekleyen.liste(), isEmpty);
    });

    test('kardeşi aynı sınıfta kalan velinin duyuru erişimi korunur', () async {
      final bulut = _SahteBulut([bag('veliA', 1), bag('veliA', 2)]);
      final bekleyen = kuyruk(bulut);
      await bekleyen.kapatEkle(uid: ogretmen, ogrenciler: ['stu_${ogretmen}_1'], sebep: BagKapanisSebebi.nakil);

      await bekleyen.calistir(ogretmen);
      expect(bulut.kaldirilan, ['veliA_stu_${ogretmen}_1']);
      expect(bulut.erisimKaldi, [true]);
    });

    test('başka hesabın işine dokunulmaz; çalışırken eklenen iş kaybolmaz', () async {
      final bulut = _SahteBulut([bag('veliA', 1)]);
      final bekleyen = kuyruk(bulut);
      await bekleyen.kapatEkle(uid: baskaOgretmen, ogrenciler: ['stu_${baskaOgretmen}_1']);
      await bekleyen.kapatEkle(uid: ogretmen, ogrenciler: ['stu_${ogretmen}_1']);
      // Bağ kapatılırken (iş sürerken) başka bir ekran yeni iş ekler.
      bulut.kaldirirken = () => bekleyen.kapatEkle(uid: ogretmen, ogrenciler: ['stu_${ogretmen}_99']);

      await bekleyen.calistir(ogretmen);

      final kalan = await bekleyen.liste();
      expect(kalan.map((i) => i.uid), unorderedEquals([baskaOgretmen, ogretmen]));
      expect(kalan.firstWhere((i) => i.uid == ogretmen).veri['ogrenciler'], ['stu_${ogretmen}_99']);
    });
  });

  group('şube taşıma (Ö4)', () {
    test('KRITIK: velileri buluttan bulur, odayı kurar, fonksiyonu TEK çağrıda çağırır', () async {
      final bulut = _SahteBulut([bag('veliA', 1), bag('veliB', 2), bag('veliC', 3)]);
      final iletisim = _SahteIletisim();
      final tasima = _SahteTasima();
      final k = StudentLifecycleCoordinator(
        cloud: bulut,
        tokens: _SahteYerel(const {}),
        iletisim: iletisim,
        tasima: tasima,
        bekleyen: kuyruk(bulut),
      );

      final sonuc = await k.handleClassChange(
        studentIds: [1, 2],
        oldClassId: 28,
        newClassId: 29,
        newClassName: '5-B',
        teacherUid: ogretmen,
        teacherName: 'Ahmet Öğretmen',
      );

      expect(sonuc.cloudSynced, isTrue);
      expect(sonuc.affectedParents, 2, reason: 'eskiden öğretmenin telefonunda aranıyordu: hep 0');
      expect(iletisim.kurulanOdalar, [sinif5B]);
      expect(tasima.cagrilar, hasLength(1));
      expect([for (final t in tasima.cagrilar.single) '${t.eski}>${t.yeni}@${t.sinif}'], [
        'stu_${ogretmen}_1>stu_${ogretmen}_1@$sinif5B',
        'stu_${ogretmen}_2>stu_${ogretmen}_2@$sinif5B',
      ]);
      expect(bulut.sunucudanOkundu, [true]);
    });

    test('KRITIK: internetsizken iş oda bilgisiyle saklanır, internet gelince tamamlanır', () async {
      final bulut = _SahteBulut([bag('veliA', 1)], okumaHatasi: BulutHatasi.ulasilamadi);
      final iletisim = _SahteIletisim();
      final tasima = _SahteTasima();
      final bekleyen = kuyruk(bulut, iletisim: iletisim, tasima: tasima);
      final k = StudentLifecycleCoordinator(
        cloud: bulut,
        tokens: _SahteYerel(const {}),
        iletisim: iletisim,
        tasima: tasima,
        bekleyen: bekleyen,
      );

      final sonuc = await k.handleClassChange(
        studentIds: [1],
        oldClassId: 28,
        newClassId: 29,
        newClassName: '5-B',
        teacherUid: ogretmen,
        teacherName: 'Ahmet Öğretmen',
        schoolId: '712345',
      );
      expect(sonuc.cloudSynced, isFalse);
      expect(sonuc.bekliyor, isTrue);
      expect(tasima.cagrilar, isEmpty);

      bulut.okumaHatasi = null;
      expect(await bekleyen.calistir(ogretmen), 0);
      expect(iletisim.kurulanOdalar, [sinif5B], reason: 'oda taşımadan önce kurulur');
      expect(iletisim.odaOkulu, ['712345']);
      expect(tasima.cagrilar.single.single.sinif, sinif5B);
    });

    test('sunucu reddederse iş saklanmaz (yeniden denemek işe yaramaz); geçici hatada saklanır', () async {
      for (final kalici in [true, false]) {
        SharedPreferences.setMockInitialValues({});
        PrefsService.resetCache();
        final bulut = _SahteBulut([bag('veliA', 1)]);
        final bekleyen = kuyruk(bulut);
        final k = StudentLifecycleCoordinator(
          cloud: bulut,
          tokens: _SahteYerel(const {}),
          iletisim: _SahteIletisim(),
          tasima: _SahteTasima(hata: 'reddedildi', kalici: kalici),
          bekleyen: bekleyen,
        );
        final sonuc = await k.handleClassChange(
          studentIds: [1],
          oldClassId: 28,
          newClassId: 29,
          newClassName: '5-B',
          teacherUid: ogretmen,
        );
        expect(sonuc.cloudSynced, isFalse);
        expect(sonuc.bekliyor, !kalici);
        expect(await bekleyen.liste(), kalici ? isEmpty : hasLength(1));
      }
    });

    test('KRITIK (Ö11): ad/numara düzeltmede şube aynı kalır; ad ve numara fonksiyona gider', () async {
      final bulut = _SahteBulut([bag('veliA', 1)]);
      final tasima = _SahteTasima();
      final yerel = _SahteYerel(const {});
      final k = StudentLifecycleCoordinator(
        cloud: bulut,
        tokens: yerel,
        iletisim: _SahteIletisim(),
        tasima: tasima,
        bekleyen: kuyruk(bulut),
      );

      final sonuc = await k.handleClassChange(
        studentIds: [1],
        oldClassId: 28,
        newClassId: 28,
        newClassName: '5-A',
        teacherUid: ogretmen,
        kimlikler: {1: (ad: 'Ali Can KAYA', no: 462)},
      );

      expect(sonuc.cloudSynced, isTrue);
      final t = tasima.cagrilar.single.single;
      expect('${t.eski}>${t.yeni}@${t.sinif}', 'stu_${ogretmen}_1>stu_${ogretmen}_1@$sinif5A');
      expect(t.ogrenciAdi, 'Ali Can KAYA');
      expect(t.okulNo, 462);
      expect(yerel.tasinan, isEmpty, reason: 'şube değişmedi');

      // Düzeltme yoksa aynı şubeye "taşıma" bir şey yapmaz.
      await k.handleClassChange(studentIds: [1], oldClassId: 28, newClassId: 28, newClassName: '5-A', teacherUid: ogretmen);
      expect(tasima.cagrilar, hasLength(1));
    });

    test('Ö11 internetsiz: ad ve numara bekleyen işle saklanır, internet gelince gider', () async {
      final bulut = _SahteBulut([bag('veliA', 1)], okumaHatasi: BulutHatasi.ulasilamadi);
      final tasima = _SahteTasima();
      final iletisim = _SahteIletisim();
      final bekleyen = kuyruk(bulut, iletisim: iletisim, tasima: tasima);
      final k = StudentLifecycleCoordinator(
        cloud: bulut,
        tokens: _SahteYerel(const {}),
        iletisim: iletisim,
        tasima: tasima,
        bekleyen: bekleyen,
      );
      final sonuc = await k.handleClassChange(
        studentIds: [1],
        oldClassId: 28,
        newClassId: 28,
        newClassName: '5-A',
        teacherUid: ogretmen,
        kimlikler: {1: (ad: 'Ali Can KAYA', no: 462)},
      );
      expect(sonuc.bekliyor, isTrue);

      bulut.okumaHatasi = null;
      expect(await bekleyen.calistir(ogretmen), 0);
      expect(tasima.cagrilar.single.single.ogrenciAdi, 'Ali Can KAYA');
      expect(tasima.cagrilar.single.single.okulNo, 462);
    });

    test('şube taşımada telefondaki kayıtlar yeni şubeye geçer', () async {
      final bulut = _SahteBulut(const []);
      final yerel = _SahteYerel(const {});
      final k = StudentLifecycleCoordinator(
        cloud: bulut,
        tokens: yerel,
        iletisim: _SahteIletisim(),
        tasima: _SahteTasima(),
        bekleyen: kuyruk(bulut),
      );
      await k.handleClassChange(studentIds: [1], oldClassId: 28, newClassId: 29, newClassName: '5-B', teacherUid: ogretmen);
      expect(yerel.tasinan, [1]);
    });

    test('velisi ve kodu olmayan öğrenci için fonksiyon çağrılmaz; kodu varsa çağrılır', () async {
      final bulut = _SahteBulut([bag('veliA', 5)]);
      final tasima = _SahteTasima();
      final k = StudentLifecycleCoordinator(
        cloud: bulut,
        tokens: _SahteYerel({2: ['h2']}),
        iletisim: _SahteIletisim(),
        tasima: tasima,
        bekleyen: kuyruk(bulut),
      );
      await k.handleClassChange(studentIds: [1], oldClassId: 28, newClassId: 29, newClassName: '5-B', teacherUid: ogretmen);
      expect(tasima.cagrilar, isEmpty);
      await k.handleClassChange(studentIds: [2], oldClassId: 28, newClassId: 29, newClassName: '5-B', teacherUid: ogretmen);
      expect(tasima.cagrilar, hasLength(1), reason: 'kod sonra girilirse doğru şubeye bağlansın');
    });

    test('yeni şubenin odası kurulamazsa taşıma çağrılmaz, iş saklanır; kuyruk da odasız taşımaz', () async {
      final bulut = _SahteBulut([bag('veliA', 1)]);
      final iletisim = _SahteIletisim()..odaBozuk = true;
      final tasima = _SahteTasima();
      final bekleyen = kuyruk(bulut, iletisim: iletisim, tasima: tasima);
      final k = StudentLifecycleCoordinator(
        cloud: bulut,
        tokens: _SahteYerel(const {}),
        iletisim: iletisim,
        tasima: tasima,
        bekleyen: bekleyen,
      );

      final sonuc = await k.handleClassChange(
        studentIds: [1],
        oldClassId: 28,
        newClassId: 29,
        newClassName: '5-B',
        teacherUid: ogretmen,
      );

      expect(tasima.cagrilar, isEmpty, reason: 'oda yokken veli yeni şubede kimsesiz kalırdı');
      expect(sonuc.bekliyor, isTrue);
      expect(await bekleyen.calistir(ogretmen), 1);
      expect(tasima.cagrilar, isEmpty);

      iletisim.odaBozuk = false;
      expect(await bekleyen.calistir(ogretmen), 0);
      expect(iletisim.kurulanOdalar, [sinif5B]);
      expect(tasima.cagrilar, hasLength(1));
    });

    test('bekleyen taşıma işi: sunucu reddederse bırakılır, geçici hatada kalır', () async {
      final bulut = _SahteBulut(const []);
      final tasima = _SahteTasima(hata: 'yok', kalici: false);
      final bekleyen = kuyruk(bulut, tasima: tasima);
      await bekleyen.tasiEkle(uid: ogretmen, tasimalar: const [
        BagTasima(eski: 'stu_${ogretmen}_1', yeni: 'stu_${ogretmen}_1', sinif: sinif5B, sinifAdi: '5-B'),
      ]);
      expect(await bekleyen.calistir(ogretmen), 1);
      tasima.kalici = true;
      expect(await bekleyen.calistir(ogretmen), 0);
      expect(await bekleyen.liste(), isEmpty);
    });
  });

  group('tayin', () {
    test('KRITIK: kadro okunamazsa iş kalır; sonra yalnız eski okulun kadrolarından çıkılır', () async {
      final iletisim = _SahteIletisim(kadroBozuk: true, kadro: const [
        KadroSinifi(classCloudId: 'cls_x_1', className: '6-A', homeroomTeacherName: 'A', branch: 'Mat', schoolId: '111'),
        KadroSinifi(classCloudId: 'cls_y_2', className: '7-B', homeroomTeacherName: 'B', branch: 'Mat', schoolId: '222'),
        KadroSinifi(classCloudId: 'cls_z_3', className: '8-C', homeroomTeacherName: 'C', branch: 'Mat'),
      ]);
      final dizin = _SahteDizin();
      final bekleyen = kuyruk(_SahteBulut(const []), iletisim: iletisim, dizin: dizin);
      await bekleyen.tayinEkle(uid: ogretmen, eskiOkulId: '111');

      expect(await bekleyen.calistir(ogretmen), 1);
      expect(iletisim.sunucudanKadro, [true], reason: 'önbellek internetsizken "kadro yok" derdi');

      iletisim.kadroBozuk = false;
      expect(await bekleyen.calistir(ogretmen), 0);
      expect(iletisim.cikilan, ['cls_x_1', 'cls_z_3'], reason: 'yeni okulun (222) kadrosuna dokunulmaz');
      expect(dizin.cikilan, ['111/$ogretmen']);
    });
  });

  group('eski okul mutabakatı', () {
    test('eski okul sınıfında açık kalan bağ kapanır (sebep tayin); günde bir denenir', () async {
      final bulut = _SahteBulut([bag('veliA', 5), bag('veliB', 6)]);
      final bekleyen = kuyruk(bulut, eskiOkul: [5]);

      await bekleyen.calistir(ogretmen);
      expect(bulut.kaldirilan, ['veliA_stu_${ogretmen}_5']);
      expect(bulut.sebepler, [BagKapanisSebebi.tayin]);

      await bekleyen.calistir(ogretmen);
      expect(bulut.sorguSayisi, 1, reason: 'aynı gün ikinci kez sorgulanmaz');
    });

    test('eski okul sınıfı yoksa bulut hiç okunmaz', () async {
      final bulut = _SahteBulut([bag('veliA', 5)]);
      await kuyruk(bulut).calistir(ogretmen);
      expect(bulut.sorguSayisi, 0);
    });
  });
}

class _SahteBulut extends CloudTokenRepository {
  _SahteBulut(List<BulutVeliBagi> baglar, {this.okumaHatasi}) : baglar = [...baglar];

  final List<BulutVeliBagi> baglar;
  BulutHatasi? okumaHatasi;
  Future<void> Function()? kaldirirken;
  final kaldirilan = <String>[];
  final erisimKaldi = <bool>[];
  final sebepler = <BagKapanisSebebi?>[];
  final kapatilanKodlar = <String>[];
  final sunucudanOkundu = <bool>[];
  var sorguSayisi = 0;

  @override
  Future<({List<BulutVeliBagi> baglar, BulutHatasi? hata})> ogretmeninBaglari(
    String teacherUid, {
    bool sunucudan = false,
  }) async {
    sorguSayisi++;
    sunucudanOkundu.add(sunucudan);
    if (okumaHatasi != null) return (baglar: const <BulutVeliBagi>[], hata: okumaHatasi);
    return (baglar: [...baglar], hata: null);
  }

  @override
  Future<BulutHatasi?> bagiKaldir(BulutVeliBagi b, {required bool erisimKalsin, BagKapanisSebebi? sebep}) async {
    await kaldirirken?.call();
    kaldirilan.add(b.bag.id);
    erisimKaldi.add(erisimKalsin);
    sebepler.add(sebep);
    baglar.removeWhere((o) => o.bag.id == b.bag.id);
    return null;
  }

  @override
  Future<BulutHatasi?> koduKapat(String codeHash) async {
    kapatilanKodlar.add(codeHash);
    return null;
  }

  @override
  Future<bool> revokeToken(String codeHash) async => okumaHatasi == null;
}

/// Öğretmenin telefonundaki kodlar (öğrenci → kod özetleri).
class _SahteYerel extends ParentTokenRepository {
  _SahteYerel(this.kodlar);
  final Map<int, List<String>> kodlar;
  final tasinan = <int>[];

  @override
  Future<void> moveStudentTokensAndLinks({
    required int studentId,
    required int newClassId,
    required String newClassName,
  }) {
    tasinan.add(studentId);
    return super.moveStudentTokensAndLinks(studentId: studentId, newClassId: newClassId, newClassName: newClassName);
  }

  @override
  Future<List<ParentTokenModel>> getTokensForStudent(int studentId) async => [
        for (final h in kodlar[studentId] ?? const <String>[])
          ParentTokenModel(
            id: h,
            schoolId: '1',
            schoolName: 'Okul',
            classId: 28,
            className: '5-A',
            studentId: studentId,
            studentName: 'Öğrenci',
            studentNumber: studentId,
            code: 'KOD',
            codeHash: h,
            secondFactorHash: '',
            createdAt: DateTime(2026, 11, 1),
            expiresAt: DateTime(2027, 11, 1),
            qrPayload: '',
          ),
      ];
}

class _SahteIletisim extends CloudCommunicationRepository {
  _SahteIletisim({this.kadro = const [], this.kadroBozuk = false});
  final List<KadroSinifi> kadro;
  bool kadroBozuk;
  bool odaBozuk = false;
  final kurulanOdalar = <String>[];
  final odaOkulu = <String>[];
  final cikilan = <String>[];
  final sunucudanKadro = <bool>[];

  @override
  Future<bool> ensureClassRoom({
    required String classCloudId,
    required String className,
    required String teacherUid,
    required String teacherName,
    String schoolId = '',
    String schoolName = '',
    String meetingDay = '',
    String meetingTime = '',
  }) async {
    if (odaBozuk) return false;
    kurulanOdalar.add(classCloudId);
    odaOkulu.add(schoolId);
    return true;
  }

  @override
  Future<List<KadroSinifi>> fetchMyStaffClasses(String teacherUid, {bool sunucudan = false}) async {
    sunucudanKadro.add(sunucudan);
    if (kadroBozuk) throw Exception('bağlantı yok');
    return kadro;
  }

  @override
  Future<bool> kadrodanCik({required String classCloudId, required String teacherUid}) async {
    cikilan.add(classCloudId);
    return true;
  }
}

class _SahteTasima extends DevirDeposu {
  _SahteTasima({this.hata, this.kalici = false});
  final String? hata;
  bool kalici;
  final cagrilar = <List<BagTasima>>[];

  @override
  Future<({int tasinan, String? hata, bool kalici})> baglariTasi(List<BagTasima> tasimalar) async {
    cagrilar.add(tasimalar);
    return (tasinan: hata == null ? tasimalar.length : 0, hata: hata, kalici: kalici);
  }
}

class _SahteDizin extends SchoolDirectoryRepository {
  final cikilan = <String>[];

  @override
  Future<bool> dizindenCik({required String teacherUid, required String schoolId}) async {
    cikilan.add('$schoolId/$teacherUid');
    return true;
  }
}
