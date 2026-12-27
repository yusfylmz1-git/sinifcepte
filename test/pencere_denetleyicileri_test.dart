import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:sinifcepte/core/widgets/pencere_denetleyicileri.dart';

/// Penceredeki denetleyici ne zaman kapatılmalı?
///
/// `await showDialog` kapanma animasyonu bitmeden döner. Hemen ardından
/// `dispose` animasyon sırasında "used after being disposed" veriyordu
/// (27 Aralık 2026, geçici testle ölçüldü; hata ağacı bozduğu için kalıcı
/// takımda tutulmadı). [PencereDenetleyicileri] pencere ağaçtan kalkınca
/// kapatır.
void main() {
  late TextEditingController c;
  String? donenMetin;

  Future<void> ac(WidgetTester tester, {bool birlesik = false}) async {
    donenMetin = null;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () async {
                c = TextEditingController(text: 'eski');
                Widget pencere(BuildContext ctx) => AlertDialog(
                      content: TextField(controller: c, autofocus: true),
                      actions: [
                        TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Kaydet')),
                      ],
                    );
                await showDialog<bool>(
                  context: context,
                  builder: (ctx) =>
                      PencereDenetleyicileri(denetleyiciler: [c], child: pencere(ctx)),
                );
                donenMetin = c.text;
              },
              child: const Text('Aç'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('Aç'));
    await tester.pumpAndSettle();
    if (birlesik) {
      // Klavyede harf birleştirme sürerken (Türkçe klavye, öneri çubuğu).
      tester.testTextInput.updateEditingValue(const TextEditingValue(
        text: 'yazıyorum',
        selection: TextSelection.collapsed(offset: 9),
        composing: TextRange(start: 3, end: 9),
      ));
    } else {
      await tester.enterText(find.byType(TextField), 'yazıyorum');
    }
    await tester.pump();
    await tester.tap(find.text('Kaydet'));
    // Kapanma animasyonu kare kare: hata tam bu sırada çıkıyordu.
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pumpAndSettle();
  }

  bool kapatildi(ChangeNotifier n) {
    try {
      n.addListener(() {});
      return false;
    } on FlutterError {
      return true;
    }
  }

  testWidgets('KRİTİK: sarmalayıcı — hatasız kapanır, denetleyici kapatılır', (tester) async {
    await ac(tester);
    expect(tester.takeException(), isNull);
    expect(donenMetin, 'yazıyorum', reason: 'pencere dönünce metin okunabilmeli');
    expect(find.byType(AlertDialog), findsNothing);
    expect(kapatildi(c), isTrue, reason: 'pencere kalkınca kapatılmalı (sızıntı yok)');
  });

  testWidgets('KRİTİK: sarmalayıcı — harf birleştirme sürerken kapanış da hatasız', (tester) async {
    await ac(tester, birlesik: true);
    expect(tester.takeException(), isNull);
    expect(donenMetin, 'yazıyorum');
    expect(kapatildi(c), isTrue);
  });

  testWidgets('pencere açıkken kapatılmaz, yeniden çizim tek kez kapatır', (tester) async {
    late StateSetter yenile;
    final d = TextEditingController();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(builder: (context, setState) {
          yenile = setState;
          return PencereDenetleyicileri(denetleyiciler: [d], child: TextField(controller: d));
        }),
      ),
    ));
    yenile(() {});
    await tester.pump();
    expect(kapatildi(d), isFalse, reason: 'yeniden çizim kapatmamalı');
    await tester.pumpWidget(const SizedBox());
    expect(kapatildi(d), isTrue);
    expect(tester.takeException(), isNull, reason: 'iki kez dispose olmamalı');
  });
}
