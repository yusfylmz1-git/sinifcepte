import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:sinifcepte/core/cloud/bulut_hatasi.dart';
import 'package:sinifcepte/core/config/app_config.dart';
import 'package:sinifcepte/core/database/database_helper.dart';
import 'package:sinifcepte/core/storage/prefs_service.dart';
import 'package:sinifcepte/data/models/class_model.dart';
import 'package:sinifcepte/data/models/student_model.dart';
import 'package:sinifcepte/data/repositories/class_repository.dart';
import 'package:sinifcepte/data/repositories/student_repository.dart';
import 'package:sinifcepte/features/auth_profile/data/models/teacher_profile_model.dart';
import 'package:sinifcepte/features/auth_profile/providers/teacher_profile_provider.dart';
import 'package:sinifcepte/features/classes/widgets/add_student_dialog.dart';
import 'package:sinifcepte/features/parent_portal/data/repositories/cloud_token_repository.dart';
import 'package:sinifcepte/features/parent_portal/data/services/student_lifecycle_coordinator.dart';

/// Öğrenci düzenleme penceresi veli kayıtlarını da günceller (Ö11, Ö4;
/// 24 Aralık 2026).
///
/// * Ad ya da numara düzeltilince veli çocuğunu eski adıyla görmeye devam
///   ediyordu: bulut kopyaları güncellenmiyordu.
/// * Bu penceredeki şube seçimi öğrenciyi taşıyor ama velileri eski şubede
///   bırakıyordu (veli taşıma yalnız ⋮ → Sınıfını Değiştir'deydi).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  AppConfig.testDbNameOverride = 'ogrenci_duzenleme_veli_test.db';
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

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

  late int besA;
  late int besB;
  late StudentModel ali;

  Future<_SahteKoordinator> kur(WidgetTester tester, {LifecycleOutcome? sonuc}) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues({});
      PrefsService.resetCache();
      await DatabaseHelper.instance.resetForTests();
      besA = await ClassRepository()
          .insertClass(const ClassModel(name: '5-A', subject: 'Türkçe', academicYear: '2026-2027'));
      besB = await ClassRepository()
          .insertClass(const ClassModel(name: '5-B', subject: 'Türkçe', academicYear: '2026-2027'));
      final id = await StudentRepository()
          .insertStudent(StudentModel(classId: besA, schoolNumber: 452, firstName: 'Ali', lastName: 'KAYA'));
      ali = StudentModel(id: id, classId: besA, schoolNumber: 452, firstName: 'Ali', lastName: 'KAYA');
    });
    final k = _SahteKoordinator(sonuc ?? const LifecycleOutcome(affectedParents: 2));
    await tester.pumpWidget(ProviderScope(
      overrides: [
        teacherProfileProvider.overrideWith((ref) => _SahteProfil()),
        studentLifecycleCoordinatorProvider.overrideWithValue(k),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => AddStudentDialog(classId: besA, student: ali),
                ),
                child: const Text('aç'),
              ),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('aç'));
    await bekleKadar(tester, () => find.text('Öğrenciyi Düzenle').evaluate().isNotEmpty);
    // Şube listesi yüklensin.
    await bekleKadar(tester, () => find.text('5. Sınıf Şubesi').evaluate().isNotEmpty);
    return k;
  }

  Future<void> kaydet(WidgetTester tester) async {
    await tester.tap(find.text('Güncelle'));
    await bekleKadar(tester, () => find.text('Öğrenciyi Düzenle').evaluate().isEmpty);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pump(const Duration(milliseconds: 100));
  }

  testWidgets('KRITIK (Ö11): ad düzeltilince veli kayıtları yeni adla güncellenir, şube aynı', (tester) async {
    final k = await kur(tester);
    await tester.enterText(find.widgetWithText(TextFormField, 'Ali'), 'ali can');
    await kaydet(tester);

    expect(k.cagrilar, hasLength(1));
    final c = k.cagrilar.single;
    expect(c.ogrenciler, [ali.id]);
    expect((c.eski, c.yeni), (besA, besA));
    expect(c.kimlikler[ali.id]?.ad, 'Ali Can KAYA', reason: 'kayıtla aynı standart yazım');
    expect(c.kimlikler[ali.id]?.no, 452);
    expect(find.textContaining('velinin erişimi'), findsNothing, reason: 'şube değişmedi, söylenecek bir şey yok');
  });

  testWidgets('Ö11: yalnız numara düzeltilince de güncellenir', (tester) async {
    final k = await kur(tester);
    await tester.enterText(find.widgetWithText(TextFormField, '452'), '462');
    await kaydet(tester);
    expect(k.cagrilar.single.kimlikler[ali.id], (ad: 'Ali KAYA', no: 462));
  });

  testWidgets('KRITIK (Ö4): penceredeki şube seçimi velileri de yeni şubeye taşır', (tester) async {
    final k = await kur(tester);
    await tester.tap(find.text('5. Sınıf Şubesi'));
    await bekleKadar(tester, () => find.text('5-B').evaluate().isNotEmpty);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('5-B').last);
    await tester.pump(const Duration(milliseconds: 400));
    await kaydet(tester);
    await bekleKadar(tester, () => find.textContaining('velinin erişimi').evaluate().isNotEmpty);

    final c = k.cagrilar.single;
    expect((c.eski, c.yeni, c.sinifAdi), (besA, besB, '5-B'));
    expect(find.textContaining('2 velinin erişimi 5-B sınıfına taşındı'), findsOneWidget);
  });

  testWidgets('hiçbir şey değişmediyse veli kayıtlarına dokunulmaz', (tester) async {
    final k = await kur(tester);
    await kaydet(tester);
    expect(k.cagrilar, isEmpty);
  });

  testWidgets('internetsiz ad düzeltmesi: öğretmene anlamlı cümle', (tester) async {
    await kur(tester, sonuc: const LifecycleOutcome(cloudSynced: false, bekliyor: true));
    await tester.enterText(find.widgetWithText(TextFormField, 'KAYA'), 'KAYACI');
    await kaydet(tester);
    await bekleKadar(tester, () => find.textContaining('internet gelince').evaluate().isNotEmpty);
    expect(find.text('İnternet yok; velilerin ekranındaki ad internet gelince düzelecek.'), findsOneWidget);
  });
}

typedef _Cagri = ({
  List<int> ogrenciler,
  int eski,
  int yeni,
  String sinifAdi,
  Map<int, ({String ad, int no})> kimlikler,
});

class _SahteKoordinator extends StudentLifecycleCoordinator {
  _SahteKoordinator(this.sonuc) : super(cloud: _BosBulut());
  final LifecycleOutcome sonuc;
  final cagrilar = <_Cagri>[];

  @override
  Future<LifecycleOutcome> handleClassChange({
    required List<int> studentIds,
    required int oldClassId,
    required int newClassId,
    required String newClassName,
    required String teacherUid,
    String teacherName = '',
    String schoolId = '',
    String schoolName = '',
    Map<int, ({String ad, int no})> kimlikler = const {},
  }) async {
    cagrilar.add((
      ogrenciler: studentIds,
      eski: oldClassId,
      yeni: newClassId,
      sinifAdi: newClassName,
      kimlikler: kimlikler,
    ));
    return sonuc;
  }
}

class _BosBulut extends CloudTokenRepository {
  @override
  Future<({List<BulutVeliBagi> baglar, BulutHatasi? hata})> ogretmeninBaglari(String teacherUid,
          {bool sunucudan = false}) async =>
      (baglar: const <BulutVeliBagi>[], hata: null);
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

  @override
  Future<void> loadProfileFromStorage() async {}
}
