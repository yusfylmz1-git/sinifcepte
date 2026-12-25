import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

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

/// Sınıfın bütün kodlarını yenileme (25 Aralık 2026).
///
/// Kodlar buluta "gönder ve unut" biçiminde 3 saniyelik sınırla gidiyor,
/// hata boş `catch`le yutuluyordu: internet yokken de öğretmen
/// "başarıyla yenilendi" görüyordu. Buluta gitmeyen kodla veli
/// bağlanamaz. Tekil yenileme bu hatadan önceden arındırılmıştı.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  AppConfig.testDbNameOverride = 'kodlari_toplu_yenile_test.db';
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

  Future<_SahteBulut> yenile(WidgetTester tester, _SahteBulut bulut) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);

    late ClassModel sinif;
    await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues({});
      PrefsService.resetCache();
      await DatabaseHelper.instance.resetForTests();
      final sid = await ClassRepository().insertClass(
          const ClassModel(name: '5-A', subject: 'Türkçe', academicYear: '2026-2027', isHomeroom: true));
      sinif = ClassModel(id: sid, name: '5-A', subject: 'Türkçe', academicYear: '2026-2027', isHomeroom: true);
      await StudentRepository()
          .insertStudent(StudentModel(classId: sid, schoolNumber: 1, firstName: 'Ali', lastName: 'YILMAZ'));
      await StudentRepository()
          .insertStudent(StudentModel(classId: sid, schoolNumber: 2, firstName: 'Ayşe', lastName: 'KAYA'));
    });

    await tester.pumpWidget(ProviderScope(
      overrides: [
        teacherProfileProvider.overrideWith((ref) => _SahteProfil()),
        cloudTokenRepositoryProvider.overrideWithValue(bulut),
        classTokensProvider(sinif).overrideWith((ref) async => <int, ParentTokenModel>{}),
        classLinkedParentsProvider(sinif).overrideWith((ref) async => const <ParentLinkModel>[]),
        sahipsizVeliBaglariProvider.overrideWith((ref) async => SahipsizBaglar.bos),
      ],
      child: MaterialApp(home: Scaffold(body: ClassReferenceCodesModal(classModel: sinif))),
    ));
    final dugme = find.widgetWithText(OutlinedButton, 'Kodları Yenile');
    await bekleKadar(tester, () =>
        dugme.evaluate().isNotEmpty && tester.widget<OutlinedButton>(dugme).onPressed != null);
    await tester.tap(dugme);
    await bekleKadar(tester, () => find.text('Evet, Yenile').evaluate().isNotEmpty);
    await tester.tap(find.text('Evet, Yenile'));
    await bekleKadar(tester, () => find.byType(SnackBar).evaluate().isNotEmpty);
    return bulut;
  }

  testWidgets('KRITIK: bulut kodları almazsa "başarıyla" denmez, kaç kodun gitmediği yazılır', (tester) async {
    final bulut = await yenile(tester, _SahteBulut(sonuc: false));

    expect(find.textContaining('başarıyla'), findsNothing);
    expect(find.textContaining('2 kod buluta gönderilemedi'), findsOneWidget);
    expect(find.textContaining('veliler bu kodlarla bağlanamaz'), findsOneWidget);
    expect(bulut.gonderilen, hasLength(2));
  });

  testWidgets('gönderim hata fırlatırsa da gitmemiş sayılır', (tester) async {
    await yenile(tester, _SahteBulut(firlat: true));

    expect(find.textContaining('başarıyla'), findsNothing);
    expect(find.textContaining('2 kod buluta gönderilemedi'), findsOneWidget);
  });

  testWidgets('bulut iki kodu da alınca başarı yazılır; gönderim beklenmiştir', (tester) async {
    final bulut = await yenile(tester, _SahteBulut(sonuc: true));

    expect(find.textContaining('2 öğrencinin referans kodları başarıyla yenilendi'), findsOneWidget);
    expect(find.textContaining('gönderilemedi'), findsNothing);
    // Mesaj göründüğü anda iki gönderim de bitmiş olmalı (eskiden beklenmiyordu).
    expect(bulut.biten, 2);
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
    );
  }

  @override
  Future<void> loadProfileFromStorage() async {}
}

class _SahteBulut extends CloudTokenRepository {
  _SahteBulut({this.sonuc = true, this.firlat = false});

  final bool sonuc;
  final bool firlat;
  final gonderilen = <String>[];
  var biten = 0;

  @override
  Future<bool> publishToken({
    required ParentTokenModel token,
    required String teacherUid,
    required String teacherName,
  }) async {
    gonderilen.add(token.code);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    if (firlat) throw StateError('ağ yok');
    biten++;
    return sonuc;
  }
}
