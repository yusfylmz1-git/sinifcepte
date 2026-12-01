import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:sinifcepte/core/config/app_config.dart';
import 'package:sinifcepte/core/database/database_helper.dart';
import 'package:sinifcepte/data/models/class_model.dart';
import 'package:sinifcepte/data/models/student_model.dart';
import 'package:sinifcepte/data/repositories/class_repository.dart';
import 'package:sinifcepte/data/repositories/student_repository.dart';
import 'package:sinifcepte/features/auth_profile/data/models/teacher_profile_model.dart';
import 'package:sinifcepte/features/bep/data/bep_egitsel_tani.dart';
import 'package:sinifcepte/features/bep/data/models/bep_models.dart';
import 'package:sinifcepte/features/bep/data/repositories/bep_repository.dart';
import 'package:sinifcepte/features/bep/presentation/views/bep_plan_view.dart';

/// BEP ekranı adım adım (23 Kasım 2026).
///
/// Eski ekran üç sekmeydi ve öğretmen "çok karışık" dedi: künye ikinci
/// sekmedeydi, kaba değerlendirme ile dönem sonu aynı satırdaydı. Bu
/// testler yeni düzenin sözünü tutar: yeni plan 1. adımla açılır,
/// "İleri" yazılanı kaydeder, geri tuşu bir önceki adıma döner,
/// kurulmuş plan özetle açılır, dönem sonu ayrı görünümdür.
///
/// Gelişim alanı planı kullanılır: kazanım paketi (12 bin kayıt)
/// tohumlanmadan çalışır.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  AppConfig.testDbNameOverride = 'bep_sihirbaz_test.db';
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  const ogretmen = TeacherProfileModel(
    id: 't1',
    firstName: 'Ayşe',
    lastName: 'Demir',
    branch: 'Sınıf Öğretmenliği',
    schoolName: 'Deneme İlkokulu',
    schoolPrincipalName: 'Mehmet Öz',
    email: 'ayse@example.com',
  );

  // Gerçek yazı tipi: test yazı tipi her harfi kare çizip sahte taşma
  // üretir (Noto Sans, Roboto'dan geniştir; testte sığan telefonda da
  // sığar).
  setUpAll(() async {
    final yazi = FontLoader('Roboto')
      ..addFont(rootBundle.load('assets/fonts/NotoSans-Regular.ttf'))
      ..addFont(rootBundle.load('assets/fonts/NotoSans-Bold.ttf'));
    await yazi.load();
  });

  late BepRepository repo;
  late ClassModel sinif;
  late StudentModel ogrenci;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await DatabaseHelper.instance.resetForTests();
    // Veritabanı GERÇEK zamanda açılır (sahte saatte yarım kalırsa
    // sonraki testler kilitlenir).
    await DatabaseHelper.instance.database;
    repo = BepRepository();
    final cid = await ClassRepository().insertClass(const ClassModel(
      name: '3-A',
      subject: 'Sınıf Öğretmenliği',
      academicYear: '2026-2027',
      isHomeroom: true,
    ));
    sinif = ClassModel(
      id: cid,
      name: '3-A',
      subject: 'Sınıf Öğretmenliği',
      academicYear: '2026-2027',
      isHomeroom: true,
    );
    final sid = await StudentRepository().insertStudent(StudentModel(
      classId: cid,
      schoolNumber: 7,
      firstName: 'Ali',
      lastName: 'Kaya',
    ));
    ogrenci = StudentModel(
      id: sid,
      classId: cid,
      schoolNumber: 7,
      firstName: 'Ali',
      lastName: 'Kaya',
    );
  });

  Future<BepPlan> planKur({bool amacli = false}) async {
    final plan = await repo.createPlan(
      student: ogrenci,
      classId: sinif.id!,
      subject: 'Öz Bakım',
      subjectCode: 'DEV_OZBAKIM',
      gradeLevel: 0,
      teacherName: 'Ayşe DEMİR',
      principalName: 'Mehmet ÖZ',
      isHomeroom: true,
      academicYear: '2026-2027',
      programKind: BepProgramKind.developmental,
    );
    if (amacli) {
      final longId = await repo.insertLongGoal(
        BepLongGoal(planId: plan.id!, title: 'Öz Bakım'),
      );
      await repo.insertShortGoal(BepShortGoal(
        longGoalId: longId,
        condition: 'Lavabo başında',
        behavior: 'Ellerini yıkar',
        criterion: '',
        method: '',
      ));
    }
    return plan;
  }

  Future<void> ac(WidgetTester tester, BepPlan plan) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        theme: ThemeData(fontFamily: 'Roboto'),
        home: BepPlanView(
          planId: plan.id!,
          student: ogrenci,
          classModel: sinif,
          teacher: ogretmen,
        ),
      ),
    ));
    await bekle(tester);
  }

  testWidgets('yeni plan 1. adımla açılır; İleri tanıyı kaydeder', (tester) async {
    final plan = await tester.runAsync(() => planKur());
    await ac(tester, plan!);

    await bekleKadar(tester, find.text('1/6 · Öğrenci ve Tanı'));
    expect(find.text('1/6 · Öğrenci ve Tanı'), findsOneWidget);
    expect(find.text('Amaçlar'), findsNothing, reason: 'eski sekmeler kalktı');

    final tani = bepEgitselTaniBankasi.first;
    await tester.tap(find.text(tani));
    await tester.pump();
    await ileri(tester);

    await bekleKadar(tester, find.text('2/6 · Kaba Değerlendirme'));
    expect(find.text('2/6 · Kaba Değerlendirme'), findsOneWidget);
    final kayitli = await tester.runAsync(() => repo.getPlan(plan.id!));
    expect(kayitli!.diagnosis, tani, reason: 'İleri bilgiyi kaydetmedi');
  });

  testWidgets('RAM raporundaki listede olmayan tanı eklenir', (tester) async {
    final plan = await tester.runAsync(() => planKur());
    await ac(tester, plan!);

    await tester.enterText(
        find.byKey(const ValueKey('bep_diger_tani')), 'Özel öğrenme güçlüğü');
    await tester.tap(find.byTooltip('Tanıyı ekle'));
    await tester.pump();
    expect(find.text('Özel öğrenme güçlüğü'), findsOneWidget);

    await ileri(tester);
    final kayitli = await tester.runAsync(() => repo.getPlan(plan.id!));
    expect(kayitli!.diagnosis, 'Özel öğrenme güçlüğü');
  });

  testWidgets('geri tuşu bir önceki adıma döner', (tester) async {
    final plan = await tester.runAsync(() => planKur());
    await ac(tester, plan!);

    await ileri(tester);
    await ileri(tester);
    await bekleKadar(tester, find.text('3/6 · BEP İçeriği'));
    expect(find.text('3/6 · BEP İçeriği'), findsOneWidget);

    // Telefonun geri tuşu.
    final dynamic uygulama = tester.state(find.byType(WidgetsApp));
    await uygulama.didPopRoute();
    await bekle(tester);
    await bekleKadar(tester, find.text('2/6 · Kaba Değerlendirme'));
    expect(find.text('2/6 · Kaba Değerlendirme'), findsOneWidget);
  });

  testWidgets('kaba değerlendirmede "Yapamıyor" amaç olur, 3. adımda görünür',
      (tester) async {
    final plan = await tester.runAsync(() => planKur());
    await ac(tester, plan!);

    await ileri(tester);
    // Dönem sonu seçenekleri bu adımda YOK (ayrı görünüm).
    expect(find.text('Dönem sonu değerlendirmesi'), findsNothing);

    await tester.tap(find.text('− Yapamıyor').first);
    // Kayıt bitene kadar "İleri" kilitli; sayaç güncellenince biter.
    await bekleKadar(tester, find.textContaining('1 / '));
    await ileri(tester);

    await bekleKadar(tester, find.text('3/6 · BEP İçeriği'));
    expect(find.text('3/6 · BEP İçeriği'), findsOneWidget);
    expect(find.text('1 kısa dönemli amaç'), findsOneWidget);
    expect(find.text('UZUN DÖNEMLİ AMAÇ'), findsOneWidget);
  });

  testWidgets('kurulmuş plan özetle açılır; dönem sonu ayrı görünüm',
      (tester) async {
    final plan = await tester.runAsync(() => planKur(amacli: true));
    await ac(tester, plan!);

    expect(find.text('PLANI DÜZENLE'), findsOneWidget);
    expect(find.text('1/6 · Öğrenci ve Tanı'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('bep_donem_sonu')));
    await bekle(tester);
    expect(find.text('Ellerini yıkar'), findsOneWidget);
    expect(find.byType(ChoiceChip), findsNWidgets(BepEvalStatus.values.length));

    // Geri tuşu özete döner, ekranı kapatmaz.
    final dynamic uygulama = tester.state(find.byType(WidgetsApp));
    await uygulama.didPopRoute();
    await bekle(tester);
    expect(find.text('PLANI DÜZENLE'), findsOneWidget);
  });

  testWidgets('dokunulmayan ortam adımı plana bir şey YAZMAZ', (tester) async {
    // Eskiden yaygın seçenekler hazır seçili geliyordu; adım geçişinde
    // otomatik kayıt bunları öğretmen görmeden plana ve PDF'e yazardı.
    final plan = await tester.runAsync(() => planKur());
    await ac(tester, plan!);
    for (var i = 0; i < 5; i++) {
      await ileri(tester);
    }
    await bekleKadar(tester, find.text('6/6 · Önizleme ve İndir'));
    expect(find.text('6/6 · Önizleme ve İndir'), findsOneWidget);
    var kayitli = await tester.runAsync(() => repo.getPlan(plan.id!));
    expect(kayitli!.physicalArrangements, isEmpty);
    expect(kayitli.socialArrangements, isEmpty);
    expect(kayitli.digitalSupports, isEmpty);

    // Bilerek seçince yazılır.
    final dynamic uygulama = tester.state(find.byType(WidgetsApp));
    await uygulama.didPopRoute();
    await bekle(tester);
    await uygulama.didPopRoute();
    await bekle(tester);
    await bekleKadar(tester, find.text('4/6 · Eğitim Ortamı'));
    expect(find.text('4/6 · Eğitim Ortamı'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('bep_sik_ortam')));
    await tester.pump();
    await ileri(tester);
    kayitli = await tester.runAsync(() => repo.getPlan(plan.id!));
    expect(kayitli!.physicalArrangements, isNotEmpty);
  });

  testWidgets('5. adımda seçilen yöntem plana yazılır', (tester) async {
    final plan = await tester.runAsync(() => planKur(amacli: true));
    await ac(tester, plan!);

    await tester.tap(find.text('Yöntem, Materyal ve Ölçüt'));
    await bekle(tester);
    await bekleKadar(tester, find.text('5/6 · Yöntem, Materyal ve Ölçüt'));
    expect(find.text('5/6 · Yöntem, Materyal ve Ölçüt'), findsOneWidget);

    await tester.tap(find.text('Gösterip Yaptırma'));
    await tester.pump();
    await ileri(tester);

    final kayitli = await tester.runAsync(() => repo.getPlan(plan.id!));
    expect(kayitli!.teachingMethods, 'Gösterip Yaptırma');
  });
}

/// Veritabanı okuyan ekran: pumpAndSettle yük altında takılır; gerçek
/// G/Ç için kısa runAsync turları.
Future<void> bekle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// [bulucu] görünene kadar bekler (en çok ~5 sn); görünmezse test düşer.
Future<void> bekleKadar(WidgetTester tester, Finder bulucu) async {
  for (var i = 0; i < 60 && bulucu.evaluate().isEmpty; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(bulucu, findsWidgets);
  await bekle(tester);
}

/// "İleri"ye basar ve bir sonraki adımın başlığı görünene kadar bekler.
///
/// Sabit bekleme tam takımın yükü altında yetmiyordu: kayıt bitmeden
/// adım değişmiyor, test başlığı bulamıyordu (1 Aralık 2026).
Future<void> ileri(WidgetTester tester) async {
  final baslik = find.textContaining('/6 · ');
  final simdiki = (baslik.evaluate().first.widget as Text).data!;
  final n = int.parse(simdiki.split('/').first);
  await tester.tap(find.byKey(const ValueKey('bep_ileri')));
  if (n < 6) {
    await bekleKadar(tester, find.textContaining('${n + 1}/6 · '));
  } else {
    await bekleKadar(tester, find.text('PLANI DÜZENLE'));
  }
}
