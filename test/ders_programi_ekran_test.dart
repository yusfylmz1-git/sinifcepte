import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:sinifcepte/features/auth_profile/data/models/teacher_profile_model.dart';
import 'package:sinifcepte/features/schedule/models/lesson_model.dart';
import 'package:sinifcepte/features/schedule/models/schedule_settings.dart';
import 'package:sinifcepte/features/schedule/providers/schedule_provider.dart';
import 'package:sinifcepte/features/schedule/screens/schedule_screen.dart';
import 'package:sinifcepte/features/schedule/screens/schedule_table_preview_screen.dart';
import 'package:sinifcepte/features/schedule/utils/program_gunleri.dart';
import 'package:sinifcepte/features/schedule/utils/schedule_pdf_generator.dart';

/// Ders Programı düzeltmeleri (DEG-14/15/16, 27 Aralık 2026).
///
/// ## Neden bu testler var
/// - Tablo & PDF ekranında üç düğme (üstte "PDF / Yazdır", altta "WhatsApp
///   / Paylaş" ve "A4 PDF Çıktısı Al") aynı yazdırma penceresini açıyordu;
///   "Resmî MEB" düğmesi hiçbir şey yapmıyordu.
/// - Belge A4 yatay kuruluyordu ama yazdırma penceresi dikey A4 açıldığı
///   için sayfa dikey kağıda küçülüyordu; kullanıcı "keşke yatay olsaydı"
///   dedi.
/// - Haftalık Ders Akışı'nda gün düğmeleri kayan listede sabit boşlukla
///   diziliydi; telefonda Cuma ekrandan taşıyordu.
/// - Ders ekleme penceresi Cumartesi/Pazar'ı seçtiriyordu ama gün listesi,
///   tablo ve PDF yalnız beş günü gösteriyordu: hafta sonu dersi hiçbir
///   yerde görünmüyordu. İlk düzeltmede kısaltma "ilk üç harf" olunca
///   Cuma/Cumartesi "Cum", Pazartesi/Pazar "Paz" görünmüştü.
final _dersler = [
  LessonModel(lessonName: 'Türkçe', className: '5-A', day: 'Pazartesi', lessonHourIndex: 0, color: Colors.blue),
  LessonModel(lessonName: 'Türkçe', className: '6-B', day: 'Cuma', lessonHourIndex: 2, color: Colors.green),
];

final _haftaSonuyla = [
  ..._dersler,
  LessonModel(lessonName: 'DYK Türkçe', className: '8-A', day: 'Cumartesi', lessonHourIndex: 1, color: Colors.red),
];

const _profil = TeacherProfileModel(
  id: 'ogr1',
  firstName: 'Deneme',
  lastName: 'Öğretmen',
  branch: 'Türkçe',
  schoolName: 'Deneme Ortaokulu',
  schoolId: 'okul1',
  schoolPrincipalName: 'Müdür',
  email: 'deneme@example.com',
);

String _kaynak(String yol) => File(yol).readAsStringSync();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  setUpAll(() async {
    final yukleyici = FontLoader('Roboto')
      ..addFont(rootBundle.load('assets/fonts/NotoSans-Regular.ttf'))
      ..addFont(rootBundle.load('assets/fonts/NotoSans-Bold.ttf'));
    await yukleyici.load();
  });

  Future<void> ac(WidgetTester tester, Widget ekran, {double genislik = 360, List<LessonModel>? dersler}) async {
    tester.view.devicePixelRatio = 3;
    tester.view.physicalSize = Size(genislik * 3, 2400);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        scheduleProvider.overrideWith((ref) => _SahteDersler(dersler ?? _dersler)),
        scheduleSettingsProvider.overrideWith((ref) => _SahteAyarlar()),
      ],
      child: MaterialApp(home: ekran),
    ));
    await tester.pump();
  }

  group('Program günleri', () {
    test('KRITIK: yedi günün kısaltması birbirinden farklı', () {
      final kisa = [for (final g in haftaninGunleri) kisaGunAdi(g)];
      expect(kisa, ['Pzt', 'Sal', 'Çar', 'Per', 'Cum', 'Cmt', 'Paz']);
      expect(kisa.toSet().length, 7);
    });

    test('hafta sonu yalnız dersi varsa (ya da seçiliyse) listelenir', () {
      expect(programGunleri(_dersler), haftaninGunleri.take(5).toList());
      expect(programGunleri(_haftaSonuyla), [...haftaninGunleri.take(5), 'Cumartesi']);
      expect(programGunleri(_dersler, secili: 'Pazar'), [...haftaninGunleri.take(5), 'Pazar']);
    });
  });

  group('Haftalık Ders Akışı: gün seçici (DEG-16)', () {
    testWidgets('KRITIK: hafta sonu dersi yoksa beş gün, kısaltmalar ayrı', (tester) async {
      await ac(tester, const ScheduleScreen());
      expect(find.byKey(const ValueKey('gun_5')), findsNothing);
      expect(find.byKey(const ValueKey('gun_6')), findsNothing);
      for (final (i, k) in [(0, 'Pzt'), (4, 'Cum')]) {
        expect(find.descendant(of: find.byKey(ValueKey('gun_$i')), matching: find.text(k)), findsOneWidget);
      }
    });

    testWidgets('KRITIK: Cumartesi dersi varsa Cmt düğmesi çıkar, 320 dp\'de sığar, dersi listelenir', (tester) async {
      await ac(tester, const ScheduleScreen(), genislik: 320, dersler: _haftaSonuyla);
      final cmt = find.byKey(const ValueKey('gun_5'));
      expect(find.descendant(of: cmt, matching: find.text('Cmt')), findsOneWidget);
      expect(find.byKey(const ValueKey('gun_6')), findsNothing, reason: 'Pazar dersi yok');
      expect(tester.getRect(cmt).right, lessThanOrEqualTo(320));
      await tester.tap(cmt);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Cumartesi • 1 Ders Kayıtlı'), findsOneWidget);
      expect(find.text('DYK Türkçe'), findsWidgets);
    });

    for (final genislik in [320.0, 360.0, 412.0]) {
      testWidgets('KRITIK: ${genislik.toInt()} dp genişlikte beş gün ekrana sığar, eşit genişlikte', (tester) async {
        await ac(tester, const ScheduleScreen(), genislik: genislik);
        final kutular = [for (var i = 0; i < 5; i++) tester.getRect(find.byKey(ValueKey('gun_$i')))];
        for (final r in kutular) {
          expect(r.left, greaterThanOrEqualTo(0));
          expect(r.right, lessThanOrEqualTo(genislik), reason: 'Cuma ekrandan taşıyordu');
        }
        for (final r in kutular.skip(1)) {
          expect(r.width, moreOrLessEquals(kutular.first.width, epsilon: 0.5));
        }
        expect(find.byType(ListView).evaluate().where((e) {
          final w = e.widget as ListView;
          return w.scrollDirection == Axis.horizontal;
        }), isEmpty, reason: 'kayan liste kalktı');
      });
    }

    testWidgets('gün seçilince o günün dersi listelenir; sayı rozeti yerinde', (tester) async {
      await ac(tester, const ScheduleScreen());
      await tester.tap(find.byKey(const ValueKey('gun_4')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Cuma • 1 Ders Kayıtlı'), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('gun_4')), matching: find.text('1')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('gun_1')), matching: find.text('Sal')), findsOneWidget);
    });
  });

  group('Tablo & PDF ekranı (DEG-14)', () {
    testWidgets('KRITIK: üstteki PDF düğmesi ve Resmî MEB yok; altta paylaş ve çıktı ayrı düğmeler', (tester) async {
      await ac(tester, const ScheduleTablePreviewScreen());
      expect(find.text('PDF / Yazdır'), findsNothing);
      expect(find.text('Resmî MEB'), findsNothing);
      expect(find.byKey(const ValueKey('ders_programi_paylas')), findsOneWidget);
      expect(find.byKey(const ValueKey('ders_programi_pdf')), findsOneWidget);
      expect(find.text('Saatleri Göster'), findsOneWidget);
      expect(find.text('Öğle Arası'), findsOneWidget);
      expect(find.text('CUMARTESİ'), findsNothing);
    });

    testWidgets('hafta sonu dersi varsa tabloda o günün sütunu çıkar', (tester) async {
      await ac(tester, const ScheduleTablePreviewScreen(), dersler: _haftaSonuyla);
      expect(find.text('CUMARTESİ'), findsOneWidget);
      expect(find.text('PAZAR'), findsNothing);
      expect(find.text('DYK Türkçe'), findsOneWidget);
    });

    test('paylaş doğrudan paylaşır, çıktı önizleme açar (ikisi aynı işi yapmaz)', () {
      final kod = _kaynak('lib/features/schedule/screens/schedule_table_preview_screen.dart');
      expect(kod, contains('SchedulePdfGenerator.paylas('));
      expect(kod, contains('SchedulePdfGenerator.onizle('));
      expect(kod, isNot(contains('_printPdf')));
    });
  });

  group('Ders programı PDF (DEG-15)', () {
    test('KRITIK: belge A4 yatay; yazdırma penceresi de yatay açılır', () async {
      final b = await SchedulePdfGenerator.belgeUret(
        lessons: _dersler,
        settings: const ScheduleSettings(),
        profile: _profil,
      );
      expect(latin1.decode(b.sublist(0, 5)), '%PDF-');
      // A4 yatay: 841.89 × 595.28 punto. Sayfa sözlüğü sıkıştırılmaz.
      expect(latin1.decode(b), matches(RegExp(r'/MediaBox\s*\[\s*0\s+0\s+841\.8\d*\s+595\.2\d*')));

      final kod = _kaynak('lib/features/schedule/utils/schedule_pdf_generator.dart');
      expect(kod, contains('yazdirmaBicimi: PdfPageFormat.a4.landscape'));
      expect(kod, isNot(contains('Printing.layoutPdf(')),
          reason: 'doğrudan yazdırma penceresi dikey A4 açıyordu');
      final onizleme = _kaynak('lib/shared/screens/pdf_preview_screen.dart');
      expect(onizleme, contains('format: widget.yazdirmaBicimi'));
    });

    test('KRITIK: hafta sonu dersi PDF tablosuna girer; öğle arası satırı sütun sayısınca', () {
      const ayar = ScheduleSettings();
      final bes = SchedulePdfGenerator.tabloVerisi(_dersler, ayar);
      expect(bes.basliklar, ['Ders / Saat', 'Pazartesi', 'Salı', 'Çarşamba', 'Perşembe', 'Cuma']);

      final alti = SchedulePdfGenerator.tabloVerisi(_haftaSonuyla, ayar);
      expect(alti.basliklar.last, 'Cumartesi');
      expect(alti.satirlar.every((s) => s.length == alti.basliklar.length), isTrue);
      expect(alti.satirlar.any((s) => s.last == '8-A\nDYK Türkçe'), isTrue);
    });

    test('yürürlük satırında sabit yıl yok', () {
      final kod = _kaynak('lib/features/schedule/utils/schedule_pdf_generator.dart');
      expect(kod, isNot(contains('.../.../2026')));
    });
  });
}

class _SahteDersler extends ScheduleNotifier {
  _SahteDersler(List<LessonModel> dersler) {
    state = dersler;
  }

  @override
  Future<void> loadLessons() async {}
}

class _SahteAyarlar extends ScheduleSettingsNotifier {
  @override
  Future<void> loadSettings() async {}
}
