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
import 'package:sinifcepte/features/classes/screens/class_list_screen.dart';
import 'package:sinifcepte/features/classes/screens/student_list_screen.dart';
import 'package:sinifcepte/features/classes/widgets/bagli_veli_uyarisi.dart';
import 'package:sinifcepte/features/parent_portal/data/models/parent_link_model.dart';
import 'package:sinifcepte/features/parent_portal/data/repositories/cloud_token_repository.dart';
import 'package:sinifcepte/features/parent_portal/data/services/student_lifecycle_coordinator.dart';

/// Silmeden önce bağlı veli sayısı (VELI_BAG_TASARIMI Ö12).
///
/// Aynı öğrenci yanlışlıkla iki kez eklenip biri silinirken velinin bağlı
/// olduğu kayıt gidebiliyordu; pencere hiçbir şey söylemiyordu. Eski
/// `linkedParents` bağları öğretmenin telefonunda arıyordu (orada hep boş).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  AppConfig.testDbNameOverride = 'bagli_veli_uyarisi_test.db';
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

  Future<void> bekle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  ParentLinkModel bag(String veli, int ogrenci, int sinif) => ParentLinkModel(
        id: '${veli}_${CloudIds.studentId(teacherUid: uid, localStudentId: ogrenci)}',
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
        classCloudId: CloudIds.classId(teacherUid: uid, localClassId: sinif),
        studentCloudId: CloudIds.studentId(teacherUid: uid, localStudentId: ogrenci),
        teacherUid: uid,
      );

  // 5-A: Ali (veliA + veliB), Ece (veliA; Ali'nin kardeşi), Can (velisiz).
  // 6-B: Deniz (veliC).
  late ClassModel besA;
  late int ali;
  late int ece;
  late int deniz;

  Future<_SahteBulut> kur(WidgetTester tester, Widget Function() ekran, {bool bozuk = false}) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    late int altiB;
    await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues({});
      PrefsService.resetCache();
      await DatabaseHelper.instance.resetForTests();
      final a = await ClassRepository().insertClass(
          const ClassModel(name: '5-A', subject: 'Türkçe', academicYear: '2026-2027'));
      besA = ClassModel(id: a, name: '5-A', subject: 'Türkçe', academicYear: '2026-2027');
      altiB = await ClassRepository()
          .insertClass(const ClassModel(name: '6-B', subject: 'Türkçe', academicYear: '2026-2027'));
      ali = await StudentRepository()
          .insertStudent(StudentModel(classId: a, schoolNumber: 1, firstName: 'Ali', lastName: 'KAYA'));
      ece = await StudentRepository()
          .insertStudent(StudentModel(classId: a, schoolNumber: 2, firstName: 'Ece', lastName: 'KAYA'));
      await StudentRepository()
          .insertStudent(StudentModel(classId: a, schoolNumber: 3, firstName: 'Can', lastName: 'TUNA'));
      deniz = await StudentRepository()
          .insertStudent(StudentModel(classId: altiB, schoolNumber: 4, firstName: 'Deniz', lastName: 'AK'));
    });
    final bulut = _SahteBulut(
      [
        bag('veliA', ali, besA.id!),
        bag('veliB', ali, besA.id!),
        bag('veliA', ece, besA.id!),
        bag('veliC', deniz, altiB),
      ],
      bozuk: bozuk,
    );
    await tester.pumpWidget(ProviderScope(
      overrides: [
        teacherProfileProvider.overrideWith((ref) => _SahteProfil()),
        studentLifecycleCoordinatorProvider.overrideWithValue(StudentLifecycleCoordinator(cloud: bulut)),
      ],
      child: MaterialApp(home: ekran()),
    ));
    return bulut;
  }

  /// Metnin bulunduğu satırdaki hedef (en yakın ortak üst).
  Finder satirdaki(String metin, Finder hedef) {
    for (final e in find.ancestor(of: find.text(metin).first, matching: find.byWidgetPredicate((_) => true)).evaluate()) {
      final f = find.descendant(of: find.byElementPredicate((x) => x == e), matching: hedef);
      if (f.evaluate().isNotEmpty) return f.first;
    }
    throw StateError('$metin satırında hedef yok');
  }

  Future<void> ogrenciSilmeyiAc(WidgetTester tester, String ad) async {
    await bekleKadar(tester, () => find.text(ad).evaluate().isNotEmpty);
    await tester.tap(satirdaki(ad, find.byTooltip('Öğrenci İşlemleri')));
    await bekleKadar(tester, () => find.text('Öğrenciyi Sil').evaluate().isNotEmpty);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Öğrenciyi Sil'));
    await bekleKadar(tester, () => find.text('$ad Silinsin mi?').evaluate().isNotEmpty);
    await bekle(tester);
  }

  testWidgets('KRITIK: öğrenci silme penceresi bağlı veli sayısını söyler (buluttan)', (tester) async {
    await kur(tester, () => StudentListScreen(classModel: besA));
    await ogrenciSilmeyiAc(tester, 'Ali KAYA');
    expect(
      find.text('Bu öğrenciye bağlı 2 veli var. Silinince bağlantıları kapanır; '
          'velilere öğrenci kaydının silindiği bildirilir.'),
      findsOneWidget,
    );
  });

  testWidgets('tek veli: tekil cümle; velisiz öğrencide satır yok', (tester) async {
    await kur(tester, () => StudentListScreen(classModel: besA));
    await ogrenciSilmeyiAc(tester, 'Ece KAYA');
    expect(
      find.text('Bu öğrenciye bağlı 1 veli var. Silinince bağlantısı kapanır; '
          'veliye öğrenci kaydının silindiği bildirilir.'),
      findsOneWidget,
    );
    await tester.tap(find.text('İptal'));
    await bekle(tester);

    await ogrenciSilmeyiAc(tester, 'Can TUNA');
    expect(find.byKey(const ValueKey('bagli_veli_uyarisi')), findsNothing);
  });

  testWidgets('bağlar okunamazsa satır yok, silme yine çalışır', (tester) async {
    await kur(tester, () => StudentListScreen(classModel: besA), bozuk: true);
    await ogrenciSilmeyiAc(tester, 'Ali KAYA');
    expect(find.byKey(const ValueKey('bagli_veli_uyarisi')), findsNothing);
    await tester.tap(find.widgetWithText(ElevatedButton, 'Sil'));
    await bekleKadar(tester, () => find.text('Ali KAYA').evaluate().isEmpty);
    expect(find.text('Ali KAYA'), findsNothing);
  });

  testWidgets('KRITIK: sınıf silme penceresi veliyi bir kez sayar, öteki sınıfı saymaz; geri almada dönmediğini söyler',
      (tester) async {
    await kur(tester, () => const ClassListScreen());
    await bekleKadar(tester, () => find.text('5-A').evaluate().isNotEmpty);
    await tester.tap(satirdaki('5-A', find.byWidgetPredicate((w) => w is PopupMenuButton<String>)));
    await bekleKadar(tester, () => find.text('Sil').evaluate().isNotEmpty);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Sil'));
    await bekleKadar(tester, () => find.text('5-A Sınıfını Sil').evaluate().isNotEmpty);
    await bekleKadar(tester, () => find.byKey(const ValueKey('bagli_veli_uyarisi')).evaluate().isNotEmpty);

    expect(
      find.text('Bu sınıfa bağlı 2 veli var. Silinince bağlantıları kapanır; sınıfı geri alsanız da dönmez, '
          'velilere yeni kod vermeniz gerekir.'),
      findsOneWidget,
      reason: 'veliA iki çocuğuyla bir kez, veliB bir kez; 6-B velisi sayılmaz',
    );
  });

  test('bagliVeliSayisi: toplu silmede veli bir kez; bulut okunamazsa null; yerel kipte 0', () async {
    final baglar = [
      bag('veliA', 1, 10),
      bag('veliA', 2, 10),
      bag('veliB', 2, 10),
      bag('veliC', 3, 10),
    ];
    final bulut = _SahteBulut(baglar);
    final k = StudentLifecycleCoordinator(cloud: bulut);
    expect(await k.bagliVeliSayisi(studentIds: [1, 2], teacherUid: uid), 2);
    expect(bulut.sunucudanMi, [true], reason: 'önbellek internetsizken boş döner, "veli yok" sanılırdı');
    expect(await k.bagliVeliSayisi(studentIds: [3], teacherUid: uid), 1);
    expect(await k.bagliVeliSayisi(studentIds: [4], teacherUid: uid), 0);
    expect(await k.bagliVeliSayisi(studentIds: [1], teacherUid: ''), 0, reason: 'masaüstü yerel kip: bulut yok');
    final bozuk = StudentLifecycleCoordinator(cloud: _SahteBulut(baglar, bozuk: true));
    expect(await bozuk.bagliVeliSayisi(studentIds: [1], teacherUid: uid), isNull);
  });

  test('metinler: tekil/çoğul ve toplu silme', () {
    expect(ogrenciSilmeVeliMetni(3, tekOgrenci: false),
        'Bu öğrencilere bağlı 3 veli var. Silinince bağlantıları kapanır; velilere öğrenci kaydının silindiği bildirilir.');
    expect(sinifSilmeVeliMetni(1),
        'Bu sınıfa bağlı 1 veli var. Silinince bağlantısı kapanır; sınıfı geri alsanız da dönmez, veliye yeni kod vermeniz gerekir.');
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

  @override
  Future<void> loadProfileFromStorage() async {}
}

class _SahteBulut extends CloudTokenRepository {
  _SahteBulut(this.baglar, {this.bozuk = false});

  final List<ParentLinkModel> baglar;
  final bool bozuk;
  final sunucudanMi = <bool>[];

  @override
  Future<({List<BulutVeliBagi> baglar, BulutHatasi? hata})> ogretmeninBaglari(String teacherUid,
          {bool sunucudan = false}) async =>
      (sunucudanMi..add(sunucudan)).isEmpty || bozuk
          ? (baglar: const <BulutVeliBagi>[], hata: BulutHatasi.ulasilamadi)
          : (baglar: [for (final b in baglar) BulutVeliBagi(bag: b, codeHash: '')], hata: null);

  @override
  Future<BulutHatasi?> bagiKaldir(BulutVeliBagi b, {required bool erisimKalsin, BagKapanisSebebi? sebep}) async =>
      bozuk ? BulutHatasi.ulasilamadi : null;

  @override
  Future<bool> revokeToken(String codeHash) async => !bozuk;
}
