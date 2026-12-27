import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:sinifcepte/core/utils/date_formatter.dart';
import 'package:sinifcepte/core/utils/tarih_secici.dart';
import 'package:sinifcepte/features/academic_calendar/data/models/academic_calendar_event_model.dart';

/// Tarih seçici ve sabit yıl (27 Aralık 2026).
///
/// Katılım ekranındaki seçicinin son günü `DateTime(2027, 1, 1)` idi:
/// 2 Ocak 2027'den sonra bugün aralığın dışında kalıyor, Flutter'ın
/// seçicisi hata ayıklamada assert'le düşüyor, yayında bugünü
/// seçtirmiyordu. Kayıtlı eski tarih (2024'teki sınav) aynı yoldan
/// düşürüyordu. `tarihSec` aralığı başlangıcı kapsayacak kadar genişletir.
void main() {
  group('tarihSeciciAraligi', () {
    test('aralık içindeki başlangıç: sınırlar değişmez, saat atılır', () {
      final a = tarihSeciciAraligi(
        DateTime(2026, 12, 27, 15, 40),
        DateTime(2025),
        DateTime(2027, 12, 31),
      );
      expect(a.baslangic, DateTime(2026, 12, 27));
      expect(a.ilk, DateTime(2025));
      expect(a.son, DateTime(2027, 12, 31));
    });

    test('KRITIK: son günden sonraki bugün (2 Ocak 2027, eski sabit sınır)', () {
      final a = tarihSeciciAraligi(
        DateTime(2027, 1, 2, 9),
        DateTime(2025, 1, 1),
        DateTime(2027, 1, 1),
      );
      expect(a.son, DateTime(2027, 1, 2));
      expect(a.ilk, DateTime(2025, 1, 1));
    });

    test('KRITIK: ilk günden önceki kayıtlı tarih (2024 sınavı)', () {
      final a = tarihSeciciAraligi(
        DateTime(2024, 3, 5),
        DateTime(2025),
        DateTime(2028),
      );
      expect(a.ilk, DateTime(2024, 3, 5));
      expect(a.son, DateTime(2028));
    });

    test('ters verilmiş sınırlar yer değiştirir', () {
      final a = tarihSeciciAraligi(
        DateTime(2026, 6, 1),
        DateTime(2027),
        DateTime(2026),
      );
      expect(a.ilk, DateTime(2026));
      expect(a.son, DateTime(2027));
    });
  });

  testWidgets('KRITIK: aralık dışı başlangıçla seçici açılır, gün seçilir', (tester) async {
    DateTime? secilen;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async {
            secilen = await tarihSec(
              context: context,
              initialDate: DateTime(2027, 1, 2),
              firstDate: DateTime(2025, 1, 1),
              lastDate: DateTime(2027, 1, 1),
            );
          },
          child: const Text('aç'),
        ),
      ),
    ));
    await tester.tap(find.text('aç'));
    await tester.pumpAndSettle();

    // showDatePicker doğrudan çağrılsaydı burada assert patlardı.
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(secilen, DateTime(2027, 1, 2));
  });

  group('Takvim olayının öğretim yılı', () {
    test('KRITIK: kayıtta yıl yoksa olayın tarihinden (sabit 2025-2026 vardı)', () {
      final olay = AcademicCalendarEventModel.fromMap({
        'doc_id': 'x',
        'title': 'Mart ara tatili',
        'start_date': '2027-03-08T00:00:00',
        'end_date': '2027-03-12T23:59:59',
        'category': 'holiday',
      });
      expect(olay.academicYear, '2026-2027');
      expect(olay.academicYear, AppDateFormatter.academicYearLabel(DateTime(2027, 3, 8)));
    });

    test('kayıtta yıl varsa o kullanılır', () {
      final olay = AcademicCalendarEventModel.fromMap({
        'doc_id': 'x',
        'title': 'Açılış',
        'start_date': '2026-09-14T08:00:00',
        'end_date': '2026-09-14T17:00:00',
        'academic_year': '2026-2027',
      });
      expect(olay.academicYear, '2026-2027');
    });
  });
}
