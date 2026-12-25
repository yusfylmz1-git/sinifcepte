import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:sinifcepte/core/cloud/bulut_hatasi.dart';
import 'package:sinifcepte/core/cloud/cloud_ids.dart';
import 'package:sinifcepte/core/config/app_config.dart';
import 'package:sinifcepte/core/database/database_helper.dart';
import 'package:sinifcepte/core/storage/prefs_service.dart';
import 'package:sinifcepte/data/models/class_model.dart';
import 'package:sinifcepte/data/models/student_model.dart';
import 'package:sinifcepte/data/repositories/class_repository.dart';
import 'package:sinifcepte/data/repositories/student_repository.dart';
import 'package:sinifcepte/features/auth_profile/data/models/teacher_profile_model.dart';
import 'package:sinifcepte/features/auth_profile/data/repositories/school_directory_repository.dart';
import 'package:sinifcepte/features/auth_profile/providers/teacher_profile_provider.dart';
import 'package:sinifcepte/features/classes/providers/class_provider.dart';
import 'package:sinifcepte/features/parent_portal/data/models/parent_link_model.dart';
import 'package:sinifcepte/features/parent_portal/data/repositories/cloud_communication_repository.dart';
import 'package:sinifcepte/features/parent_portal/data/repositories/cloud_token_repository.dart';
import 'package:sinifcepte/features/parent_portal/data/services/student_lifecycle_coordinator.dart';
import 'package:sinifcepte/features/parent_portal/data/services/tayin_servisi.dart';
import 'package:sinifcepte/features/parent_portal/presentation/screens/tayin_ekrani.dart';
import 'package:sinifcepte/features/parent_portal/providers/gelen_kutusu_provider.dart';

/// Tayin (A4, 22 Aralık 2026): öğretmen başka okula atandı.
///
/// Okul değişince hiçbir şey olmuyordu: öğretmen eski okulun dizininde ve
/// kadrolarında kalıyor, eski sınıflarının velileri ona yazmaya devam
/// ediyordu. Kullanıcı kararları: profilde okul değişince sorulur; eski
/// okulda kalan sınıfları öğretmen seçer; sınıflar ayrı grupta kalır, veli
/// bölümü kapalı.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  AppConfig.testDbNameOverride = 'tayin_test.db';
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  const uid = 'ogretmenTayinUid';
  const eskiOkul = 'okul_eski';

  ParentLinkModel bag(String veli, String ogrenci, String sinif) => ParentLinkModel(
        id: '${veli}_$ogrenci',
        parentUserId: veli,
        parentName: 'Veli',
        studentId: 0,
        studentName: 'Öğrenci',
        studentNumber: 1,
        schoolId: eskiOkul,
        schoolName: 'Eski Ortaokulu',
        classId: 0,
        className: '',
        linkedAt: DateTime(2026, 9, 1),
        linkedViaTokenCode: '',
        classCloudId: sinif,
        studentCloudId: ogrenci,
        teacherUid: uid,
      );

  Future<({int a, int b, int ali, int ece})> kur() async {
    SharedPreferences.setMockInitialValues({});
    PrefsService.resetCache();
    await DatabaseHelper.instance.resetForTests();
    final a = await ClassRepository().insertClass(
        const ClassModel(name: '7-A', subject: 'Türkçe', academicYear: '2026-2027', isHomeroom: true));
    final b = await ClassRepository()
        .insertClass(const ClassModel(name: '6-B', subject: 'Türkçe', academicYear: '2026-2027'));
    final ali = await StudentRepository()
        .insertStudent(StudentModel(classId: a, schoolNumber: 1, firstName: 'Ali', lastName: 'KAYA'));
    final ece = await StudentRepository()
        .insertStudent(StudentModel(classId: b, schoolNumber: 2, firstName: 'Ece', lastName: 'TUNA'));
    return (a: a, b: b, ali: ali, ece: ece);
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    PrefsService.resetCache();
  });

  test('KRITIK: yalnız eski okul sınıfları kapanır; eski okulun kadrolarından ve dizininden çıkılır', () async {
    final k = await kur();
    final aliBulut = CloudIds.studentId(teacherUid: uid, localStudentId: k.ali);
    final eceBulut = CloudIds.studentId(teacherUid: uid, localStudentId: k.ece);
    final jeton = _SahteJeton([
      bag('veliA', aliBulut, CloudIds.classId(teacherUid: uid, localClassId: k.a)),
      bag('veliE', eceBulut, CloudIds.classId(teacherUid: uid, localClassId: k.b)),
    ]);
    final iletisim = _SahteIletisim(const [
      KadroSinifi(classCloudId: 'cls_x_1', className: '5-C', homeroomTeacherName: 'X', branch: 'T', schoolId: eskiOkul),
      KadroSinifi(classCloudId: 'cls_y_2', className: '8-D', homeroomTeacherName: 'Y', branch: 'T', schoolId: 'okul_yeni'),
      KadroSinifi(classCloudId: 'cls_z_3', className: '6-E', homeroomTeacherName: 'Z', branch: 'T'),
    ]);
    final dizin = _SahteDizin();

    final s = await TayinServisi(
      koordinator: StudentLifecycleCoordinator(cloud: jeton),
      iletisim: iletisim,
      dizin: dizin,
    ).uygula(eskiOkulSiniflari: [k.a], eskiOkulId: eskiOkul, eskiOkulAdi: 'Eski Ortaokulu', uid: uid);

    expect(jeton.kaldirilan, ['veliA_$aliBulut'], reason: 'yeni okulda süren 6-B dokunulmadı');
    expect(jeton.sebepler, [BagKapanisSebebi.tayin]);
    expect(iletisim.cikilan, ['cls_x_1', 'cls_z_3'], reason: 'eski okul + okulu yazılmamış; yeni okulunki kalır');
    expect(dizin.silinen, ['$eskiOkul/$uid']);
    expect((s.sinif, s.veli, s.kadro, s.tamam), (1, 1, 2, true));

    final siniflar = {for (final c in await ClassRepository().getAllClasses()) c.id: c};
    expect(siniflar[k.a]!.eskiOkul, 'Eski Ortaokulu');
    expect(siniflar[k.a]!.isHomeroom, isFalse, reason: 'veli bölümü kapanır');
    expect(siniflar[k.b]!.eskiOkulda, isFalse);
  });

  test('KRITIK: eski okul bilgisi sınıf düzenlenince ve atlatmada silinmez; eski okul sınıfı atlatılmaz', () async {
    final k = await kur();
    await ClassRepository().eskiOkulaAl([k.a], 'Eski Ortaokulu');
    // Ad düzenlemesi: model alanı taşımadan kaydedilir.
    await ClassRepository().updateClass(
        ClassModel(id: k.a, name: '7-A (eski)', subject: 'Türkçe', academicYear: '2026-2027'));
    expect((await ClassRepository().getClassById(k.a))!.eskiOkul, 'Eski Ortaokulu');

    final kap = ProviderContainer();
    addTearDown(kap.dispose);
    await kap.read(classListProvider.notifier).loadClasses();
    expect(await kap.read(classListProvider.notifier).upgradeAllClasses(), isTrue);
    final adlar = {for (final c in await ClassRepository().getAllClasses()) c.id: c.name};
    expect(adlar[k.a], '7-A (eski)', reason: 'eski okul sınıfı atlatılmadı');
    expect(adlar[k.b], '7-B');
  });

  test('KRITIK: taşan sayılı sınıf adı atlatmayı yarıda kesmez (25 Aralık 2026)', () async {
    final k = await kur();
    final tasan = await ClassRepository().insertClass(const ClassModel(
        name: '99999999999999999999-A', subject: 'Türkçe', academicYear: '2026-2027'));

    final kap = ProviderContainer();
    addTearDown(kap.dispose);
    await kap.read(classListProvider.notifier).loadClasses();
    expect(await kap.read(classListProvider.notifier).upgradeAllClasses(), isTrue);

    final adlar = {for (final c in await ClassRepository().getAllClasses()) c.id: c.name};
    expect(adlar[tasan], '99999999999999999999-A', reason: 'taşan ad olduğu gibi kalır');
    expect(adlar[k.a], '8-A');
    expect(adlar[k.b], '7-B');
  });

  test('bulut adımları düşerse yerel adım yine yapılır, sonuç söyler', () async {
    final k = await kur();
    final iletisim = _SahteIletisim(const [
      KadroSinifi(classCloudId: 'cls_x_1', className: '5-C', homeroomTeacherName: 'X', branch: 'T', schoolId: eskiOkul),
    ], cikamaz: true);
    final s = await TayinServisi(
      koordinator: StudentLifecycleCoordinator(cloud: _SahteJeton(const [], okumaHatasi: BulutHatasi.ulasilamadi)),
      iletisim: iletisim,
      dizin: _SahteDizin(basarisiz: true),
    ).uygula(eskiOkulSiniflari: [k.a], eskiOkulId: eskiOkul, eskiOkulAdi: 'Eski', uid: uid);

    expect(s.bulutTamam, isFalse);
    expect(s.kadroTamam, isFalse);
    expect(s.dizinTamam, isFalse);
    expect((await ClassRepository().getClassById(k.a))!.eskiOkulda, isTrue);
  });

  group('tayin penceresi', () {
    setUpAll(() async {
      final yazi = FontLoader('Roboto')
        ..addFont(rootBundle.load('assets/fonts/NotoSans-Regular.ttf'))
        ..addFont(rootBundle.load('assets/fonts/NotoSans-Bold.ttf'));
      await yazi.load();
    });

    Future<void> bekleKadar(WidgetTester tester, bool Function() kosul) async {
      for (var i = 0; i < 200 && !kosul(); i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    Widget uygulama(_SahteServis servis) => ProviderScope(
          overrides: [
            teacherProfileProvider.overrideWith((ref) => _SahteProfil()),
            tayinServisiProvider.overrideWithValue(servis),
            sahipsizVeliBaglariProvider.overrideWith((ref) async => SahipsizBaglar.bos),
          ],
          child: MaterialApp(
            home: Builder(
              builder: (c) => Scaffold(
                body: TextButton(
                  onPressed: () => TayinEkrani.ac(c, eskiOkulId: eskiOkul, eskiOkulAdi: 'Eski Ortaokulu', yeniOkulAdi: 'Yeni Ortaokulu'),
                  child: const Text('aç'),
                ),
              ),
            ),
          ),
        );

    testWidgets('KRITIK: sınıflar işaretli gelir; işareti kaldırılan yeni okulda sürer; seçim servise gider',
        (tester) async {
      tester.view.physicalSize = const Size(1080, 2600);
      tester.view.devicePixelRatio = 2.5;
      addTearDown(tester.view.reset);
      final k = (await tester.runAsync(kur))!;
      final servis = _SahteServis();

      await tester.pumpWidget(uygulama(servis));
      await tester.tap(find.text('aç'));
      await bekleKadar(tester, () => find.byKey(ValueKey('tayin_${k.a}')).evaluate().isNotEmpty);
      await tester.pump(const Duration(milliseconds: 400));

      CheckboxListTile kutu(int id) => tester.widget<CheckboxListTile>(find.byKey(ValueKey('tayin_$id')));
      expect(kutu(k.a).value, isTrue);
      expect(kutu(k.b).value, isTrue);
      await tester.tap(find.byKey(ValueKey('tayin_${k.b}')));
      await tester.pump();
      expect(kutu(k.b).value, isFalse);

      await tester.ensureVisible(find.byKey(const ValueKey('tayin_uygula')));
      await tester.tap(find.byKey(const ValueKey('tayin_uygula')));
      await bekleKadar(tester, () => find.byKey(const ValueKey('tayin_sonuc')).evaluate().isNotEmpty);

      expect(servis.secilen, [k.a]);
      expect(servis.eskiOkulId, eskiOkul);
      expect(servis.uid, 'ogretmenTayinUid');
      expect(find.textContaining('1 sınıf eski okul grubuna alındı'), findsOneWidget);
    });

    testWidgets('"yalnız okul bilgisini düzelttim" hiçbir şey yapmaz', (tester) async {
      tester.view.physicalSize = const Size(1080, 2600);
      tester.view.devicePixelRatio = 2.5;
      addTearDown(tester.view.reset);
      await tester.runAsync(kur);
      final servis = _SahteServis();

      await tester.pumpWidget(uygulama(servis));
      await tester.tap(find.text('aç'));
      await bekleKadar(tester, () => find.byKey(const ValueKey('tayin_hayir')).evaluate().isNotEmpty);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.ensureVisible(find.byKey(const ValueKey('tayin_hayir')));
      await tester.tap(find.byKey(const ValueKey('tayin_hayir')));
      await bekleKadar(tester, () => find.byType(TayinEkrani).evaluate().isEmpty);
      expect(servis.secilen, isNull);
    });
  });
}

class _SahteJeton extends CloudTokenRepository {
  _SahteJeton(this.baglar, {this.okumaHatasi});
  final List<ParentLinkModel> baglar;
  final BulutHatasi? okumaHatasi;
  final kaldirilan = <String>[];
  final sebepler = <BagKapanisSebebi?>[];

  @override
  Future<({List<BulutVeliBagi> baglar, BulutHatasi? hata})> ogretmeninBaglari(String teacherUid, {bool sunucudan = false}) async =>
      okumaHatasi != null
          ? (baglar: const <BulutVeliBagi>[], hata: okumaHatasi)
          : (baglar: [for (final b in baglar) BulutVeliBagi(bag: b, codeHash: '')], hata: null);

  @override
  Future<BulutHatasi?> bagiKaldir(BulutVeliBagi b, {required bool erisimKalsin, BagKapanisSebebi? sebep}) async {
    kaldirilan.add(b.bag.id);
    sebepler.add(sebep);
    return null;
  }

  @override
  Future<bool> revokeToken(String codeHash) async => true;
}

class _SahteIletisim extends CloudCommunicationRepository {
  _SahteIletisim(this.kadro, {this.cikamaz = false});
  final List<KadroSinifi> kadro;
  final bool cikamaz;
  final cikilan = <String>[];

  @override
  Future<List<KadroSinifi>> fetchMyStaffClasses(String teacherUid, {bool sunucudan = false}) async => kadro;

  @override
  Future<bool> kadrodanCik({required String classCloudId, required String teacherUid}) async {
    if (cikamaz) return false;
    cikilan.add(classCloudId);
    return true;
  }
}

class _SahteDizin extends SchoolDirectoryRepository {
  _SahteDizin({this.basarisiz = false});
  final bool basarisiz;
  final silinen = <String>[];

  @override
  Future<bool> unregisterTeacher({required String teacherUid, required String schoolId}) async {
    if (basarisiz) return false;
    silinen.add('$schoolId/$teacherUid');
    return true;
  }
}

class _SahteServis extends TayinServisi {
  _SahteServis() : super(koordinator: StudentLifecycleCoordinator(cloud: _SahteJeton(const [])), iletisim: _SahteIletisim(const []));
  List<int>? secilen;
  String? eskiOkulId;
  String? uid;

  @override
  Future<TayinSonucu> uygula({
    required List<int> eskiOkulSiniflari,
    required String eskiOkulId,
    required String eskiOkulAdi,
    required String uid,
  }) async {
    secilen = eskiOkulSiniflari;
    this.eskiOkulId = eskiOkulId;
    this.uid = uid;
    return TayinSonucu(sinif: eskiOkulSiniflari.length, veli: 3, kadro: 1, bulutTamam: true, kadroTamam: true, dizinTamam: true);
  }
}

class _SahteProfil extends TeacherProfileNotifier {
  _SahteProfil() {
    state = const TeacherProfileModel(
      id: 'ogretmenTayinUid',
      firstName: 'Deneme',
      lastName: 'Öğretmen',
      branch: 'Türkçe',
      schoolName: 'Yeni Ortaokulu',
      schoolId: 'okul_yeni',
      schoolPrincipalName: 'Müdür',
      email: 'deneme@example.com',
    );
  }

  @override
  Future<void> loadProfileFromStorage() async {}
}
