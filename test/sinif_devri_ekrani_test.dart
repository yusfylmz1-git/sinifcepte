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
import 'package:sinifcepte/features/parent_portal/data/repositories/cloud_communication_repository.dart';
import 'package:sinifcepte/features/parent_portal/data/repositories/devir_deposu.dart';
import 'package:sinifcepte/features/parent_portal/presentation/screens/sinif_devri_ekrani.dart';
import 'package:sinifcepte/features/parent_portal/providers/cloud_communication_provider.dart';
import 'package:sinifcepte/features/parent_portal/providers/gelen_kutusu_provider.dart';

/// Sınıf devri ekranları (Ö10, 22 Aralık 2026).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  AppConfig.testDbNameOverride = 'sinif_devri_ekrani_test.db';
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  const uid = 'ogretmenYeniUid';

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

  Future<({ClassModel sinif, int ali, int ece})> kur(WidgetTester tester) async {
    late ClassModel sinif;
    late int ali;
    late int ece;
    await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues({});
      PrefsService.resetCache();
      await DatabaseHelper.instance.resetForTests();
      final id = await ClassRepository().insertClass(
          const ClassModel(name: '6-A', subject: 'Türkçe', academicYear: '2027-2028', isHomeroom: true));
      sinif = ClassModel(id: id, name: '6-A', subject: 'Türkçe', academicYear: '2027-2028', isHomeroom: true);
      ali = await StudentRepository()
          .insertStudent(StudentModel(classId: id, schoolNumber: 452, firstName: 'Ali', lastName: 'Kaya'));
      ece = await StudentRepository()
          .insertStudent(StudentModel(classId: id, schoolNumber: 453, firstName: 'Ece', lastName: 'Tuna'));
    });
    return (sinif: sinif, ali: ali, ece: ece);
  }

  Widget uygulama(Widget ekran, _SahteDevir devir, _SahteBulut bulut) => ProviderScope(
        overrides: [
          teacherProfileProvider.overrideWith((ref) => _SahteProfil()),
          devirDeposuProvider.overrideWithValue(devir),
          cloudCommunicationRepositoryProvider.overrideWithValue(bulut),
          sahipsizVeliBaglariProvider.overrideWith((ref) async => SahipsizBaglar.bos),
        ],
        child: MaterialApp(home: ekran),
      );

  testWidgets('KRITIK: devralma önizlemesi eşleşeni ve eşleşmeyeni gösterir; yalnız eşleşenler doğru kimlikle gider',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2600);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    final k = await kur(tester);
    final devir = _SahteDevir(const DevirOnizleme(sinifAdi: '5-A', eskiOgretmen: 'Ayşe Öğretmen', ogrenciler: [
      DevirOgrencisi(eskiOgrenci: 'stu_eski_1', okulNo: 452, ad: 'Ali KAYA', veliSayisi: 2),
      DevirOgrencisi(eskiOgrenci: 'stu_eski_2', okulNo: 453, ad: 'Ece TUNA', veliSayisi: 1),
      DevirOgrencisi(eskiOgrenci: 'stu_eski_3', okulNo: 454, ad: 'Can ÖZ', veliSayisi: 1),
    ]));
    final bulut = _SahteBulut();

    await tester.pumpWidget(uygulama(DevirAlEkrani(classModel: k.sinif), devir, bulut));
    await tester.enterText(find.byKey(const ValueKey('devir_kod_alani')), 'k7m2-9qpx');
    await tester.tap(find.byKey(const ValueKey('devir_onizle')));
    await bekleKadar(tester, () => find.text('Ali Kaya').evaluate().isNotEmpty);

    expect(find.text('5-A · önceki öğretmen: Ayşe Öğretmen'), findsOneWidget);
    expect(find.text('Ali Kaya'), findsOneWidget);
    expect(find.text('No 452 · 2 veli'), findsOneWidget);
    expect(find.text('Can ÖZ'), findsOneWidget, reason: 'eşleşmeyen listede');
    expect(find.textContaining('sizden kod ister'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const ValueKey('devir_uygula')));
    await tester.tap(find.byKey(const ValueKey('devir_uygula')));
    await bekleKadar(tester, () => find.byKey(const ValueKey('devir_sonuc')).evaluate().isNotEmpty);

    expect(bulut.odalar, [CloudIds.classId(teacherUid: uid, localClassId: k.sinif.id!)], reason: 'oda önce hazırlanır');
    expect(devir.giden!.kod, 'k7m2-9qpx');
    expect(devir.giden!.yeniSinif, CloudIds.classId(teacherUid: uid, localClassId: k.sinif.id!));
    expect(devir.giden!.eslesmeler, [
      (eski: 'stu_eski_1', yeni: CloudIds.studentId(teacherUid: uid, localStudentId: k.ali)),
      (eski: 'stu_eski_2', yeni: CloudIds.studentId(teacherUid: uid, localStudentId: k.ece)),
    ]);
    expect(find.text('3 veli bağlantısı taşındı (2 öğrenci).'), findsOneWidget);
    expect(find.textContaining('1 velinin bağlantısı kapandı'), findsOneWidget);
  });

  testWidgets('KRITIK: hiç eşleşme yoksa "Velileri taşı" kapalı (bütün bağlar yanlışlıkla kapanmasın)',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2600);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    final k = await kur(tester);
    final devir = _SahteDevir(const DevirOnizleme(sinifAdi: '5-A', eskiOgretmen: 'Ayşe', ogrenciler: [
      DevirOgrencisi(eskiOgrenci: 'stu_eski_9', okulNo: 999, ad: 'Başka ÇOCUK', veliSayisi: 1),
    ]));

    await tester.pumpWidget(uygulama(DevirAlEkrani(classModel: k.sinif), devir, _SahteBulut()));
    await tester.enterText(find.byKey(const ValueKey('devir_kod_alani')), 'K7M29QPX');
    await tester.tap(find.byKey(const ValueKey('devir_onizle')));
    await bekleKadar(tester, () => find.textContaining('Hiçbir öğrenci eşleşmedi').evaluate().isNotEmpty);

    final dugme = tester.widget<FilledButton>(find.byKey(const ValueKey('devir_uygula')));
    expect(dugme.onPressed, isNull);
  });

  testWidgets('sunucu reddederse sebebi yazar, önizleme gelmez', (tester) async {
    tester.view.physicalSize = const Size(1080, 2600);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    final k = await kur(tester);
    final devir = _SahteDevir(null, onizlemeHatasi: DevirDeposu.hataMetni('suresi-doldu'));

    await tester.pumpWidget(uygulama(DevirAlEkrani(classModel: k.sinif), devir, _SahteBulut()));
    await tester.enterText(find.byKey(const ValueKey('devir_kod_alani')), 'K7M29QPX');
    await tester.tap(find.byKey(const ValueKey('devir_onizle')));
    await bekleKadar(tester, () => find.byKey(const ValueKey('devir_hata')).evaluate().isNotEmpty);
    expect(find.textContaining('süresi dolmuş'), findsOneWidget);
    expect(find.byKey(const ValueKey('devir_uygula')), findsNothing);
  });

  testWidgets('devretme: kod üretilir, gösterilir, iptal edilir', (tester) async {
    tester.view.physicalSize = const Size(1080, 2600);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    final k = await kur(tester);
    final devir = _SahteDevir(null);

    await tester.pumpWidget(uygulama(DevirVerEkrani(classModel: k.sinif), devir, _SahteBulut()));
    await bekleKadar(tester, () => find.byKey(const ValueKey('devir_olustur')).evaluate().isNotEmpty);
    await tester.tap(find.byKey(const ValueKey('devir_olustur')));
    await bekleKadar(tester, () => find.byKey(const ValueKey('devir_kodu')).evaluate().isNotEmpty);
    expect(find.text('K7M2-9QPX'), findsOneWidget);
    expect(devir.olusturulan, CloudIds.classId(teacherUid: uid, localClassId: k.sinif.id!));

    await tester.tap(find.byKey(const ValueKey('devir_iptal')));
    await bekleKadar(tester, () => find.text('İptal et').evaluate().isNotEmpty);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('İptal et'));
    await bekleKadar(tester, () => find.byKey(const ValueKey('devir_olustur')).evaluate().isNotEmpty);
    expect(devir.iptalEdildi, isTrue);
  });
}

class _SahteProfil extends TeacherProfileNotifier {
  _SahteProfil() {
    state = const TeacherProfileModel(
      id: 'ogretmenYeniUid',
      firstName: 'Zeynep',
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

class _SahteBulut extends CloudCommunicationRepository {
  final odalar = <String>[];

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
    odalar.add(classCloudId);
    return true;
  }
}

class _SahteDevir extends DevirDeposu {
  _SahteDevir(this.onizleme, {this.onizlemeHatasi});

  final DevirOnizleme? onizleme;
  final String? onizlemeHatasi;
  ({String kod, String yeniSinif, List<({String eski, String yeni})> eslesmeler})? giden;
  String? olusturulan;
  ({String kod, DateTime sonGun})? _etkin;
  bool iptalEdildi = false;

  @override
  Future<({DevirOnizleme? veri, String? hata})> onizle(String kod) async =>
      (veri: onizleme, hata: onizleme == null ? (onizlemeHatasi ?? 'hata') : null);

  @override
  Future<({DevirSonucu? veri, String? hata})> uygula({
    required String kod,
    required String yeniSinif,
    required String yeniSinifAdi,
    required List<({String eski, String yeni})> eslesmeler,
  }) async {
    giden = (kod: kod, yeniSinif: yeniSinif, eslesmeler: eslesmeler);
    return (veri: DevirSonucu(tasinan: 3, ogrenci: eslesmeler.length, kapanan: 1), hata: null);
  }

  @override
  Future<({String? kod, BulutHatasi? hata})> olustur({
    required ClassModel sinif,
    required String classCloudId,
    required String uid,
    required String ad,
    required String okulId,
  }) async {
    olusturulan = classCloudId;
    _etkin = (kod: 'K7M2-9QPX', sonGun: DateTime(2027, 9, 17));
    return (kod: 'K7M2-9QPX', hata: null);
  }

  @override
  Future<({String kod, DateTime sonGun})?> etkinKod(int sinifId) async => _etkin;

  @override
  Future<bool> iptal(int sinifId) async {
    iptalEdildi = true;
    _etkin = null;
    return true;
  }
}
