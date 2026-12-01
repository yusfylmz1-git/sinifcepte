import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:sinifcepte/core/storage/prefs_keys.dart';
import 'package:sinifcepte/core/storage/prefs_service.dart';
import 'package:sinifcepte/features/auth/screens/acilis_kapisi.dart';
import 'package:sinifcepte/features/auth/screens/welcome_screen.dart';
import 'package:sinifcepte/features/auth_profile/providers/user_role_provider.dart';
import 'package:sinifcepte/features/parent_portal/data/services/parent_auth_service.dart';
import 'package:sinifcepte/features/parent_portal/presentation/screens/parent_shell_screen.dart';
import 'package:sinifcepte/features/parent_portal/presentation/screens/parent_student_connect_screen.dart';

/// Giriş ekranı yalnız hiç giriş yapılmamışsa ya da çıkış yapılmışsa
/// görünür (23 Kasım 2026, kullanıcı: "bir kez giriş yaptıysa çıkış
/// yapmadığı sürece giriş ekranını görmemeli; veli için de; internet
/// olsa da olmasa da").
///
/// Testlerde Firebase başlatılmaz: kararın internete ve bulut oturumuna
/// bağlı olmadığı da böylece sınanmış olur.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> kur(Map<String, Object> tercihler) async {
    SharedPreferences.setMockInitialValues(tercihler);
    PrefsService.resetCache();
  }

  Widget uygulama(Widget ana) => ProviderScope(child: MaterialApp(home: ana));

  final kapi = AcilisKapisi(
    ogretmenEkrani: _yer('OGRETMEN'),
    veliEkrani: _yer('VELI'),
    girisEkrani: _yer('GIRIS'),
  );

  group('Açılış kapısı', () {
    testWidgets('öğretmen: giriş ekranı bir an bile görünmez', (tester) async {
      await kur({PrefsKeys.activeUserRole: 'teacher'});
      await tester.pumpWidget(uygulama(kapi));
      // İlk karede (rol okunurken) giriş ekranı YOK.
      expect(find.text('GIRIS'), findsNothing);
      await tester.pumpAndSettle();
      expect(find.text('OGRETMEN'), findsOneWidget);
      expect(find.text('GIRIS'), findsNothing);
    });

    testWidgets('veli: doğrudan veli ekranı', (tester) async {
      await kur({PrefsKeys.activeUserRole: 'parent'});
      await tester.pumpWidget(uygulama(kapi));
      expect(find.text('GIRIS'), findsNothing);
      await tester.pumpAndSettle();
      expect(find.text('VELI'), findsOneWidget);
    });

    testWidgets('hiç giriş yapılmamış: giriş ekranı', (tester) async {
      await kur({});
      await tester.pumpWidget(uygulama(kapi));
      await tester.pumpAndSettle();
      expect(find.text('GIRIS'), findsOneWidget);
    });

    testWidgets('çıkıştan sonra (rol silinmiş): giriş ekranı', (tester) async {
      await kur({PrefsKeys.activeUserRole: 'teacher'});
      final n = UserRoleNotifier();
      await n.loadRole();
      await n.resetRole();
      await tester.pumpWidget(uygulama(kapi));
      await tester.pumpAndSettle();
      expect(find.text('GIRIS'), findsOneWidget);
    });
  });

  group('Son veli kimliği', () {
    test('girişte saklanan kimlik okunur, çıkışta silinir', () async {
      await kur({PrefsKeys.sonVeliUid: 'veliUid123'});
      expect(await ParentAuthService.sonVeliUid(), 'veliUid123');
      await ParentAuthService().signOut();
      expect(await ParentAuthService.sonVeliUid(), isNull);
    });
  });

  group('Veli ekranında geri tuşu giriş ekranına atmaz', () {
    // Telefonun geri tuşu.
    Future<void> geri(WidgetTester tester) async {
      final dynamic app = tester.state(find.byType(WidgetsApp));
      await app.didPopRoute();
      await tester.pumpAndSettle();
    }

    testWidgets('çocuksuz veli ekranı: geri → çıkış uyarısı, ikinci geri → uygulama kapanır',
        (tester) async {
      await kur({
        PrefsKeys.activeUserRole: 'parent',
        'parent_onboarding_seen_v1': true,
      });
      final kapanislar = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'SystemNavigator.pop') kapanislar.add(call.method);
          return null;
        },
      );
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null));

      await tester.pumpWidget(uygulama(const ParentShellScreen()));
      await tester.pumpAndSettle();
      expect(find.text('Referans Kodu Gir'), findsOneWidget);
      expect(find.byKey(const ValueKey('veli_bos_cikis')), findsOneWidget,
          reason: 'çocuksuz velinin çıkış yolu olmalı');

      await geri(tester);
      expect(find.byType(WelcomeScreen), findsNothing);
      expect(find.text('Çıkmak için tekrar geri tuşuna basın'), findsOneWidget);
      expect(kapanislar, isEmpty);

      await geri(tester);
      expect(find.byType(WelcomeScreen), findsNothing);
      // Eskiden `maybePop` vardı: ikinci geri tuşu uygulamayı kapatmıyordu.
      expect(kapanislar, ['SystemNavigator.pop']);
    });

    testWidgets('kod girme ekranında geri → veli ana ekranı, rol silinmez',
        (tester) async {
      await kur({PrefsKeys.activeUserRole: 'parent'});
      await tester.pumpWidget(uygulama(Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => const ParentStudentConnectScreen(),
              )),
              child: const Text('ANA'),
            ),
          ),
        ),
      )));
      await tester.tap(find.text('ANA'));
      await tester.pumpAndSettle();
      expect(find.byType(ParentStudentConnectScreen), findsOneWidget);

      // Üstteki geri düğmesi.
      await tester.tap(find.byIcon(Icons.arrow_back_ios_new_rounded));
      await tester.pumpAndSettle();
      expect(find.text('ANA'), findsOneWidget);
      expect(find.byType(WelcomeScreen), findsNothing);

      final prefs = await PrefsService.instance();
      expect(prefs?.getString(PrefsKeys.activeUserRole), 'parent',
          reason: 'geri düğmesi veliyi fark ettirmeden çıkış yaptırıyordu');

      // Telefonun geri tuşu da aynı.
      await tester.tap(find.text('ANA'));
      await tester.pumpAndSettle();
      await geri(tester);
      expect(find.text('ANA'), findsOneWidget);
    });
  });
}

/// Hedef ekranların yerine düz yazı: kapının kararını görmek yeter.
WidgetBuilder _yer(String ad) => (_) => Scaffold(body: Text(ad));
