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
import 'package:sinifcepte/core/utils/date_formatter.dart';
import 'package:sinifcepte/data/models/class_model.dart';
import 'package:sinifcepte/data/models/student_model.dart';
import 'package:sinifcepte/data/repositories/class_repository.dart';
import 'package:sinifcepte/data/repositories/student_repository.dart';
import 'package:sinifcepte/features/auth_profile/data/models/teacher_profile_model.dart';
import 'package:sinifcepte/features/auth_profile/providers/teacher_profile_provider.dart';
import 'package:sinifcepte/features/classes/screens/class_list_screen.dart';
import 'package:sinifcepte/features/parent_portal/data/models/parent_link_model.dart';
import 'package:sinifcepte/features/parent_portal/data/repositories/cloud_token_repository.dart';
import 'package:sinifcepte/features/parent_portal/data/services/student_lifecycle_coordinator.dart';

/// Silinen sınıf ekranda 30 gün geri alınabilir (Ö2, kullanıcı kararı
/// 1 Aralık 2026): silme penceresi bunu söyler, bildirimdeki GERİ AL hemen
/// geri getirir, Sınıflar ⋮ → Silinen sınıflar'dan da geri alınır.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  AppConfig.testDbNameOverride = 'silinen_sinif_ekran_test.db';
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

  Future<void> bekle(WidgetTester tester, [int tur = 10]) async {
    for (var i = 0; i < tur; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<List<String>> siniflar(WidgetTester tester) async =>
      (await tester.runAsync(() async => [for (final c in await ClassRepository().getAllClasses()) c.name]))!;

  Future<_SahteBulut> kur(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    late int a;
    late int ali;
    await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues({});
      PrefsService.resetCache();
      await DatabaseHelper.instance.resetForTests();
      a = await ClassRepository().insertClass(
          const ClassModel(name: '5-A', subject: 'Türkçe', academicYear: '2026-2027', isHomeroom: true));
      ali = await StudentRepository()
          .insertStudent(StudentModel(classId: a, schoolNumber: 1, firstName: 'Ali', lastName: 'KAYA'));
      await StudentRepository()
          .insertStudent(StudentModel(classId: a, schoolNumber: 2, firstName: 'Ece', lastName: 'TUNA'));
    });
    final bulut = _SahteBulut([
      ParentLinkModel(
        id: 'veliA_${CloudIds.studentId(teacherUid: uid, localStudentId: ali)}',
        parentUserId: 'veliA',
        parentName: 'Veli',
        studentId: 0,
        studentName: 'Ali KAYA',
        studentNumber: 1,
        schoolId: 'okul1',
        schoolName: 'Okul',
        classId: 0,
        className: '5-A',
        linkedAt: DateTime(2026, 9, 1),
        linkedViaTokenCode: '',
        classCloudId: CloudIds.classId(teacherUid: uid, localClassId: a),
        studentCloudId: CloudIds.studentId(teacherUid: uid, localStudentId: ali),
        teacherUid: uid,
      ),
    ]);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        teacherProfileProvider.overrideWith((ref) => _SahteProfil()),
        studentLifecycleCoordinatorProvider.overrideWithValue(StudentLifecycleCoordinator(cloud: bulut)),
      ],
      child: const MaterialApp(home: ClassListScreen()),
    ));
    await bekleKadar(tester, () => find.text('5-A').evaluate().isNotEmpty);
    return bulut;
  }

  Future<void> sil(WidgetTester tester) async {
    await tester.tap(find.byWidgetPredicate((w) => w is PopupMenuButton<String>));
    await bekleKadar(tester, () => find.text('Sil').evaluate().isNotEmpty);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Sil'));
    await bekleKadar(tester, () => find.text('5-A Sınıfını Sil').evaluate().isNotEmpty);
    await tester.pump(const Duration(milliseconds: 300));
  }

  // Sınıflarım > Yeni Sınıf Ekle (27 Aralık 2026). Yıl sabit '2025-2026'
  // yazılıyordu: bu yıl eklenen sınıflar rehberlik dosyası, kurul tutanağı
  // ve foto albümü PDF'lerine geçen yılı basıyordu. Branşla açılma ve
  // uzunluk sınırı da yalnız hiç açılmayan AddClassDialog'daydı.
  testWidgets('KRITIK: Yeni sınıf — ders alanı branşla açılır, yıl bugünün öğretim yılı', (tester) async {
    await kur(tester);
    await tester.tap(find.text('Yeni Sınıf Ekle').first);
    await bekleKadar(tester, () => find.text('Sınıfı Kaydet').evaluate().isNotEmpty);
    await tester.pump(const Duration(milliseconds: 400));

    final ders = find.widgetWithText(TextFormField, 'Ders / Branş');
    expect(tester.widget<TextFormField>(ders).controller!.text, 'Türkçe');

    await tester.enterText(find.widgetWithText(TextFormField, 'Sınıf Adı'), '6-B');
    await tester.pump();
    await tester.tap(find.text('Sınıfı Kaydet'));
    await bekleKadar(tester, () => find.text('Sınıfı Kaydet').evaluate().isEmpty);
    await bekle(tester);

    final yeni = (await tester.runAsync(() async =>
        (await ClassRepository().getAllClasses()).where((c) => c.name == '6-B').toList()))!;
    expect(yeni, hasLength(1));
    expect(yeni.single.academicYear, AppDateFormatter.academicYearLabel());
    expect(yeni.single.subject, 'Türkçe');
  });

  testWidgets('KRITIK (Ö2): silme penceresi 30 günü söyler; bildirimdeki GERİ AL sınıfı geri getirir',
      (tester) async {
    final bulut = await kur(tester);
    await sil(tester);
    expect(find.textContaining('30 gün içinde Sınıflar ⋮ → Silinen sınıflar'), findsOneWidget);

    await tester.tap(find.text('SİL'));
    await bekleKadar(tester, () => find.textContaining('30 gün içinde geri alabilirsiniz').evaluate().isNotEmpty);
    expect(find.text('5-A silindi. 1 veli bağlantısı kapatıldı. 30 gün içinde geri alabilirsiniz.'), findsOneWidget);
    expect(bulut.kaldirilan, hasLength(1), reason: 'veli bağı silmede kapanır (geri almada dönmez)');
    expect(await siniflar(tester), isEmpty);

    await tester.pump(const Duration(milliseconds: 500)); // bildirim yerine otursun
    await tester.tap(find.text('GERİ AL'));
    await bekleKadar(tester, () => find.textContaining('geri alındı').evaluate().isNotEmpty);

    expect(await siniflar(tester), ['5-A']);
    expect(find.text('5-A geri alındı. Velileri yeniden bağlamak için yeni kod verin.'), findsOneWidget);
    final ogrenci = await tester.runAsync(() async {
      final id = (await ClassRepository().getAllClasses()).single.id!;
      return (await StudentRepository().getStudentsByClassId(id)).length;
    });
    expect(ogrenci, 2);
  });

  testWidgets('Ö2: Sınıflar ⋮ → Silinen sınıflar → Geri al; satır yalnız silinen sınıf varken görünür', (tester) async {
    await kur(tester);
    await tester.tap(find.byTooltip('Diğer İşlemler'));
    await bekleKadar(tester, () => find.text('Yıl Sonu: Sınıfları Atlat').evaluate().isNotEmpty);
    expect(find.byKey(const ValueKey('silinen_siniflar_satiri')), findsNothing);
    await tester.tapAt(const Offset(200, 100)); // menüyü kapat
    await bekle(tester);

    await sil(tester);
    await tester.tap(find.text('SİL'));
    await bekleKadar(tester, () => find.textContaining('30 gün içinde geri alabilirsiniz').evaluate().isNotEmpty);
    ScaffoldMessenger.of(tester.element(find.byType(ClassListScreen))).hideCurrentSnackBar();
    await bekle(tester);

    await tester.tap(find.byTooltip('Diğer İşlemler'));
    await bekleKadar(tester, () => find.byKey(const ValueKey('silinen_siniflar_satiri')).evaluate().isNotEmpty);
    expect(find.text('1 sınıf · 30 gün içinde geri alınabilir'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byKey(const ValueKey('silinen_siniflar_satiri')));
    await bekleKadar(tester, () => find.text('2 öğrenci · 30 gün sonra kalıcı olarak silinir').evaluate().isNotEmpty);

    await tester.tap(find.text('5-A'));
    await bekleKadar(tester, () => find.byKey(const ValueKey('sinifi_geri_al')).evaluate().isNotEmpty);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byKey(const ValueKey('sinifi_geri_al')));
    await bekleKadar(tester, () => find.byKey(const ValueKey('silinen_sinif_yok')).evaluate().isNotEmpty);

    expect(await siniflar(tester), ['5-A']);
  });

  testWidgets('Ö2: kalıcı sil onay ister; onaylanınca geri alınamaz', (tester) async {
    await kur(tester);
    await sil(tester);
    await tester.tap(find.text('SİL'));
    await bekleKadar(tester, () => find.textContaining('30 gün içinde geri alabilirsiniz').evaluate().isNotEmpty);
    ScaffoldMessenger.of(tester.element(find.byType(ClassListScreen))).hideCurrentSnackBar();
    await bekle(tester);
    await tester.tap(find.byTooltip('Diğer İşlemler'));
    await bekleKadar(tester, () => find.byKey(const ValueKey('silinen_siniflar_satiri')).evaluate().isNotEmpty);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byKey(const ValueKey('silinen_siniflar_satiri')));
    await bekleKadar(tester, () => find.text('5-A').evaluate().isNotEmpty);
    await tester.tap(find.text('5-A'));
    await bekleKadar(tester, () => find.byKey(const ValueKey('sinifi_kalici_sil')).evaluate().isNotEmpty);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byKey(const ValueKey('sinifi_kalici_sil')));
    await bekleKadar(tester, () => find.text('5-A kalıcı olarak silinsin mi?').evaluate().isNotEmpty);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.widgetWithText(TextButton, 'Kalıcı olarak sil').last);
    await bekleKadar(tester, () => find.byKey(const ValueKey('silinen_sinif_yok')).evaluate().isNotEmpty);

    expect(await siniflar(tester), isEmpty);
  });
}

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
      schoolType: 'Ortaokul',
    );
  }
}

class _SahteBulut extends CloudTokenRepository {
  _SahteBulut(this.baglar);

  final List<ParentLinkModel> baglar;
  final kaldirilan = <String>[];

  @override
  Future<({List<BulutVeliBagi> baglar, BulutHatasi? hata})> ogretmeninBaglari(String teacherUid, {bool sunucudan = false}) async =>
      (baglar: [for (final b in baglar) BulutVeliBagi(bag: b, codeHash: '')], hata: null);

  @override
  Future<BulutHatasi?> bagiKaldir(BulutVeliBagi b, {required bool erisimKalsin, BagKapanisSebebi? sebep}) async {
    kaldirilan.add(b.bag.id);
    return null;
  }
}
