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
import 'package:sinifcepte/features/auth_profile/providers/teacher_profile_provider.dart';
import 'package:sinifcepte/features/classes/data/kadro_gozden_gecir.dart';
import 'package:sinifcepte/features/classes/screens/class_list_screen.dart';
import 'package:sinifcepte/features/classes/screens/student_list_screen.dart';
import 'package:sinifcepte/features/parent_portal/data/models/parent_link_model.dart';
import 'package:sinifcepte/features/parent_portal/data/repositories/cloud_token_repository.dart';
import 'package:sinifcepte/features/parent_portal/data/services/student_lifecycle_coordinator.dart';

/// Mezuniyet ve nakil (A3, 22 Aralık 2026).
///
/// * Yıl sonu "Sınıfları Atlat" 8-A'yı 9-A yapıyor, mezunların veli
///   bağları sonsuza kadar sürüyordu. Kullanıcı kararı: mezun sınıf
///   (ortaokulda 8) işaretli gelir, atlatılmaz; bağlar "mezun" sebebiyle
///   kapanır; sınıf olduğu gibi kalır.
/// * Nakil için yalnız "sil" vardı. Kullanıcı kararı: "Başka okula nakil
///   gitti" bağı "nakil" sebebiyle kapatır, kayıt silinir.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  AppConfig.testDbNameOverride = 'mezuniyet_nakil_test.db';
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  const uid = 'ogretmenUid1';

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

  ParentLinkModel bag(String veli, String ogrenci, String sinif) => ParentLinkModel(
        id: '${veli}_$ogrenci',
        parentUserId: veli,
        parentName: 'Veli',
        studentId: 0,
        studentName: 'Öğrenci',
        studentNumber: 1,
        schoolId: 'okul1',
        schoolName: 'Okul',
        classId: 0,
        className: '',
        linkedAt: DateTime(2026, 9, 1),
        linkedViaTokenCode: '',
        classCloudId: sinif,
        studentCloudId: ogrenci,
        teacherUid: uid,
      );

  testWidgets('KRITIK: ortaokulda 8-A mezun işaretli gelir; atlatılmaz, bağları "mezun" sebebiyle kapanır',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);

    late int sekizA;
    late int yediB;
    late int ali;
    late int ece;
    await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues({});
      PrefsService.resetCache();
      await DatabaseHelper.instance.resetForTests();
      sekizA = await ClassRepository().insertClass(
          const ClassModel(name: '8-A', subject: 'Türkçe', academicYear: '2026-2027', isHomeroom: true));
      yediB = await ClassRepository()
          .insertClass(const ClassModel(name: '7-B', subject: 'Türkçe', academicYear: '2026-2027'));
      ali = await StudentRepository()
          .insertStudent(StudentModel(classId: sekizA, schoolNumber: 1, firstName: 'Ali', lastName: 'KAYA'));
      ece = await StudentRepository()
          .insertStudent(StudentModel(classId: yediB, schoolNumber: 2, firstName: 'Ece', lastName: 'TUNA'));
    });
    final aliBulut = CloudIds.studentId(teacherUid: uid, localStudentId: ali);
    final eceBulut = CloudIds.studentId(teacherUid: uid, localStudentId: ece);
    final bulut = _SahteBulut([
      bag('veliA', aliBulut, CloudIds.classId(teacherUid: uid, localClassId: sekizA)),
      bag('veliE', eceBulut, CloudIds.classId(teacherUid: uid, localClassId: yediB)),
    ]);

    await tester.pumpWidget(ProviderScope(
      overrides: [
        teacherProfileProvider.overrideWith((ref) => _SahteProfil('Ortaokul')),
        studentLifecycleCoordinatorProvider.overrideWithValue(StudentLifecycleCoordinator(cloud: bulut)),
      ],
      child: const MaterialApp(home: ClassListScreen()),
    ));
    await bekleKadar(tester, () => find.byTooltip('Diğer İşlemler').evaluate().isNotEmpty);
    await tester.tap(find.byTooltip('Diğer İşlemler'));
    await bekleKadar(tester, () => find.text('Yıl Sonu: Sınıfları Atlat').evaluate().isNotEmpty);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('Yıl Sonu: Sınıfları Atlat'));
    await bekleKadar(tester, () => find.byKey(ValueKey('mezun_$sekizA')).evaluate().isNotEmpty);
    await tester.pump(const Duration(milliseconds: 400));

    CheckboxListTile kutu(int id) => tester.widget<CheckboxListTile>(find.byKey(ValueKey('mezun_$id')));
    expect(kutu(sekizA).value, isTrue, reason: 'ortaokulda 8. sınıf mezun');
    expect(kutu(yediB).value, isFalse);

    await tester.tap(find.byKey(const ValueKey('atlat_onay')));
    await bekleKadar(tester, () => find.textContaining('mezun sınıfta').evaluate().isNotEmpty);

    expect(bulut.kaldirilan, ['veliA_$aliBulut'], reason: 'yalnız mezunun velisi');
    expect(bulut.sebepler, [BagKapanisSebebi.mezun]);
    final adlar = await tester.runAsync(() async => [for (final c in await ClassRepository().getAllClasses()) c.name]);
    expect(adlar, containsAll(['8-A', '8-B']), reason: '8-A atlatılmadı (9-A olmadı), 7-B 8-B oldu');
    expect(adlar, isNot(contains('9-A')));
    expect(find.textContaining('1 veli bağlantısı kapatıldı'), findsOneWidget);
    // Ö8: atlatılan sınıfın kadrosu gözden geçirilmeli; mezun sınıf değil.
    expect(await tester.runAsync(() => KadroGozdenGecir.gerekli(yediB)), isTrue);
    expect(await tester.runAsync(() => KadroGozdenGecir.gerekli(sekizA)), isFalse);
  });

  testWidgets('KRITIK (Ö5): başka kendi şubesi yoksa "başka öğretmenin şubesine geçti" sorulur; bağ "sube" ile kapanır',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);

    late ClassModel sinif;
    late int ali;
    await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues({});
      PrefsService.resetCache();
      await DatabaseHelper.instance.resetForTests();
      final id = await ClassRepository().insertClass(
          const ClassModel(name: '6-A', subject: 'Türkçe', academicYear: '2026-2027', isHomeroom: true));
      sinif = ClassModel(id: id, name: '6-A', subject: 'Türkçe', academicYear: '2026-2027', isHomeroom: true);
      ali = await StudentRepository()
          .insertStudent(StudentModel(classId: id, schoolNumber: 1, firstName: 'Ali', lastName: 'KAYA'));
    });
    final aliBulut = CloudIds.studentId(teacherUid: uid, localStudentId: ali);
    final bulut = _SahteBulut([bag('veliA', aliBulut, CloudIds.classId(teacherUid: uid, localClassId: sinif.id!))]);

    await tester.pumpWidget(ProviderScope(
      overrides: [
        teacherProfileProvider.overrideWith((ref) => _SahteProfil('Ortaokul')),
        studentLifecycleCoordinatorProvider.overrideWithValue(StudentLifecycleCoordinator(cloud: bulut)),
      ],
      child: MaterialApp(home: StudentListScreen(classModel: sinif)),
    ));
    await bekleKadar(tester, () => find.byTooltip('Öğrenci İşlemleri').evaluate().isNotEmpty);
    await tester.tap(find.byTooltip('Öğrenci İşlemleri'));
    await bekleKadar(tester, () => find.text('Sınıfını Değiştir').evaluate().isNotEmpty);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('Sınıfını Değiştir'));
    await bekleKadar(tester, () => find.byKey(const ValueKey('sube_onay')).evaluate().isNotEmpty);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('yeni sınıf öğretmeninden kod isteyin'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('sube_onay')));
    await bekleKadar(tester, () => bulut.kaldirilan.isNotEmpty);
    await bekleKadar(tester, () => find.text('Ali KAYA').evaluate().isEmpty);

    expect(bulut.sebepler, [BagKapanisSebebi.subeDegisti]);
    final kalan = await tester.runAsync(() => StudentRepository().getStudentsByClassId(sinif.id!));
    expect(kalan, isEmpty);
  });

  testWidgets('KRITIK: "Başka Okula Nakil Gitti" bağı "nakil" sebebiyle kapatır, öğrenci silinir', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);

    late ClassModel sinif;
    late int ali;
    await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues({});
      PrefsService.resetCache();
      await DatabaseHelper.instance.resetForTests();
      final id = await ClassRepository().insertClass(
          const ClassModel(name: '6-A', subject: 'Türkçe', academicYear: '2026-2027', isHomeroom: true));
      sinif = ClassModel(id: id, name: '6-A', subject: 'Türkçe', academicYear: '2026-2027', isHomeroom: true);
      ali = await StudentRepository()
          .insertStudent(StudentModel(classId: id, schoolNumber: 1, firstName: 'Ali', lastName: 'KAYA'));
    });
    final aliBulut = CloudIds.studentId(teacherUid: uid, localStudentId: ali);
    final bulut = _SahteBulut([bag('veliA', aliBulut, CloudIds.classId(teacherUid: uid, localClassId: sinif.id!))]);

    await tester.pumpWidget(ProviderScope(
      overrides: [
        teacherProfileProvider.overrideWith((ref) => _SahteProfil('Ortaokul')),
        studentLifecycleCoordinatorProvider.overrideWithValue(StudentLifecycleCoordinator(cloud: bulut)),
      ],
      child: MaterialApp(home: StudentListScreen(classModel: sinif)),
    ));
    await bekleKadar(tester, () => find.byTooltip('Öğrenci İşlemleri').evaluate().isNotEmpty);
    await tester.tap(find.byTooltip('Öğrenci İşlemleri'));
    await bekleKadar(tester, () => find.byKey(const ValueKey('ogrenci_nakil')).evaluate().isNotEmpty);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.byKey(const ValueKey('ogrenci_nakil')));
    await bekleKadar(tester, () => find.byKey(const ValueKey('nakil_onay')).evaluate().isNotEmpty);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('"okuldan ayrıldı"'), findsOneWidget, reason: 'ne olacağı yazıyor');
    await tester.tap(find.byKey(const ValueKey('nakil_onay')));
    await bekleKadar(tester, () => bulut.kaldirilan.isNotEmpty);
    await bekleKadar(tester, () => find.text('Ali KAYA').evaluate().isEmpty);

    expect(bulut.kaldirilan, ['veliA_$aliBulut']);
    expect(bulut.sebepler, [BagKapanisSebebi.nakil]);
    final kalan = await tester.runAsync(() => StudentRepository().getStudentsByClassId(sinif.id!));
    expect(kalan, isEmpty, reason: 'kullanıcı kararı: nakilde kayıt silinir');
  });
}

class _SahteProfil extends TeacherProfileNotifier {
  _SahteProfil(String okulTuru) {
    state = TeacherProfileModel(
      id: 'ogretmenUid1',
      firstName: 'Deneme',
      lastName: 'Öğretmen',
      branch: 'Türkçe',
      schoolName: 'Deneme Ortaokulu',
      schoolId: 'okul1',
      schoolPrincipalName: 'Müdür',
      email: 'deneme@example.com',
      schoolType: okulTuru,
    );
  }

  @override
  Future<void> loadProfileFromStorage() async {}
}

class _SahteBulut extends CloudTokenRepository {
  _SahteBulut(this.baglar);

  final List<ParentLinkModel> baglar;
  final kaldirilan = <String>[];
  final sebepler = <BagKapanisSebebi?>[];

  @override
  Future<({List<BulutVeliBagi> baglar, BulutHatasi? hata})> ogretmeninBaglari(String teacherUid, {bool sunucudan = false}) async =>
      (baglar: [for (final b in baglar) BulutVeliBagi(bag: b, codeHash: '')], hata: null);

  @override
  Future<BulutHatasi?> bagiKaldir(BulutVeliBagi b, {required bool erisimKalsin, BagKapanisSebebi? sebep}) async {
    kaldirilan.add(b.bag.id);
    sebepler.add(sebep);
    return null;
  }

  @override
  Future<bool> revokeToken(String codeHash) async => true;
}
