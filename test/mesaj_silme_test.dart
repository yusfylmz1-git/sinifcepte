import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:sinifcepte/core/theme/app_theme.dart';
import 'package:sinifcepte/features/auth_profile/data/models/teacher_profile_model.dart';
import 'package:sinifcepte/features/auth_profile/providers/teacher_profile_provider.dart';
import 'package:sinifcepte/features/parent_portal/data/gelen_kutusu.dart';
import 'package:sinifcepte/features/parent_portal/data/moderasyon.dart';
import 'package:sinifcepte/features/parent_portal/data/repositories/cloud_communication_repository.dart';
import 'package:sinifcepte/features/parent_portal/data/silinen_mesajlar.dart';
import 'package:sinifcepte/features/parent_portal/presentation/widgets/parent_teacher_chat_modal.dart';
import 'package:sinifcepte/features/parent_portal/presentation/widgets/sohbet_satiri.dart';
import 'package:sinifcepte/features/parent_portal/providers/cloud_communication_provider.dart';
import 'package:sinifcepte/features/parent_portal/providers/gelen_kutusu_provider.dart';
import 'package:sinifcepte/features/parent_portal/providers/moderasyon_provider.dart';

/// Veli mesajlarını silme (DEG-12, 27 Aralık 2026).
///
/// ## Neden bu testler var
/// Öğretmen veliden gelen mesajları silemiyordu. Kullanıcı kararı: tek
/// mesaj da sohbetin tamamı da silinebilir, ama YALNIZ bu telefondan; veli
/// kendi yazdığını görmeye devam eder (bulut değişmez).
///
/// Silme kimlikle tutulur, zamanla değil: saati geride bir velinin silmeden
/// sonra yazdığı mesaj "şu andan öncekiler" süzgecine takılıp öğretmenden
/// gizlenebilirdi. Testler bu yüzden "yeni mesaj her zaman görünür" der.
///
/// Aynı dosyada DEG-13: yazma kutusunda iç içe iki çerçeve.
const _ogretmen = 'ogr1';
const _veli = 'veli1';
const _veli2 = 'veli2';
const _cls = 'cls_ogr1_1';

DateTime _t(int saat, [int dakika = 0]) => DateTime(2026, 10, 18, saat, dakika);

CloudMessage _mesaj(String id, DateTime zaman, {bool ogretmen = false, String veli = _veli, String? govde}) =>
    CloudMessage(
      id: id,
      studentCloudId: 'stu1',
      parentUserId: veli,
      authorRole: ogretmen ? 'teacher' : 'parent',
      authorName: ogretmen ? 'Deneme Öğretmen' : 'Fatma YILMAZ',
      authorUid: ogretmen ? _ogretmen : veli,
      teacherUid: _ogretmen,
      studentName: 'Ali YILMAZ',
      body: govde ?? 'mesaj $id',
      createdAt: zaman,
    );

/// Sohbet: v1 (veli 10:00), o1 (öğretmen 10:01), v2 (veli 10:02).
final _sohbet = [
  _mesaj('v1', _t(10), govde: 'Hocam ödev ne zaman?'),
  _mesaj('o1', _t(10, 1), ogretmen: true, govde: 'Cuma günü teslim.'),
  _mesaj('v2', _t(10, 2), govde: 'Teşekkürler hocam'),
];

SohbetOzeti _ozet({String veli = _veli, String son = 'Teşekkürler hocam', DateTime? zaman}) => SohbetOzeti(
      classCloudId: _cls,
      studentCloudId: 'stu1',
      parentUserId: veli,
      studentName: 'Ali YILMAZ',
      parentName: 'Fatma YILMAZ',
      sonMesaj: son,
      sonZaman: zaman ?? _t(10, 2),
      sonYazanVeli: true,
      okunmamis: 0,
    );

final _anahtar = sohbetAnahtari(_cls, 'stu1', _veli);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    GelenKutusuDeposu.bellegiBosalt();
    SilinenMesajlar.bellegiBosalt();
  });

  group('SilinenMesajlar (cihazdaki kayıt)', () {
    test('KRITIK: silinen kimlikler diske yazılır, yeniden açılışta da gizli kalır', () async {
      expect(await SilinenMesajlar(_ogretmen).sil(['v1', 'o1']), isTrue);
      SilinenMesajlar.bellegiBosalt();
      final s = SilinenMesajlar(_ogretmen);
      await s.yukle();
      expect([for (final m in s.suz(_sohbet)) m.id], ['v2'], reason: 'sıra korunur');
    });

    test('her hesabın kaydı ayrı (aynı telefonda öğretmen ve veli hesabı)', () async {
      await SilinenMesajlar(_ogretmen).sil(['v1']);
      final veli = SilinenMesajlar(_veli);
      await veli.yukle();
      expect(veli.silindi('v1'), isFalse);
    });
  });

  group('GelenKutusuDeposu.silmeyiIsle', () {
    Future<GelenKutusuDeposu> depo(SohbetOzeti o) async {
      final d = GelenKutusuDeposu(_ogretmen);
      await d.yukle();
      d.sohbetler[o.anahtar] = o;
      return d;
    }

    test('son mesaj silinince özet bir öncekini gösterir; yazanı da doğru', () async {
      final d = await depo(_ozet());
      await d.silmeyiIsle(
        classCloudId: _cls,
        studentCloudId: 'stu1',
        silinenler: [_sohbet[2]],
        kalanlar: _sohbet.sublist(0, 2),
      );
      final o = d.sohbetler[_anahtar]!;
      expect(o.sonMesaj, 'Cuma günü teslim.');
      expect(o.sonZaman, _t(10, 1));
      expect(o.sonYazanVeli, isFalse, reason: 'listede "Siz:" diye görünür');
    });

    test('KRITIK: hiç mesaj kalmazsa sohbet listeden kalkar ve diske yazılır', () async {
      final d = await depo(_ozet());
      await d.silmeyiIsle(classCloudId: _cls, studentCloudId: 'stu1', silinenler: _sohbet, kalanlar: const []);
      expect(d.sohbetler, isEmpty);
      GelenKutusuDeposu.bellegiBosalt();
      final yeniden = GelenKutusuDeposu(_ogretmen);
      await yeniden.yukle();
      expect(yeniden.sohbetler, isEmpty);
    });

    test('ortadaki mesaj silinince özet değişmez', () async {
      final d = await depo(_ozet());
      await d.silmeyiIsle(
        classCloudId: _cls,
        studentCloudId: 'stu1',
        silinenler: [_sohbet[0]],
        kalanlar: _sohbet.sublist(1),
      );
      expect(d.sohbetler[_anahtar]!.sonMesaj, 'Teşekkürler hocam');
    });

    test('KRITIK: sohbet açıkken gelen yeni mesaj silmeyle özetten düşmez', () async {
      // Özet 10:30'daki yeni mesajı gösteriyor; açık sohbet onu bilmiyor.
      final d = await depo(_ozet(son: 'Bir sorum daha var', zaman: _t(10, 30)));
      await d.silmeyiIsle(classCloudId: _cls, studentCloudId: 'stu1', silinenler: _sohbet, kalanlar: const []);
      expect(d.sohbetler[_anahtar]!.sonMesaj, 'Bir sorum daha var');
    });
  });

  group('gelenKutusunuEsitle', () {
    test('KRITIK: silinen mesaj imleç sıfırlansa da geri gelmez; yeni mesaj gelir', () async {
      final bulut = _SahteBulut()..sunucu = [_mesaj('v1', _t(9))];
      final depo = GelenKutusuDeposu(_ogretmen);
      await depo.yukle();
      await gelenKutusunuEsitle(depo: depo, bulut: bulut, siniflar: [_cls], simdi: _t(12));
      expect(depo.sohbetler[_anahtar]!.okunmamis, 1);

      await SilinenMesajlar(_ogretmen).sil(['v1']);
      await depo.silmeyiIsle(
        classCloudId: _cls,
        studentCloudId: 'stu1',
        silinenler: [_mesaj('v1', _t(9))],
        kalanlar: const [],
      );
      // Kayıt bozulup imleç sıfırlanırsa her şey yeniden okunur.
      depo.senkron.clear();
      depo.islenen.clear();
      await gelenKutusunuEsitle(depo: depo, bulut: bulut, siniflar: [_cls], simdi: _t(12, 30));
      expect(depo.sohbetler, isEmpty);

      // Veli yeniden yazar: sohbet yalnız yeni mesajla döner. Velinin saati
      // geride olsa bile (silinenden "önce" görünen zaman) gizlenmez.
      bulut.sunucu.add(_mesaj('v3', _t(8, 50), govde: 'Hocam unuttum, ödev neydi?'));
      depo.senkron.clear();
      await gelenKutusunuEsitle(depo: depo, bulut: bulut, siniflar: [_cls], simdi: _t(13));
      final o = depo.sohbetler[_anahtar]!;
      expect(o.sonMesaj, 'Hocam unuttum, ödev neydi?');
      expect(o.okunmamis, 1);
    });
  });

  group('Sohbet ekranı', () {
    late _SahteBulut bulut;

    setUpAll(() async {
      final yukleyici = FontLoader('Roboto')
        ..addFont(rootBundle.load('assets/fonts/NotoSans-Regular.ttf'))
        ..addFont(rootBundle.load('assets/fonts/NotoSans-Bold.ttf'));
      await yukleyici.load();
    });

    Future<void> sohbetiAc(WidgetTester tester, {bool ogretmen = true}) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.5;
      addTearDown(tester.view.reset);
      bulut = _SahteBulut()..sohbet = _sohbet;
      await tester.pumpWidget(ProviderScope(
        key: UniqueKey(),
        overrides: [
          cloudCommunicationRepositoryProvider.overrideWithValue(bulut),
          moderasyonDeposuProvider.overrideWithValue(_SahteModerasyon()),
          gelenKutusuProvider.overrideWith((ref) async => GelenKutusuDurumu.bulutsuz),
        ],
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: ParentTeacherChatPanel(
              classCloudId: _cls,
              studentCloudId: 'stu1',
              studentName: 'Ali YILMAZ',
              parentUserId: _veli,
              selfName: ogretmen ? 'Deneme Öğretmen' : 'Fatma YILMAZ',
              selfUid: ogretmen ? _ogretmen : _veli,
              asTeacher: ogretmen,
              counterpartName: ogretmen ? 'Anne: Fatma YILMAZ' : 'Deneme Öğretmen',
              teacherUid: _ogretmen,
            ),
          ),
        ),
      ));
      for (var i = 0; i < 20 && find.byKey(const ValueKey('mesaj_o1')).evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.byKey(const ValueKey('mesaj_o1')), findsOneWidget);
    }

    testWidgets('KRITIK: veli mesajı basılı tutulup silinir; yeniden açılınca da yok; özet bir öncekini gösterir',
        (tester) async {
      final depo = GelenKutusuDeposu(_ogretmen);
      await depo.yukle();
      depo.sohbetler[_anahtar] = _ozet();

      await sohbetiAc(tester);
      await tester.longPress(find.byKey(const ValueKey('mesaj_v2')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('mesaj_bildir')), findsOneWidget, reason: 'karşı tarafın mesajı');
      await tester.tap(find.byKey(const ValueKey('mesaj_sil')));
      await tester.pumpAndSettle();
      expect(find.text('Mesaj silinsin mi?'), findsOneWidget);
      expect(find.textContaining('Veli görmeye devam eder'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('sil_onayla')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('mesaj_v2')), findsNothing);
      expect(find.byKey(const ValueKey('mesaj_v1')), findsOneWidget);
      expect(depo.sohbetler[_anahtar]!.sonMesaj, 'Cuma günü teslim.');

      // Bellek boşaltılır: silme diskten okunmalı.
      SilinenMesajlar.bellegiBosalt();
      await sohbetiAc(tester);
      expect(find.byKey(const ValueKey('mesaj_v2')), findsNothing);
      expect(find.byKey(const ValueKey('mesaj_v1')), findsOneWidget);
    });

    testWidgets('Vazgeç denirse hiçbir şey silinmez', (tester) async {
      await sohbetiAc(tester);
      await tester.longPress(find.byKey(const ValueKey('mesaj_v1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('mesaj_sil')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Vazgeç'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('mesaj_v1')), findsOneWidget);
      expect(SilinenMesajlar(_ogretmen).silindi('v1'), isFalse);
    });

    testWidgets('kendi mesajında Kopyala ve Sil var, Bildir yok; Kopyala panoya yazar', (tester) async {
      String? pano;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') pano = (call.arguments as Map)['text'] as String?;
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));

      await sohbetiAc(tester);
      await tester.longPress(find.byKey(const ValueKey('mesaj_o1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('mesaj_sil')), findsOneWidget);
      expect(find.byKey(const ValueKey('mesaj_bildir')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('mesaj_kopyala')));
      await tester.pumpAndSettle();
      expect(pano, 'Cuma günü teslim.');
      expect(find.text('Mesaj kopyalandı.'), findsOneWidget);
    });

    testWidgets('KRITIK: ⋮ menüsünden sohbetin tamamı silinir; özet listeden kalkar', (tester) async {
      final depo = GelenKutusuDeposu(_ogretmen);
      await depo.yukle();
      depo.sohbetler[_anahtar] = _ozet();

      await sohbetiAc(tester);
      await tester.tap(find.byKey(const ValueKey('sohbet_menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('sohbet_sil')));
      await tester.pumpAndSettle();
      expect(find.text('Sohbet silinsin mi?'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('sil_onayla')));
      await tester.pumpAndSettle();

      for (final id in ['v1', 'o1', 'v2']) {
        expect(find.byKey(ValueKey('mesaj_$id')), findsNothing);
      }
      expect(find.textContaining('Henüz mesaj yok'), findsOneWidget);
      expect(depo.sohbetler.containsKey(_anahtar), isFalse);
    });

    testWidgets('veli görünümü: veli de silebilir; silme veli hesabına yazılır', (tester) async {
      await sohbetiAc(tester, ogretmen: false);
      await tester.longPress(find.byKey(const ValueKey('mesaj_o1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('mesaj_sil')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Öğretmen görmeye devam eder'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('sil_onayla')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('mesaj_o1')), findsNothing);
      expect(SilinenMesajlar(_veli).silindi('o1'), isTrue);
      expect(SilinenMesajlar(_ogretmen).silindi('o1'), isFalse);
    });

    testWidgets('KRITIK (DEG-13): yazma kutusunda temanın çerçevesi ve gri zemini yok', (tester) async {
      await sohbetiAc(tester);
      final d = tester.widget<TextField>(find.byType(TextField)).decoration!;
      expect(d.enabledBorder, InputBorder.none, reason: 'tema enabledBorder\'ı iç çerçeve çiziyordu');
      expect(d.focusedBorder, InputBorder.none);
      expect(d.filled, isFalse, reason: 'tema gri zemini iç dikdörtgen gibi görünüyordu');
      expect(AppTheme.lightTheme.inputDecorationTheme.enabledBorder, isNot(InputBorder.none),
          reason: 'önkoşul: tema gerçekten çerçeve veriyor (yoksa test boşuna geçer)');
    });
  });

  group('Gelen kutusu satırı: sohbeti sil', () {
    Future<_SahteBulut> satiriAc(WidgetTester tester, {bool bozuk = false}) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.5;
      addTearDown(tester.view.reset);
      final bulut = _SahteBulut()
        ..bozuk = bozuk
        ..sohbet = [
          ..._sohbet,
          // Aynı öğrencinin öbür velisi: bu sohbetin parçası değil.
          _mesaj('b1', _t(10, 5), veli: _veli2, govde: 'Babası yazıyor'),
        ];
      await tester.pumpWidget(ProviderScope(
        overrides: [
          teacherProfileProvider.overrideWith((ref) => _SahteProfil()),
          cloudCommunicationRepositoryProvider.overrideWithValue(bulut),
          gelenKutusuProvider.overrideWith((ref) async => GelenKutusuDurumu.bulutsuz),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) => SohbetSatiri(
                ozet: _ozet(),
                onTap: () {},
                onLongPress: () => ogretmenSohbetiSil(context, ref, _ozet()),
              ),
            ),
          ),
        ),
      ));
      return bulut;
    }

    testWidgets('KRITIK: basılı tutup silince sohbetin mesajları gizlenir, öbür velininkiler kalır', (tester) async {
      final depo = GelenKutusuDeposu(_ogretmen);
      await depo.yukle();
      depo.sohbetler[_anahtar] = _ozet();
      depo.sohbetler[sohbetAnahtari(_cls, 'stu1', _veli2)] = _ozet(veli: _veli2, son: 'Babası yazıyor');

      await satiriAc(tester);
      await tester.longPress(find.byKey(ValueKey('gk_sohbet_$_anahtar')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Fatma YILMAZ ile yazışma yalnız bu telefondan silinir'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('sil_onayla')));
      await tester.pumpAndSettle();

      final s = SilinenMesajlar(_ogretmen);
      expect([for (final id in ['v1', 'o1', 'v2', 'b1']) if (s.silindi(id)) id], ['v1', 'o1', 'v2']);
      expect(depo.sohbetler.containsKey(_anahtar), isFalse);
      expect(depo.sohbetler.containsKey(sohbetAnahtari(_cls, 'stu1', _veli2)), isTrue);
      expect(find.text('Sohbet silindi.'), findsOneWidget);
    });

    testWidgets('bulut okunamazsa hiçbir şey silinmez ve nedeni söylenir', (tester) async {
      final depo = GelenKutusuDeposu(_ogretmen);
      await depo.yukle();
      depo.sohbetler[_anahtar] = _ozet();

      await satiriAc(tester, bozuk: true);
      await tester.longPress(find.byKey(ValueKey('gk_sohbet_$_anahtar')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('sil_onayla')));
      await tester.pumpAndSettle();

      expect(depo.sohbetler.containsKey(_anahtar), isTrue);
      expect(SilinenMesajlar(_ogretmen).silindi('v1'), isFalse);
      expect(find.textContaining('Sohbet silinemedi'), findsOneWidget);
    });
  });
}

class _SahteBulut extends CloudCommunicationRepository {
  /// Gelen kutusu sorgusunun sunucusu (sınıftaki bütün mesajlar).
  List<CloudMessage> sunucu = [];

  /// Sohbet sorgusunun döndürdüğü mesajlar (eskiden yeniye verilir).
  List<CloudMessage> sohbet = const [];
  bool bozuk = false;

  @override
  Future<List<CloudMessage>> fetchTeacherInbox({
    required String classCloudId,
    required String teacherUid,
    DateTime? since,
    int limit = 100,
  }) async =>
      [
        for (final m in sunucu)
          if (m.teacherUid == teacherUid && (since == null || m.createdAt.isAfter(since))) m,
      ]..sort((a, b) => b.createdAt.compareTo(a.createdAt));

  @override
  Future<List<CloudMessage>> fetchMessages({
    required String classCloudId,
    required String studentCloudId,
    String? teacherUid,
    DateTime? since,
    int limit = 50,
    bool hatayiBildir = false,
  }) async {
    if (bozuk) throw Exception('bağlantı yok');
    return [...sohbet]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
  }
}

class _SahteModerasyon extends ModerasyonDeposu {
  @override
  Future<EngelDurumu> engelDurumu({required String ben, required String karsi}) async => EngelDurumu.yok;
}

class _SahteProfil extends TeacherProfileNotifier {
  _SahteProfil() {
    state = const TeacherProfileModel(
      id: _ogretmen,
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
