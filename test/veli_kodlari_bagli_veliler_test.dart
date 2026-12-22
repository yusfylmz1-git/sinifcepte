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
import 'package:sinifcepte/features/parent_portal/data/models/parent_link_model.dart';
import 'package:sinifcepte/features/parent_portal/data/models/parent_token_model.dart';
import 'package:sinifcepte/features/parent_portal/data/repositories/cloud_token_repository.dart';
import 'package:sinifcepte/features/parent_portal/presentation/widgets/class_reference_codes_modal.dart';
import 'package:sinifcepte/features/parent_portal/providers/gelen_kutusu_provider.dart';
import 'package:sinifcepte/features/parent_portal/providers/parent_token_provider.dart';

/// Öğretmen tek bir veliyi kaldırır (V6, 1 Aralık 2026).
///
/// Veli kodları penceresindeki "Bağlı veliler" listesi öğretmenin
/// telefonundaki yerel kayıttan okunuyordu; bağ velinin telefonunda
/// kurulduğu için liste hep boştu ve öğretmen yanlış kişiye geçmiş bir
/// kodla bağlanan veliyi kaldıramıyordu. Eski kaldırma yolu da velinin
/// aynı sınıftaki öbür çocuğunun duyuru erişimini siliyordu.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  AppConfig.testDbNameOverride = 'veli_kodlari_bagli_veliler_test.db';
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

  testWidgets('KRITIK: bağlı veliler buluttan gelir; kaldırınca kardeşin erişimi korunur, kod kapanır',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);

    late ClassModel sinif;
    late int aliId;
    late int ayseId;
    await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues({});
      PrefsService.resetCache();
      await DatabaseHelper.instance.resetForTests();
      final sid = await ClassRepository().insertClass(
          const ClassModel(name: '5-A', subject: 'Türkçe', academicYear: '2026-2027', isHomeroom: true));
      sinif = ClassModel(id: sid, name: '5-A', subject: 'Türkçe', academicYear: '2026-2027', isHomeroom: true);
      aliId = await StudentRepository()
          .insertStudent(StudentModel(classId: sid, schoolNumber: 1, firstName: 'Ali', lastName: 'YILMAZ'));
      ayseId = await StudentRepository()
          .insertStudent(StudentModel(classId: sid, schoolNumber: 2, firstName: 'Ayşe', lastName: 'YILMAZ'));
    });

    final cls = CloudIds.classId(teacherUid: uid, localClassId: sinif.id!);
    final ali = CloudIds.studentId(teacherUid: uid, localStudentId: aliId);
    final ayse = CloudIds.studentId(teacherUid: uid, localStudentId: ayseId);
    ParentLinkModel bag(String veli, String ad, String ilisk, String ogrenci) => ParentLinkModel(
          id: '${veli}_$ogrenci',
          parentUserId: veli,
          parentName: ad,
          relation: ilisk,
          studentId: 0,
          studentName: 'Öğrenci',
          studentNumber: 1,
          schoolId: 'okul1',
          schoolName: 'Okul',
          classId: 0,
          className: '5-A',
          linkedAt: DateTime(2026, 11, 1),
          linkedViaTokenCode: '',
          classCloudId: cls,
          studentCloudId: ogrenci,
          teacherUid: uid,
        );
    final anne = bag('veliFatma', 'Fatma YILMAZ', 'Anne', ali);
    final baba = bag('veliMehmet', 'Mehmet YILMAZ', 'Baba', ali);
    final anneKardes = bag('veliFatma', 'Fatma YILMAZ', 'Anne', ayse);
    final bulut = _SahteBulut();

    await tester.pumpWidget(ProviderScope(
      overrides: [
        teacherProfileProvider.overrideWith((ref) => _SahteProfil()),
        cloudTokenRepositoryProvider.overrideWithValue(bulut),
        classLinkedParentsProvider(sinif).overrideWith((ref) async => [anne, baba, anneKardes]),
        classTokensProvider(sinif).overrideWith((ref) async => {aliId: _kod(aliId, sinif.id!)}),
        sahipsizVeliBaglariProvider.overrideWith((ref) async => SahipsizBaglar.bos),
      ],
      child: MaterialApp(home: Scaffold(body: ClassReferenceCodesModal(classModel: sinif))),
    ));
    final menu = find.byTooltip('Diğer işlemler');
    await bekleKadar(tester, () => menu.evaluate().isNotEmpty);
    await tester.tap(menu.first);
    await bekleKadar(tester, () => find.text('Bağlı veliler').evaluate().isNotEmpty);
    // Menü açılırken dokunuş arka plana düşer: açılış bitsin.
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(find.text('Bağlı veliler'));
    await bekleKadar(tester, () => find.text('Fatma YILMAZ').evaluate().isNotEmpty);

    expect(find.text('Fatma YILMAZ'), findsOneWidget, reason: 'buluttan; yerel liste boş');
    expect(find.text('Mehmet YILMAZ'), findsOneWidget);
    expect(find.textContaining('Henüz kimse bağlanmadı'), findsNothing);

    // Annenin Ali bağı kaldırılır; Ayşe aynı sınıfta, duyuru erişimi kalmalı.
    final satir = find.ancestor(of: find.text('Fatma YILMAZ'), matching: find.byType(ListTile));
    await tester.tap(find.descendant(of: satir, matching: find.byTooltip('Bağı kaldır')));
    await bekleKadar(tester, () => bulut.kaldirilan.isNotEmpty);
    await bekleKadar(tester, () => find.textContaining('kod da kapatıldı').evaluate().isNotEmpty);

    expect(bulut.kaldirilan, [anne.id]);
    expect(bulut.erisimKaldi, [true], reason: 'Ayşe aynı sınıfta; eski yol erişimi siliyordu');
    expect(find.textContaining('kod da kapatıldı'), findsOneWidget);
  });

  testWidgets('bulut kaldıramazsa "kaldırıldı" denmez, sebep ve kod yazılır', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);

    late ClassModel sinif;
    late int aliId;
    await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues({});
      PrefsService.resetCache();
      await DatabaseHelper.instance.resetForTests();
      final sid = await ClassRepository().insertClass(
          const ClassModel(name: '5-A', subject: 'Türkçe', academicYear: '2026-2027', isHomeroom: true));
      sinif = ClassModel(id: sid, name: '5-A', subject: 'Türkçe', academicYear: '2026-2027', isHomeroom: true);
      aliId = await StudentRepository()
          .insertStudent(StudentModel(classId: sid, schoolNumber: 1, firstName: 'Ali', lastName: 'YILMAZ'));
    });
    final cls = CloudIds.classId(teacherUid: uid, localClassId: sinif.id!);
    final anne = ParentLinkModel(
      id: 'veliFatma_x',
      parentUserId: 'veliFatma',
      parentName: 'Fatma YILMAZ',
      relation: 'Anne',
      studentId: 0,
      studentName: 'Ali',
      studentNumber: 1,
      schoolId: 'okul1',
      schoolName: 'Okul',
      classId: 0,
      className: '5-A',
      linkedAt: DateTime(2026, 11, 1),
      linkedViaTokenCode: '',
      classCloudId: cls,
      studentCloudId: CloudIds.studentId(teacherUid: uid, localStudentId: aliId),
      teacherUid: uid,
    );
    final bulut = _SahteBulut(hata: BulutHatasi.ulasilamadi);

    await tester.pumpWidget(ProviderScope(
      overrides: [
        teacherProfileProvider.overrideWith((ref) => _SahteProfil()),
        cloudTokenRepositoryProvider.overrideWithValue(bulut),
        classLinkedParentsProvider(sinif).overrideWith((ref) async => [anne]),
        classTokensProvider(sinif).overrideWith((ref) async => {aliId: _kod(aliId, sinif.id!)}),
        sahipsizVeliBaglariProvider.overrideWith((ref) async => SahipsizBaglar.bos),
      ],
      child: MaterialApp(home: Scaffold(body: ClassReferenceCodesModal(classModel: sinif))),
    ));
    final menu = find.byTooltip('Diğer işlemler');
    await bekleKadar(tester, () => menu.evaluate().isNotEmpty);
    await tester.tap(menu.first);
    await bekleKadar(tester, () => find.text('Bağlı veliler').evaluate().isNotEmpty);
    // Menü açılırken dokunuş arka plana düşer: açılış bitsin.
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(find.text('Bağlı veliler'));
    await bekleKadar(tester, () => find.byTooltip('Bağı kaldır').evaluate().isNotEmpty);
    await tester.tap(find.byTooltip('Bağı kaldır'));
    await bekleKadar(tester, () => find.textContaining('Kod: AG').evaluate().isNotEmpty);

    expect(find.textContaining('kaldırılamadı'), findsOneWidget);
    expect(find.textContaining('Kod: AG'), findsOneWidget);
    expect(find.textContaining('kod da kapatıldı'), findsNothing);
  });
}

ParentTokenModel _kod(int ogrenci, int sinif) => ParentTokenModel(
      id: 't$ogrenci',
      schoolId: 'okul1',
      schoolName: 'Okul',
      classId: sinif,
      className: '5-A',
      studentId: ogrenci,
      studentName: 'Ali YILMAZ',
      studentNumber: 1,
      code: 'SC-ABCD-1234',
      codeHash: 'h$ogrenci',
      secondFactorHash: 'f',
      createdAt: DateTime(2026, 11, 1),
      expiresAt: DateTime(2099, 1, 1),
      qrPayload: 'q',
    );

class _SahteProfil extends TeacherProfileNotifier {
  _SahteProfil() {
    state = const TeacherProfileModel(
      id: 'ogretmenUid1',
      firstName: 'Deneme',
      lastName: 'Öğretmen',
      branch: 'Türkçe',
      schoolName: 'Deneme Ortaokulu',
      schoolId: 'okul1',
      schoolPrincipalName: 'Müdür',
      email: 'deneme@example.com',
    );
  }

  @override
  Future<void> loadProfileFromStorage() async {}
}

class _SahteBulut extends CloudTokenRepository {
  _SahteBulut({this.hata});

  final BulutHatasi? hata;
  final kaldirilan = <String>[];
  final erisimKaldi = <bool>[];

  @override
  Future<BulutHatasi?> ogretmenBagiKaldir(ParentLinkModel bag, {required bool erisimKalsin}) async {
    if (hata != null) return hata;
    kaldirilan.add(bag.id);
    erisimKaldi.add(erisimKalsin);
    return null;
  }
}
