import 'package:flutter_test/flutter_test.dart';

import 'package:sinifcepte/features/parent_portal/presentation/widgets/sohbet_satiri.dart';

/// Yazışma satırının yardımcıları (1 Aralık 2026, WhatsApp hissi).
void main() {
  test('KRITIK: baş harfler Türkçe büyütülür (i → İ, ı → I)', () {
    expect(basHarfler('Ayşe AKBAY'), 'AA');
    expect(basHarfler('ismail ışık'), 'İI', reason: 'Dart toUpperCase "i"yi "I" yapar');
    expect(basHarfler('Elif'), 'E');
    expect(basHarfler('  '), '?');
  });

  test('veli adı yakınlık ekinden ayrılır', () {
    expect(veliAdi('Anne: Fatma YILMAZ'), 'Fatma YILMAZ');
    expect(veliAdi('Fatma YILMAZ'), 'Fatma YILMAZ');
  });

  test('liste saati: bugün saat, dün "Dün", daha eskisi tarih', () {
    final simdi = DateTime(2026, 12, 1, 20);
    expect(sohbetSaati(DateTime(2026, 12, 1, 9, 5), simdi: simdi), '09:05');
    expect(sohbetSaati(DateTime(2026, 11, 30, 23, 59), simdi: simdi), 'Dün');
    expect(sohbetSaati(DateTime(2026, 11, 28, 10), simdi: simdi), '28.11.26');
  });
}
