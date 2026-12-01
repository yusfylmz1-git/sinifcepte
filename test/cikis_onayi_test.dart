import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:sinifcepte/features/parent_portal/presentation/widgets/cikis_onayi.dart';

/// Velinin çıkış onayı alttan açılan sayfa (1 Aralık 2026).
///
/// Kullanıcı: "veliden çıkış yap deyince açılan mesaj uyarısı tasarımsal
/// olarak çok kötü." Profil ve çocuksuz boş ekran aynı sayfayı kullanır.
/// Yanlışlıkla çıkış olmamalı: dışarı dokunmak ve geri tuşu vazgeçmektir.
void main() {
  // Sonuç beklenmez, yakalanır: sayfa kapanmazsa test asılı kalmasın.
  bool? sonuc;

  Future<void> ac(WidgetTester tester, {Size ekran = const Size(800, 600)}) async {
    sonuc = null;
    tester.view.physicalSize = ekran;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => cikisOnayiSor(context).then((v) => sonuc = v),
            child: const Text('çıkış'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('çıkış'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('veli_cikis_sayfasi')), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing, reason: 'eski pencere değil');
    expect(find.text('Çıkış yapılsın mı?'), findsOneWidget);
    expect(find.textContaining('silinmez'), findsOneWidget, reason: 'ne olacağı yazıyor');
  }

  testWidgets('KRITIK: "Çıkış yap" onaylar', (tester) async {
    await ac(tester);
    await tester.tap(find.byKey(const ValueKey('veli_cikis_onay')));
    await tester.pumpAndSettle();
    expect(sonuc, isTrue);
    expect(find.byKey(const ValueKey('veli_cikis_sayfasi')), findsNothing);
  });

  testWidgets('"Vazgeç" çıkmaz', (tester) async {
    await ac(tester);
    await tester.tap(find.byKey(const ValueKey('veli_cikis_vazgec')));
    await tester.pumpAndSettle();
    expect(sonuc, isFalse);
  });

  testWidgets('küçük ekranda da iki düğme görünür ve dokunulur', (tester) async {
    // 360×560: küçük telefon, klavye yok; eskiden sayfa 9/16 boyla kesilirdi.
    await ac(tester, ekran: const Size(360, 560));
    await tester.tap(find.byKey(const ValueKey('veli_cikis_vazgec')));
    await tester.pumpAndSettle();
    expect(sonuc, isFalse);
  });

  testWidgets('KRITIK: dışarı dokunmak ya da geri tuşu çıkmaz', (tester) async {
    await ac(tester);
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    expect(sonuc, isFalse);

    await ac(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(sonuc, isFalse);
  });

  test('profil ve boş ekran aynı onayı kullanır; eski AlertDialog kalmadı', () {
    for (final yol in [
      'lib/features/parent_portal/presentation/views/parent_profile_view.dart',
      'lib/features/parent_portal/presentation/screens/parent_shell_screen.dart',
    ]) {
      final kod = File(yol).readAsStringSync();
      expect(kod.contains('cikisOnayiSor(context)'), isTrue, reason: yol);
      expect(kod.contains("Text('Çıkış Yapılsın mı?')"), isFalse, reason: yol);
      expect(kod.contains("Text('Çıkış yapılsın mı?')"), isFalse, reason: yol);
    }
  });
}
