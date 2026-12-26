import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:sinifcepte/features/parent_portal/data/models/parent_link_model.dart';
import 'package:sinifcepte/features/parent_portal/data/repositories/cloud_communication_repository.dart';
import 'package:sinifcepte/features/parent_portal/presentation/views/parent_messages_view.dart';
import 'package:sinifcepte/features/parent_portal/providers/cloud_communication_provider.dart';

/// Veli Mesajlar sekmesinde seçili çocuk, liste yenilenince güncellenir.
///
/// ## Neden bu testler var
/// Ekran seçili çocuğu ilk açılışta bir kez alıyordu. Veli aşağı çekip
/// yenileyince çocuk listesi yeni kayıtlarla gelir, ekran eskisinde
/// kalırdı. Öğrenci şube değiştirdiyse (bağ yeni sınıfa taşındı) veli
/// eski sınıfın öğretmenlerini görür, yazdığı mesaj eski sınıfın
/// kutusuna düşerdi. Çocuklardan birinin bağı kapandıysa (nakil) ekran
/// artık bağlı olmayan çocukta kalırdı.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets(
      'KRITIK: şube değişip liste yenilenince yeni sınıfın öğretmenleri gelir',
      (tester) async {
    final bulut = _KadroBulut();
    final liste = ValueNotifier([_cocuk('stu1', 'Ali', 'sinif_A')]);
    await _kur(tester, bulut, liste);

    expect(find.text('Ayşe A'), findsOneWidget);

    // Bağ yeni sınıfa taşındı; aşağı çekme listeyi yeni kayıtla getirdi.
    liste.value = [_cocuk('stu1', 'Ali', 'sinif_B')];
    await _bekle(tester);

    expect(bulut.istenen.last, 'sinif_B',
        reason: 'eski kayıt eski sınıfın kadrosunu isterdi');
    expect(find.text('Mehmet B'), findsOneWidget);
    expect(find.text('Ayşe A'), findsNothing);
  });

  testWidgets('seçili çocuğun bağı kapanınca kalan çocuğa geçilir',
      (tester) async {
    final bulut = _KadroBulut();
    final liste = ValueNotifier([
      _cocuk('stu1', 'Ali', 'sinif_A'),
      _cocuk('stu2', 'Zeynep', 'sinif_B'),
    ]);
    await _kur(tester, bulut, liste);

    await tester.tap(find.widgetWithText(ChoiceChip, 'Zeynep'));
    await _bekle(tester);
    expect(find.text('Mehmet B'), findsOneWidget);

    // Zeynep nakil oldu: bağı kapandı, listede yalnız Ali kaldı.
    liste.value = [_cocuk('stu1', 'Ali', 'sinif_A')];
    await _bekle(tester);

    expect(find.text('Zeynep'), findsNothing,
        reason: 'üst çubukta bağı kapanan çocuğun adı kalmamalı');
    expect(find.text('Ali'), findsOneWidget);
    expect(find.text('Ayşe A'), findsOneWidget);
    expect(find.text('Mehmet B'), findsNothing);
  });

  testWidgets('aynı kayıt yenilenirse seçim korunur', (tester) async {
    final bulut = _KadroBulut();
    final liste = ValueNotifier([
      _cocuk('stu1', 'Ali', 'sinif_A'),
      _cocuk('stu2', 'Zeynep', 'sinif_B'),
    ]);
    await _kur(tester, bulut, liste);

    await tester.tap(find.widgetWithText(ChoiceChip, 'Zeynep'));
    await _bekle(tester);

    // Yenileme aynı çocukları yeni nesnelerle getirdi.
    liste.value = [
      _cocuk('stu1', 'Ali', 'sinif_A'),
      _cocuk('stu2', 'Zeynep', 'sinif_B'),
    ];
    await _bekle(tester);

    expect(find.text('Mehmet B'), findsOneWidget,
        reason: 'yenileme seçimi ilk çocuğa sıfırlamamalı');
  });
}

Future<void> _kur(
  WidgetTester tester,
  _KadroBulut bulut,
  ValueNotifier<List<ParentLinkModel>> liste,
) async {
  await tester.pumpWidget(ProviderScope(
    overrides: [cloudCommunicationRepositoryProvider.overrideWithValue(bulut)],
    child: MaterialApp(
      home: Scaffold(
        body: ValueListenableBuilder<List<ParentLinkModel>>(
          valueListenable: liste,
          builder: (_, cocuklar, _) => ParentMessagesView(children: cocuklar),
        ),
      ),
    ),
  ));
  await _bekle(tester);
}

/// Kadro isteği eşzamansız biter; birkaç kare yeter (pumpAndSettle
/// yükleme göstergesinde takılabiliyor).
Future<void> _bekle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

ParentLinkModel _cocuk(String stu, String ad, String sinif) => ParentLinkModel(
      id: 'bag_$stu',
      parentUserId: 'veli1',
      parentName: 'Fatma YILMAZ',
      studentId: stu.hashCode,
      studentName: ad,
      studentNumber: 1,
      schoolId: 'okul1',
      schoolName: 'Deneme Okulu',
      classId: sinif.hashCode,
      className: sinif,
      linkedAt: DateTime(2026, 12, 1),
      linkedViaTokenCode: 'KOD',
      classCloudId: sinif,
      studentCloudId: stu,
    );

/// Her sınıfa ayrı öğretmen döner; hangi sınıfın istendiğini kaydeder.
class _KadroBulut extends CloudCommunicationRepository {
  final istenen = <String>[];

  @override
  Future<List<CloudStaffMember>> fetchStaff(String classCloudId) async {
    istenen.add(classCloudId);
    return [
      CloudStaffMember(
        teacherUid: 'ogr_$classCloudId',
        teacherName: classCloudId == 'sinif_A' ? 'Ayşe A' : 'Mehmet B',
        branch: '',
        isHomeroom: true,
      ),
    ];
  }
}
