import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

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
import 'package:sinifcepte/features/classes/providers/absence_followup_provider.dart';
import 'package:sinifcepte/features/classes/screens/class_list_screen.dart';
import 'package:sinifcepte/features/classes/screens/sinif_evraklari_ekrani.dart';
import 'package:sinifcepte/features/classes/screens/student_list_screen.dart';
import 'package:sinifcepte/features/parent_portal/data/gelen_kutusu.dart';
import 'package:sinifcepte/features/parent_portal/data/models/parent_link_model.dart';
import 'package:sinifcepte/features/parent_portal/data/repositories/cloud_communication_repository.dart';
import 'package:sinifcepte/features/parent_portal/data/repositories/cloud_token_repository.dart';
import 'package:sinifcepte/features/parent_portal/data/repositories/devir_deposu.dart';
import 'package:sinifcepte/features/parent_portal/presentation/screens/eski_kayitlar_ekrani.dart';
import 'package:sinifcepte/features/parent_portal/presentation/screens/sinif_devri_ekrani.dart';
import 'package:sinifcepte/features/parent_portal/presentation/screens/sinif_velileri_ekrani.dart';
import 'package:sinifcepte/features/parent_portal/presentation/widgets/duyuru_penceresi.dart';
import 'package:sinifcepte/features/parent_portal/providers/cloud_communication_provider.dart';
import 'package:sinifcepte/features/parent_portal/providers/gelen_kutusu_provider.dart';
import 'package:sinifcepte/features/parent_portal/providers/parent_token_provider.dart';

/// Sadeleştirme 3. aşama: sınıf tek kavram, Veliler tek sayfa (18 Ekim 2026).
///
/// ## Neden bu testler var
/// Rehberlik sınıfının ayrı bir "Sınıfım" merkezi vardı; diğer sınıflara
/// dokununca yalnız öğrenci listesi açılıyordu. Veli Paneli kendi alt
/// çubuğunda beş sekme, içinde ikinci beş sekmeydi; kadro en dipteydi.
/// Kullanıcı kararları:
///   * sınıfa dokununca öğrenciler açılır, üstte Katılım · Devamsızlık ·
///     Oturma · Veliler · Evrak şeridi durur;
///   * Veliler tek sayfa: yanıt bekleyenler, yazışmalar, derse giren
///     öğretmenler ("Okuldan öğretmen ekle" görünür), veli bağlantıları.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  AppConfig.testDbNameOverride = 'veliler_ve_sinif_sayfasi_test.db';
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  const uid = 'ogretmenUid1';

  late ClassModel rehberlik;
  late ClassModel dersSinifi;
  late int aliId;

  Future<void> bekleKadar(WidgetTester tester, bool Function() kosul) async {
    for (var i = 0; i < 200 && !kosul(); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> bekle(WidgetTester tester, [int tur = 12]) async {
    for (var i = 0; i < tur; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      await tester.pump();
    }
  }

  setUpAll(() async {
    // Gerçek yazı tipi: test yazı tipinde her harf kare çizilir.
    final yukleyici = FontLoader('Roboto')
      ..addFont(rootBundle.load('assets/fonts/NotoSans-Regular.ttf'))
      ..addFont(rootBundle.load('assets/fonts/NotoSans-Bold.ttf'));
    await yukleyici.load();
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    // Önbellekteki eski örnek önceki testin duyurusunu taşır.
    PrefsService.resetCache();
    await DatabaseHelper.instance.resetForTests();
    final rid = await ClassRepository().insertClass(const ClassModel(
        name: '5-A', subject: 'Türkçe', academicYear: '2026-2027', isHomeroom: true));
    final did = await ClassRepository().insertClass(
        const ClassModel(name: '6-B', subject: 'Türkçe', academicYear: '2026-2027'));
    rehberlik = ClassModel(
        id: rid, name: '5-A', subject: 'Türkçe', academicYear: '2026-2027', isHomeroom: true);
    dersSinifi = ClassModel(id: did, name: '6-B', subject: 'Türkçe', academicYear: '2026-2027');
    aliId = await StudentRepository().insertStudent(
        StudentModel(classId: rid, schoolNumber: 1, firstName: 'Ali', lastName: 'YILMAZ'));
    await StudentRepository().insertStudent(
        StudentModel(classId: rid, schoolNumber: 2, firstName: 'Ayşe', lastName: 'KAYA'));
  });

  group('Veliler sayfası (tek sayfa)', () {
    late _SahteBulut bulut;

    Future<ProviderContainer> ac(
      WidgetTester tester, {
      List<SohbetOzeti>? sohbetler,
      SahipsizBaglar sahipsiz = SahipsizBaglar.bos,
      bool bekleyenVar = true,
    }) async {
      tester.view.physicalSize = const Size(1080, 4400);
      tester.view.devicePixelRatio = 2.5;
      addTearDown(tester.view.reset);
      bulut = _SahteBulut();
      // Sınıf kalıcı rastgele anahtar alır (A1); kimlik elle kurulmaz.
      final cls = CloudIds.classId(teacherUid: uid, localClassId: rehberlik.id!);
      final kap = ProviderContainer(overrides: [
        // Gelen kutusu ve eski kayıtlar gerçek buluta gitmesin.
        gelenKutusuProvider.overrideWith((ref) async => GelenKutusuDurumu(
              bulutVar: true,
              siniflar: [GelenKutusuSinifi(classCloudId: cls, ad: '5-A', kendi: true, aciklama: '')],
              sohbetler: sohbetler ?? [_sohbet(cls)],
              randevular: const [],
              bildirimler: const [],
              eksik: false,
            )),
        sahipsizVeliBaglariProvider.overrideWith((ref) async => sahipsiz),
        teacherProfileProvider.overrideWith((ref) => _SahteProfil(uid)),
        cloudCommunicationRepositoryProvider.overrideWithValue(bulut),
        classLinkedParentsProvider(rehberlik).overrideWith((ref) async => [_bag()]),
        classAppointmentsCloudProvider(cls).overrideWith((ref) async => bekleyenVar ? [_randevu()] : []),
        classStatusReportsCloudProvider(cls).overrideWith((ref) async => bekleyenVar ? [_bildirim()] : []),
        classStaffProvider(cls).overrideWith((ref) async => const [
              CloudStaffMember(teacherUid: uid, teacherName: 'Sınıf Öğretmeni', branch: 'Türkçe', isHomeroom: true),
              CloudStaffMember(teacherUid: 'matUid2', teacherName: 'Ahmet Yılmaz', branch: 'Matematik'),
            ]),
      ]);
      addTearDown(kap.dispose);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: kap,
        child: MaterialApp(home: SinifVelileriEkrani(classModel: rehberlik)),
      ));
      await bekleKadar(tester, () => find.text('1/2 öğrencinin velisi bağlı').evaluate().isNotEmpty);
      return kap;
    }

    testWidgets('KRITIK: bölümler sırayla, sekme yok; kadro ve ekle düğmesi görünür', (tester) async {
      await ac(tester);

      expect(find.text('1/2 öğrencinin velisi bağlı'), findsOneWidget);
      expect(find.text('Duyuru yap'), findsOneWidget);
      expect(find.byType(TabBar), findsNothing, reason: 'iç içe sekme yok');
      expect(find.byType(BottomNavigationBar), findsNothing);

      // 1 Aralık 2026: mesajlar en üstte ("veliler e basınca gelen kutusu
      // en başta olmalı"); veli kodları VELİLER grubunda.
      double ust(Finder f) => tester.getTopLeft(f).dy;
      final y = [
        for (final t in ['MESAJLAR', 'YANIT BEKLEYENLER', 'DUYURULAR', 'VELİLER'])
          ust(find.text(t)),
        ust(find.byKey(const ValueKey('veli_baglanti_ozeti'))),
        ust(find.text('DERSE GİREN ÖĞRETMENLER')),
      ];
      for (var i = 1; i < y.length; i++) {
        expect(y[i], greaterThan(y[i - 1]), reason: 'bölüm sırası ($i)');
      }
      expect(find.text('2 yeni'), findsOneWidget, reason: 'bekleyen bildirim + randevu');
      // Yazışma satırı: veli adı (yakınlık eki atılır), öğrenci, son mesaj.
      expect(find.text('Fatma YILMAZ'), findsOneWidget);
      expect(find.text('Yarın gelemeyecek'), findsOneWidget);
      expect(find.text('2 okunmamış'), findsOneWidget, reason: 'MESAJLAR etiketi');
      expect(find.byKey(const ValueKey('veliler_yeni_mesaj')), findsOneWidget);
      expect(find.byKey(const ValueKey('eski_kayitlar')), findsNothing, reason: 'eski kayıt yok');
      expect(find.text('Gelen kutusu'), findsNothing, reason: 'eski "gelen kutusu" satırı kalktı');
      expect(find.text('1 öğrencinin velisi bağlanmadı · kodunu verin'), findsOneWidget);
      // Eski görünüm: iki büyük düğme, "Gönderilenler", "Veli bağlantıları" başlığı.
      expect(find.byType(ElevatedButton), findsNothing);
      expect(find.text('Gönderilenler'), findsNothing);
      expect(find.text('Veli bağlantıları'), findsNothing);

      // Kadro: branş öğretmeni listede, sınıf öğretmeninin kendi satırı yok.
      // (Bölüm açılınca sınıf öğretmeninin satırını onarır ve listeyi
      // tazeler; yeni liste gelene kadar beklenir.)
      await bekleKadar(tester, () => find.text('Ahmet Yılmaz · Matematik').evaluate().isNotEmpty);
      expect(find.text('Ahmet Yılmaz · Matematik'), findsOneWidget);
      expect(find.text('Sınıf Öğretmeni · Türkçe'), findsNothing);
      expect(find.byKey(const ValueKey('kadroya_ogretmen_ekle')), findsOneWidget);
      expect(find.text('Okuldan öğretmen ekle'), findsOneWidget);

      expect(find.text('Veli kodları'), findsOneWidget);
      expect(find.text('Veli rehberi'), findsOneWidget);
      await bekle(tester);
    });

    testWidgets('bekleyen ve yazışma yoksa: YANIT BEKLEYENLER çizilmez, "Henüz yazışma yok"', (tester) async {
      await ac(tester, sohbetler: const [], bekleyenVar: false);
      await bekle(tester);
      expect(find.text('YANIT BEKLEYENLER'), findsNothing);
      expect(find.text('Henüz yazışma yok'), findsOneWidget);
      expect(find.byKey(const ValueKey('veliler_yeni_mesaj')), findsOneWidget);
      expect(find.byKey(const ValueKey('veliler_gecmis')), findsOneWidget, reason: 'geçmiş VELİLER grubunda');
    });

    testWidgets('beşten çok yazışma: ilk beşi ve "Bütün yazışmalar"', (tester) async {
      // Sınıf kalıcı rastgele anahtar alır (A1); kimlik elle kurulmaz.
      final cls = CloudIds.classId(teacherUid: uid, localClassId: rehberlik.id!);
      await ac(tester, sohbetler: [
        for (var i = 0; i < 7; i++)
          _sohbet(cls, ogrenci: 'stu$i', veli: 'Anne: Veli $i', simdi: DateTime.now().subtract(Duration(minutes: i))),
      ]);
      await bekle(tester);
      expect(find.text('Veli 0'), findsOneWidget, reason: 'en yeni');
      expect(find.text('Veli 4'), findsOneWidget);
      expect(find.text('Veli 5'), findsNothing);
      expect(find.byKey(const ValueKey('veliler_tum_yazismalar')), findsOneWidget);
      expect(find.text('7 yazışma'), findsOneWidget);
    });

    testWidgets('KRITIK: eski kayıt varsa en dipte tek satır; dokununca Eski kayıtlar ekranı', (tester) async {
      final eski = BulutVeliBagi(
        bag: ParentLinkModel(
          id: 'eski1',
          parentUserId: 'veliUid9',
          parentName: 'Hatice KARA',
          studentId: 99,
          studentName: 'Can KARA',
          studentNumber: 9,
          schoolId: 'okul1',
          schoolName: 'Okul',
          classId: 99,
          className: '7-C',
          linkedAt: DateTime(2026, 9, 1),
          linkedViaTokenCode: 'kod9',
          classCloudId: 'cls_${uid}_99',
          studentCloudId: 'stu_${uid}_99',
        ),
        codeHash: 'h9',
      );
      await ac(tester, sahipsiz: SahipsizBaglar(hepsi: [eski], sahipsiz: [eski]));
      await bekleKadar(tester, () => find.byKey(const ValueKey('eski_kayitlar')).evaluate().isNotEmpty);
      expect(find.text('1 veli silinmiş kayda bağlı'), findsOneWidget);
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('eski_kayitlar'))).dy,
        greaterThan(tester.getTopLeft(find.text('DERSE GİREN ÖĞRETMENLER')).dy),
        reason: 'en dipte',
      );
      await tester.tap(find.byKey(const ValueKey('eski_kayitlar')));
      await bekleKadar(tester, () => find.byType(EskiKayitlarEkrani).evaluate().isNotEmpty);
      await bekle(tester);
      expect(find.text('Can KARA'), findsOneWidget);
      expect(find.text('Anne: Hatice KARA · 7-C'), findsOneWidget);
      expect(find.byKey(const ValueKey('sahipsiz_kaldir')), findsOneWidget);
    });

    testWidgets('Ö8: atlatılan sınıfta kadro uyarısı çıkar, "Gözden geçirdim" ile kalkar', (tester) async {
      await tester.runAsync(() => KadroGozdenGecir.isaretle([rehberlik.id!]));
      await ac(tester);
      await bekleKadar(tester, () => find.byKey(const ValueKey('kadro_uyarisi')).evaluate().isNotEmpty);
      expect(find.textContaining('kadro geçen yıldan'), findsOneWidget);
      await tester.ensureVisible(find.byKey(const ValueKey('kadro_gozden_gecirdim')));
      await tester.tap(find.byKey(const ValueKey('kadro_gozden_gecirdim')));
      await bekleKadar(tester, () => find.byKey(const ValueKey('kadro_uyarisi')).evaluate().isEmpty);
      expect(find.byKey(const ValueKey('kadro_uyarisi')), findsNothing);
      expect(await tester.runAsync(() => KadroGozdenGecir.gerekli(rehberlik.id!)), isFalse);
    });

    testWidgets('KRITIK: bekleyen randevu onaylanır, bildirim "görüldü" yapılır', (tester) async {
      await ac(tester);

      expect(find.textContaining('Randevu · Ali YILMAZ'), findsOneWidget);
      await tester.tap(find.text('Onayla'));
      await bekle(tester);
      expect(bulut.randevuYanitlari, ['randevu1:confirmed']);

      expect(find.textContaining('Erken çıkış'), findsOneWidget);
      await tester.tap(find.text('Görüldü'));
      await bekle(tester);
      expect(bulut.gorulenBildirimler, ['bildirim1']);
    });

    testWidgets('KRITIK: duyuru tam sayfada yazılır; tür seçilir, boşken gönderilmez', (tester) async {
      await ac(tester);

      await tester.tap(find.byKey(const ValueKey('veliler_duyuru_yap')));
      await bekleKadar(tester, () => find.byType(DuyuruYazEkrani).evaluate().isNotEmpty);
      expect(find.text('5-A velilerine'), findsOneWidget);

      FilledButton gonder() => tester.widget<FilledButton>(find.byKey(const ValueKey('duyuru_gonder')));
      expect(gonder().onPressed, isNull, reason: 'başlık ve metin boş');

      // Tarih yalnız sınav ve etkinlikte sorulur.
      expect(find.byKey(const ValueKey('duyuru_tarih')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('duyuru_tur_exam')));
      await tester.pump();
      expect(find.text('SINAV TARİHİ'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('duyuru_tur_normal')));
      await tester.pump();
      expect(find.byKey(const ValueKey('duyuru_tarih')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('duyuru_tur_exam')));
      await tester.pump();

      await tester.enterText(find.byKey(const ValueKey('duyuru_baslik')), 'Matematik 1. yazılı');
      await tester.pump();
      expect(gonder().onPressed, isNull, reason: 'metin boş');
      await tester.enterText(find.byKey(const ValueKey('duyuru_metin')), 'Konular: kesirler.');
      await tester.pump();
      expect(gonder().onPressed, isNotNull);

      await tester.tap(find.byKey(const ValueKey('duyuru_gonder')));
      await bekleKadar(tester, () => bulut.duyurular.isNotEmpty);
      expect(bulut.duyurular, ['Matematik 1. yazılı|Konular: kesirler.|exam|null']);
      await bekleKadar(tester, () => find.text('Duyuru velilere gönderildi.').evaluate().isNotEmpty);
      await bekleKadar(tester, () => find.byType(DuyuruYazEkrani).evaluate().isEmpty);
      expect(find.byType(DuyuruYazEkrani), findsNothing, reason: 'Veliler sayfasına dönülür');
      await bekleKadar(tester, () => find.text('1 duyuru · okunma sayıları ve silme').evaluate().isNotEmpty);
      expect(find.text('1 duyuru · okunma sayıları ve silme'), findsOneWidget);
      await bekle(tester);
    });

    testWidgets('duyurudan geri çıkılırsa hiçbir şey gönderilmez', (tester) async {
      await ac(tester);
      await tester.tap(find.byKey(const ValueKey('veliler_duyuru_yap')));
      await bekleKadar(tester, () => find.byType(DuyuruYazEkrani).evaluate().isNotEmpty);
      await tester.enterText(find.byKey(const ValueKey('duyuru_baslik')), 'Yarım kalan');
      await tester.enterText(find.byKey(const ValueKey('duyuru_metin')), 'Taslak');
      // Telefonun geri tuşu.
      await tester.binding.handlePopRoute();
      await bekleKadar(tester, () => find.byType(DuyuruYazEkrani).evaluate().isEmpty);
      await bekle(tester);
      expect(bulut.duyurular, isEmpty);
      expect(find.text('Okunma sayıları ve silme'), findsOneWidget, reason: 'yerelde de kayıt yok');
    });

    testWidgets('Google girişi yoksa bulut bölümleri yerine açıklama; veli rehberi duruyor', (tester) async {
      tester.view.physicalSize = const Size(1080, 3200);
      tester.view.devicePixelRatio = 2.5;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(ProviderScope(
        overrides: [teacherProfileProvider.overrideWith((ref) => _SahteProfil('local_teacher'))],
        child: MaterialApp(home: SinifVelileriEkrani(classModel: rehberlik)),
      ));
      await tester.pump();
      expect(find.textContaining('Google ile giriş'), findsOneWidget);
      expect(find.text('Duyuru yap'), findsNothing);
      expect(find.text('Okuldan öğretmen ekle'), findsNothing);
      expect(find.text('Veli rehberi'), findsOneWidget);
    });
  });

  group('Sınıf sayfası şeridi', () {
    Future<void> sinifAc(WidgetTester tester, ClassModel sinif) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.5;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(ProviderScope(
        overrides: [teacherProfileProvider.overrideWith((ref) => _SahteProfil('local_teacher'))],
        child: MaterialApp(home: StudentListScreen(classModel: sinif)),
      ));
      await bekleKadar(tester, () => find.byKey(const ValueKey('serit_evrak')).evaluate().isNotEmpty);
    }

    testWidgets('KRITIK: ders sınıfında Veliler ve Devamsızlık pasif, dokununca nedenini söylüyor',
        (tester) async {
      await sinifAc(tester, dersSinifi);
      for (final k in ['serit_katilim', 'serit_devamsizlik', 'serit_oturma', 'serit_veliler', 'serit_evrak']) {
        expect(find.byKey(ValueKey(k)), findsOneWidget, reason: k);
      }

      await tester.tap(find.byKey(const ValueKey('serit_veliler')));
      await tester.pump();
      expect(find.textContaining('rehberlik sınıfında kurulur'), findsOneWidget);
      expect(find.byType(SinifVelileriEkrani), findsNothing);

      await tester.tap(find.byKey(const ValueKey('serit_devamsizlik')));
      await tester.pump();
      expect(find.textContaining('rehberlik sınıfınız değil'), findsOneWidget);
      await bekle(tester);
    });

    testWidgets('KRITIK: rehberlik sınıfında Veliler sayfası ve şube evrakları açılıyor', (tester) async {
      await sinifAc(tester, rehberlik);
      expect(find.textContaining('Rehberlik sınıfım'), findsOneWidget, reason: 'üst çubuk alt başlığı');
      await bekleKadar(tester, () => find.byKey(const ValueKey('sinif_sayilari')).evaluate().isNotEmpty);
      // Öğrenci modelinde cinsiyet varsayılanı "Erkek".
      expect(find.text('2 öğrenci · 0 kız · 2 erkek'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('serit_veliler')));
      await bekleKadar(tester, () => find.byType(SinifVelileriEkrani).evaluate().isNotEmpty);
      expect(find.byType(SinifVelileriEkrani), findsOneWidget);
      Navigator.of(tester.element(find.byType(SinifVelileriEkrani))).pop();
      // Geri geçiş animasyonu bitmeden dokunulursa dokunuş kapanan sayfaya düşer.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await bekle(tester);

      await tester.tap(find.byKey(const ValueKey('serit_evrak')));
      await bekleKadar(tester, () => find.byType(SinifEvraklariEkrani).evaluate().isNotEmpty);
      expect(find.text('Nöbetçi Listesi'), findsOneWidget);
      expect(find.text('Veli Toplantı Tutanağı & İmza Sirküsü'), findsOneWidget);
      await bekle(tester);
    });

    // Kullanıcı (26 Ekim 2026): listenin üstündeki "Devamsız Öğrenciler"
    // şeridi gereksiz; şeritteki Devamsızlık düğmesi aynı listeyi açıyor.
    testWidgets('devamsız öğrenci varken listenin üstünde ayrı şerit yok, kartta rozet var', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.5;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          teacherProfileProvider.overrideWith((ref) => _SahteProfil('local_teacher')),
          absentStudentIdsProvider(rehberlik.id!).overrideWithValue({aliId}),
        ],
        child: MaterialApp(home: StudentListScreen(classModel: rehberlik)),
      ));
      await bekleKadar(tester, () => find.text('Ali YILMAZ').evaluate().isNotEmpty);

      expect(find.textContaining('Devamsız Öğrenciler'), findsNothing);
      expect(find.text('Devamsız'), findsOneWidget, reason: 'işaretli öğrencinin kart rozeti');
      expect(find.byKey(const ValueKey('serit_devamsizlik')), findsOneWidget);
      await bekle(tester);
    });

    // Kullanıcı (26 Ekim 2026): "Sınıf atlat her sınıfta gereksiz, yalnız
    // Sınıflar'ın ⋮ menüsünde olmalı. Her sınıfın ⋮ menüsünde sınıf
    // listesi PDF olmalı."
    testWidgets('KRITIK: sınıfın ⋮ menüsünde sınıf listesi PDF var, sınıf atlatma yok', (tester) async {
      await sinifAc(tester, rehberlik);
      await tester.tap(find.byIcon(Icons.more_vert_rounded).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Sınıf listesi (PDF)'), findsOneWidget);
      expect(find.textContaining('Atlat'), findsNothing);
      expect(find.textContaining('Tüm Sınıfı Taşı'), findsNothing);
      await tester.tapAt(const Offset(10, 10));
      await tester.pump(const Duration(milliseconds: 400));
      await bekle(tester);
    });

    testWidgets('ders sınıfının evrak sayfasında şube evrakı yok, nedeni yazıyor', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.5;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(ProviderScope(
        overrides: [teacherProfileProvider.overrideWith((ref) => _SahteProfil('local_teacher'))],
        child: MaterialApp(home: SinifEvraklariEkrani(classModel: dersSinifi)),
      ));
      await bekle(tester);
      expect(find.text('Sınıf Öğrenci Listesi Formu'), findsOneWidget);
      expect(find.text('Nöbetçi Listesi'), findsNothing);
      expect(find.textContaining('rehberlik sınıfınızın sayfasında'), findsOneWidget);
    });
  });

  testWidgets('KRITIK A5: yeni kaydı bulunan öğrencinin velisi tek dokunuşla taşınır; kaldırma yalnız ötekine',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 3200);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    BulutVeliBagi eski(String veli, String ogrenci, String ad, int no) => BulutVeliBagi(
          bag: ParentLinkModel(
            id: '${veli}_stu_${uid}_$ogrenci',
            parentUserId: veli,
            parentName: 'Veli $veli',
            studentId: 0,
            studentName: ad,
            studentNumber: no,
            schoolId: 'okul1',
            schoolName: 'Okul',
            classId: 0,
            className: '5-A',
            linkedAt: DateTime(2026, 9, 1),
            linkedViaTokenCode: '',
            classCloudId: 'cls_${uid}_eski',
            studentCloudId: 'stu_${uid}_$ogrenci',
          ),
          codeHash: '',
        );
    // Telefon yedeksiz değişti: Ali telefonda yeni kimlikle (no 1) duruyor,
    // Can'ın kaydı hiç yok.
    final ali = eski('veliA', 'eski77', 'Ali YILMAZ', 1);
    final can = eski('veliC', 'eski78', 'Can KARA', 9);
    // Can'ın aynı no + soyadıyla kaydı yalnız eski okuldaki sınıfta var:
    // aday değil (eski okulun veli bölümü kapalı, A4).
    await tester.runAsync(() async {
      final eid = await ClassRepository().insertClass(
          const ClassModel(name: '7-C', subject: 'Türkçe', academicYear: '2026-2027'));
      await StudentRepository().insertStudent(
          StudentModel(classId: eid, schoolNumber: 9, firstName: 'Can', lastName: 'KARA'));
      await ClassRepository().eskiOkulaAl([eid], 'Eski Ortaokulu');
    });
    final tasima = _SahteTasimaDeposu();
    final oda = _OdaKuran();
    final kap = ProviderContainer(overrides: [
      sahipsizVeliBaglariProvider.overrideWith((ref) async => SahipsizBaglar(hepsi: [ali, can], sahipsiz: [ali, can])),
      gelenKutusuProvider.overrideWith((ref) async => GelenKutusuDurumu.bulutsuz),
      teacherProfileProvider.overrideWith((ref) => _SahteProfil(uid)),
      cloudCommunicationRepositoryProvider.overrideWithValue(oda),
      devirDeposuProvider.overrideWithValue(tasima),
    ]);
    addTearDown(kap.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: kap,
      child: const MaterialApp(home: EskiKayitlarEkrani()),
    ));
    await bekleKadar(tester, () => find.byKey(const ValueKey('yeniden_eslestir')).evaluate().isNotEmpty);

    expect(find.text('YENİ KAYDI BULUNANLAR'), findsOneWidget);
    expect(find.text('5-A · No 1 · 1 veli'), findsOneWidget);
    expect(find.text('KAYDI BULUNAMAYANLAR'), findsOneWidget);
    expect(find.text('Can KARA'), findsOneWidget);
    expect(find.text('7-C · No 9 · 1 veli'), findsNothing, reason: 'eski okul öğrencisi aday değil');
    expect(find.text('Ali YILMAZ'), findsOneWidget, reason: 'Ali yalnız taşınacaklarda');

    // Kaldırma yalnız eşleşmeyene uygulanır.
    await tester.tap(find.byKey(const ValueKey('sahipsiz_kaldir')));
    await bekleKadar(tester, () => find.text('Bağlantılar kaldırılsın mı?').evaluate().isNotEmpty);
    expect(find.textContaining('1 veli bağlantısı ve kodu kapatılacak'), findsOneWidget);
    await bekle(tester, 10);
    await tester.tap(find.text('Vazgeç'));
    await bekleKadar(tester, () => find.text('Bağlantılar kaldırılsın mı?').evaluate().isEmpty);

    await tester.tap(find.byKey(const ValueKey('yeniden_eslestir')));
    await bekleKadar(tester, () => tasima.cagrilar.isNotEmpty);
    final rehberlikBulut = CloudIds.classId(teacherUid: uid, localClassId: rehberlik.id!);
    expect(oda.kurulan, [rehberlikBulut], reason: 'hedef sınıfın odası önce kurulur');
    final t = tasima.cagrilar.single.single;
    expect(t.eski, 'stu_${uid}_eski77');
    expect(t.yeni, CloudIds.studentId(teacherUid: uid, localStudentId: aliId));
    expect(t.sinif, rehberlikBulut);
    expect(t.sinifAdi, '5-A');
    expect(t.ogrenciAdi, 'Ali YILMAZ');
    expect(t.okulNo, 1);
    await bekleKadar(tester, () => find.textContaining('yeni kayda taşındı').evaluate().isNotEmpty);
    expect(find.textContaining('1 veli yeni kayda taşındı'), findsOneWidget);
  });

  testWidgets('A4: tayinde eski okulda kalan sınıf ayrı grupta; rehberlik kartı değil, veli bölümü nedenini söyler',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    await tester.runAsync(() => ClassRepository().eskiOkulaAl([rehberlik.id!], 'Eski Ortaokulu'));
    await tester.pumpWidget(ProviderScope(
      overrides: [teacherProfileProvider.overrideWith((ref) => _SahteProfil('local_teacher'))],
      child: const MaterialApp(home: ClassListScreen()),
    ));
    await bekleKadar(tester, () => find.text('Eski okul: Eski Ortaokulu').evaluate().isNotEmpty);
    expect(find.text('Eski okul: Eski Ortaokulu'), findsOneWidget);
    expect(find.byKey(const ValueKey('rehberlik_sinifi_karti')), findsNothing, reason: 'rehberlik unvanı düştü');
    expect(
      tester.getTopLeft(find.text('5-A')).dy,
      greaterThan(tester.getTopLeft(find.text('6-B')).dy),
      reason: 'eski okul grubu en altta',
    );
    await tester.tap(find.text('5-A'));
    await bekleKadar(tester, () => find.byKey(const ValueKey('serit_veliler')).evaluate().isNotEmpty);
    // Geçiş bitmeden uyarı iki sayfanın iskeletinde de görünür.
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.byKey(const ValueKey('serit_veliler')));
    await tester.pump();
    expect(find.textContaining('eski okulunuzda (Eski Ortaokulu) kaldı'), findsOneWidget);
    await bekle(tester);
  });

  testWidgets('KRITIK: Sınıflar listesinde rehberlik sınıfı en üstte tek kart, sınıf sayfasını açıyor',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [teacherProfileProvider.overrideWith((ref) => _SahteProfil('local_teacher'))],
      child: const MaterialApp(home: ClassListScreen()),
    ));
    await bekleKadar(tester, () => find.byKey(const ValueKey('rehberlik_sinifi_karti')).evaluate().isNotEmpty);

    expect(find.byKey(const ValueKey('rehberlik_sinifi_karti')), findsOneWidget);
    expect(find.text('5-A · Türkçe'), findsOneWidget);
    expect(find.text('5-A'), findsNothing, reason: 'rehberlik sınıfı gruplarda ikinci kez yok');
    expect(find.text('6-B'), findsOneWidget);
    expect(find.text('REHBERLİK & ŞUBE MERKEZİ'), findsNothing);

    final kart = tester.getTopLeft(find.byKey(const ValueKey('rehberlik_sinifi_karti'))).dy;
    expect(kart, lessThan(tester.getTopLeft(find.text('6-B')).dy));

    await tester.tap(find.byKey(const ValueKey('rehberlik_sinifi_karti')));
    await bekleKadar(tester, () => find.byType(StudentListScreen).evaluate().isNotEmpty);
    expect(find.byType(StudentListScreen), findsOneWidget);
    await bekle(tester);
  });

  test('KRITIK: Sınıfım merkezi, sekmeli veli paneli ve toplu duyuru silindi', () {
    for (final yol in [
      'lib/features/classes/screens/my_class_hub_screen.dart',
      'lib/features/parent_portal/presentation/screens/teacher_parent_panel_screen.dart',
      'lib/features/parent_portal/presentation/widgets/class_parent_communication_modal.dart',
      'lib/features/parent_portal/presentation/widgets/class_staff_manager_modal.dart',
      'lib/features/parent_portal/presentation/screens/bulk_announcement_screen.dart',
    ]) {
      expect(File(yol).existsSync(), isFalse, reason: yol);
    }
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.dart')) continue;
      final kod = f.readAsStringSync();
      for (final ad in [
        'MyClassHubScreen',
        'TeacherParentPanelScreen',
        'ClassParentCommunicationModal',
        'ClassStaffManagerModal',
        'BulkAnnouncementScreen',
      ]) {
        expect(kod.contains(ad), isFalse, reason: '${f.path}: $ad');
      }
    }
  });

  test('KRITIK: Veliler sayfası tek katman (sekme ve alt çubuk yok)', () {
    final s = File('lib/features/parent_portal/presentation/screens/sinif_velileri_ekrani.dart')
        .readAsStringSync();
    expect(s.contains('TabBar'), isFalse);
    expect(s.contains('bottomNavigationBar'), isFalse);
    expect(s.contains('SinifKadrosuBolumu('), isTrue, reason: 'kadro sayfanın içinde');
  });
}

SohbetOzeti _sohbet(
  String cls, {
  String ogrenci = 'stu1',
  String veli = 'Anne: Fatma YILMAZ',
  DateTime? simdi,
}) =>
    SohbetOzeti(
      classCloudId: cls,
      studentCloudId: ogrenci,
      parentUserId: 'veli_$ogrenci',
      studentName: 'Ali YILMAZ',
      parentName: veli,
      sonMesaj: 'Yarın gelemeyecek',
      sonZaman: simdi ?? DateTime.now(),
      sonYazanVeli: true,
      okunmamis: 2,
    );

ParentLinkModel _bag() => ParentLinkModel(
      id: 'bag1',
      parentUserId: 'veliUid1',
      parentName: 'Fatma YILMAZ',
      studentId: 1,
      studentName: 'Ali YILMAZ',
      studentNumber: 1,
      schoolId: 'okul1',
      schoolName: 'Okul',
      classId: 1,
      className: '5-A',
      linkedAt: DateTime(2026, 10, 1),
      linkedViaTokenCode: 'kod',
    );

CloudAppointment _randevu() => CloudAppointment(
      id: 'randevu1',
      studentCloudId: 'stu1',
      studentName: 'Ali YILMAZ',
      parentUserId: 'veliUid1',
      parentName: 'Fatma YILMAZ',
      teacherName: 'Sınıf Öğretmeni',
      appointmentDate: DateTime(2026, 10, 20),
      timeSlot: '13:30',
      topic: 'Ödev takibi',
      createdAt: DateTime(2026, 10, 17),
    );

CloudStatusReport _bildirim() => CloudStatusReport(
      id: 'bildirim1',
      studentCloudId: 'stu1',
      studentName: 'Ali YILMAZ',
      parentUserId: 'veliUid1',
      parentName: 'Fatma YILMAZ',
      type: 'early_leave',
      title: 'Erken çıkış',
      details: 'Saat 12:30 hastaneye',
      createdAt: DateTime(2026, 10, 18, 8),
    );

class _SahteTasimaDeposu extends DevirDeposu {
  final cagrilar = <List<BagTasima>>[];

  @override
  Future<({int tasinan, String? hata, bool kalici})> baglariTasi(List<BagTasima> tasimalar) async {
    cagrilar.add(tasimalar);
    return (tasinan: tasimalar.length, hata: null, kalici: false);
  }
}

class _OdaKuran extends CloudCommunicationRepository {
  final kurulan = <String>[];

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
    kurulan.add(classCloudId);
    return true;
  }
}

class _SahteProfil extends TeacherProfileNotifier {
  _SahteProfil(String id) {
    state = TeacherProfileModel(
      id: id,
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

/// Bulut yazmaları yapılmaz; çağrılar kaydedilir.
class _SahteBulut extends CloudCommunicationRepository {
  final randevuYanitlari = <String>[];
  final gorulenBildirimler = <String>[];
  final duyurular = <String>[];

  @override
  Future<bool> publishAnnouncement({
    required String classCloudId,
    required String announcementId,
    required String title,
    required String content,
    required String authorName,
    required String authorUid,
    String priority = 'normal',
    DateTime? eventAt,
  }) async {
    duyurular.add('$title|$content|$priority|$eventAt');
    return true;
  }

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
  }) async =>
      true;

  @override
  Future<bool> updateAppointmentStatus({
    required String classCloudId,
    required String appointmentId,
    required String status,
    String? responseNote,
  }) async {
    randevuYanitlari.add('$appointmentId:$status');
    return true;
  }

  @override
  Future<bool> acknowledgeStatusReport({
    required String classCloudId,
    required String reportId,
    String? teacherNote,
  }) async {
    gorulenBildirimler.add(reportId);
    return true;
  }
}
