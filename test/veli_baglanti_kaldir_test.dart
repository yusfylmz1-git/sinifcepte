import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:sinifcepte/core/cloud/bulut_hatasi.dart';
import 'package:sinifcepte/core/storage/prefs_service.dart';
import 'package:sinifcepte/features/parent_portal/data/models/parent_link_model.dart';
import 'package:sinifcepte/features/parent_portal/data/repositories/cloud_token_repository.dart';
import 'package:sinifcepte/features/parent_portal/data/repositories/parent_token_repository.dart';
import 'package:sinifcepte/features/parent_portal/presentation/views/parent_profile_view.dart';
import 'package:sinifcepte/features/parent_portal/providers/parent_token_provider.dart';

/// Velinin "Bağlantıyı Kaldır"ı bulutta da kaldırır (V1, 1 Aralık 2026).
///
/// Eskiden yalnız velinin telefonunda kaldırılıyordu; bulutta bağ ve
/// duyuru erişimi duruyor, öğretmen veliyi hâlâ bağlı görüyordu
/// ("unutulma hakkı" yerine gelmiyordu). Bulut kaldıramazsa telefonda da
/// kaldırılmaz: sahte başarı yok.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const veli = 'veliAyse';
  const sinif = 'cls_t_43';

  ParentLinkModel bag(String ogrenci, String ad) => ParentLinkModel(
        id: '${veli}_stu_t_$ogrenci',
        parentUserId: veli,
        parentName: 'Ayşe AKBAY',
        studentId: 0,
        studentName: ad,
        studentNumber: 1,
        schoolId: '1',
        schoolName: 'Okul',
        classId: 0,
        className: '5-A',
        relation: 'Anne',
        linkedAt: DateTime(2026, 11, 1),
        linkedViaTokenCode: '',
        classCloudId: sinif,
        studentCloudId: 'stu_t_$ogrenci',
        teacherUid: 't',
      );

  setUpAll(() async {
    final yazi = FontLoader('Roboto')
      ..addFont(rootBundle.load('assets/fonts/NotoSans-Regular.ttf'))
      ..addFont(rootBundle.load('assets/fonts/NotoSans-Bold.ttf'));
    await yazi.load();
  });

  Future<void> bekleKadar(WidgetTester tester, bool Function() kosul) async {
    for (var i = 0; i < 150 && !kosul(); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> kaldir(WidgetTester tester, List<ParentLinkModel> cocuklar, _SahteBulut bulut, String ad) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [cloudTokenRepositoryProvider.overrideWithValue(bulut)],
      child: MaterialApp(home: Scaffold(body: ParentProfileView(children: cocuklar))),
    ));
    await tester.pump();
    await tester.tap(find.text('Bağlantıyı Kaldır'));
    // Ad arka sayfada da yazar: seçim penceresinin açılışı beklenir.
    await bekleKadar(tester, () => find.text('Hangi bağlantı kaldırılsın?').evaluate().isNotEmpty);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('$ad (5-A)'));
    await bekleKadar(tester, () => find.text('Kaldır').evaluate().isNotEmpty);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Kaldır'));
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PrefsService.resetCache();
  });

  testWidgets('KRITIK: önce bulutta kaldırılır, sonra telefonda; kardeş aynı sınıftaysa erişim kalır',
      (tester) async {
    final yusuf = bag('r1', 'Yusuf Emre');
    final abdullatif = bag('r2', 'Abdullatif');
    await tester.runAsync(() async {
      await ParentTokenRepository().cacheParentLinkLocally(yusuf);
      await ParentTokenRepository().cacheParentLinkLocally(abdullatif);
    });
    final bulut = _SahteBulut();

    await kaldir(tester, [yusuf, abdullatif], bulut, 'Yusuf Emre');
    await bekleKadar(tester, () => bulut.kaldirilan.isNotEmpty);
    await bekleKadar(tester, () => find.textContaining('bağlantısı kaldırıldı').evaluate().isNotEmpty);

    expect(bulut.kaldirilan, [yusuf.id]);
    expect(bulut.erisimKaldi, [true], reason: 'Abdullatif aynı sınıfta');
    expect(bulut.kodlar, [''], reason: 'veli kodu kapatamaz');
    expect(bulut.sebepler, [null], reason: 'veli kendisi kaldırıyor; sebep notu yazılmaz');
    final kalan = await tester.runAsync(() => ParentTokenRepository().getMyConnectedChildren(parentUid: veli));
    expect([for (final c in kalan!) c.studentName], ['Abdullatif']);
  });

  testWidgets('KRITIK: bulut kaldıramazsa telefonda da kaldırılmaz, sebep yazılır', (tester) async {
    final yusuf = bag('r1', 'Yusuf Emre');
    await tester.runAsync(() => ParentTokenRepository().cacheParentLinkLocally(yusuf));
    final bulut = _SahteBulut(hata: BulutHatasi.ulasilamadi);

    await kaldir(tester, [yusuf], bulut, 'Yusuf Emre');
    await bekleKadar(tester, () => find.textContaining('Kod: AG').evaluate().isNotEmpty);

    expect(find.textContaining('Bağlantı kaldırılamadı'), findsOneWidget);
    expect(find.textContaining('bağlantısı kaldırıldı'), findsNothing);
    final kalan = await tester.runAsync(() => ParentTokenRepository().getMyConnectedChildren(parentUid: veli));
    expect(kalan, hasLength(1), reason: 'sahte başarı yok');
  });
}

class _SahteBulut extends CloudTokenRepository {
  _SahteBulut({this.hata});

  final BulutHatasi? hata;
  final kaldirilan = <String>[];
  final erisimKaldi = <bool>[];
  final sebepler = <BagKapanisSebebi?>[];
  final kodlar = <String>[];

  @override
  Future<BulutHatasi?> bagiKaldir(BulutVeliBagi b, {required bool erisimKalsin, BagKapanisSebebi? sebep}) async {
    sebepler.add(sebep);
    if (hata != null) return hata;
    kaldirilan.add(b.bag.id);
    erisimKaldi.add(erisimKalsin);
    kodlar.add(b.codeHash);
    return null;
  }
}
