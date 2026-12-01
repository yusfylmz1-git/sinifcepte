import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:sinifcepte/features/parent_portal/data/models/app_notification.dart';
import 'package:sinifcepte/features/parent_portal/data/models/parent_link_model.dart';
import 'package:sinifcepte/features/parent_portal/data/repositories/cloud_communication_repository.dart';
import 'package:sinifcepte/features/parent_portal/data/services/bildirim_hedefi.dart';
import 'package:sinifcepte/features/parent_portal/data/services/notification_builder.dart';
import 'package:sinifcepte/features/parent_portal/presentation/screens/notification_center_screen.dart';

/// Veli bildirimine dokununca ilgili yer açılır (1 Aralık 2026).
///
/// Kullanıcı: "gelen bildirimlerin üzerine tıklanınca ilgili mesaja
/// gitmeli (velilerde de)". Bildirim merkezi satırları dokunulmazdı;
/// bildirim hangi çocuğa ait olduğunu da taşımıyordu, iki çocuklu velide
/// doğru sohbet bulunamazdı.
void main() {
  final zaman = DateTime(2026, 12, 1, 10);

  ParentLinkModel cocuk(String stu, String ad) => ParentLinkModel(
        id: 'bag_$stu',
        parentUserId: 'veli1',
        parentName: 'Ayşe AKBAY',
        studentId: 1,
        studentName: ad,
        studentNumber: 1,
        schoolId: 'okul1',
        schoolName: 'Okul',
        classId: 43,
        className: '5-A',
        linkedAt: zaman,
        linkedViaTokenCode: 'kod',
        classCloudId: 'cls_t_43',
        studentCloudId: stu,
      );

  final yusuf = cocuk('stu_t_738', 'Yusuf Emre AKBAY');
  final abdullatif = cocuk('stu_t_720', 'Abdullatif AKBAY');

  AppNotification bildirim(NotificationKind tur, {String? stu, String? hedef, String baslik = 'Selin Öğretmen'}) =>
      AppNotification(
        id: 'n_${tur.name}',
        kind: tur,
        title: baslik,
        body: 'Merhaba',
        createdAt: zaman,
        targetId: hedef,
        studentCloudId: stu,
      );

  group('bildirimHedefi', () {
    test('KRITIK: mesaj, bildirimin çocuğunda o öğretmenin sohbetini açar (aynı sınıfta iki çocuk)', () {
      final h = bildirimHedefi(
        bildirim(NotificationKind.message, stu: 'stu_t_720', hedef: 'uid_selin'),
        [yusuf, abdullatif],
      )!;
      expect(h.tur, BildirimHedefTuru.sohbet);
      expect(h.cocuk.studentName, 'Abdullatif AKBAY', reason: 'ilk çocuk değil, bildirimin çocuğu');
      expect(h.teacherUid, 'uid_selin');
      expect(h.ad, 'Selin Öğretmen');
    });

    test('öğretmen kimliği olmayan eski mesaj öğretmen listesini açar', () {
      final h = bildirimHedefi(bildirim(NotificationKind.message, stu: 'stu_t_738', hedef: ''), [yusuf])!;
      expect(h.tur, BildirimHedefTuru.ogretmenler);
    });

    test('duyuru ve sınav Duyurular, randevu Öğretmenler, bildirim Bildirimlerim sekmesi', () {
      BildirimHedefTuru tur(NotificationKind k) =>
          bildirimHedefi(bildirim(k, stu: 'stu_t_738'), [yusuf, abdullatif])!.tur;
      expect(tur(NotificationKind.announcement), BildirimHedefTuru.duyurular);
      expect(tur(NotificationKind.exam), BildirimHedefTuru.duyurular);
      expect(tur(NotificationKind.appointment), BildirimHedefTuru.ogretmenler);
      expect(tur(NotificationKind.statusReport), BildirimHedefTuru.bildirimlerim);
      expect(BildirimHedefTuru.duyurular.sekme, 0);
      expect(BildirimHedefTuru.ogretmenler.sekme, 1);
      expect(BildirimHedefTuru.bildirimlerim.sekme, 2);
    });

    test('çocuk artık bağlı değilse hiçbir şey açılmaz', () {
      expect(bildirimHedefi(bildirim(NotificationKind.message, stu: 'stu_t_999', hedef: 'u'), [yusuf]), isNull,
          reason: 'tek çocuk var diye başka çocuğun sohbeti açılmamalı');
    });

    test('çocuk kimliği olmayan bildirim: tek çocukta o çocuk, iki çocukta hiçbiri', () {
      expect(bildirimHedefi(bildirim(NotificationKind.announcement), [yusuf])!.cocuk, same(yusuf));
      expect(bildirimHedefi(bildirim(NotificationKind.announcement), [yusuf, abdullatif]), isNull);
    });
  });

  test('NotificationBuilder bildirimlere çocuk kimliğini yazar', () {
    final liste = NotificationBuilder.forParent(
      announcements: [
        CloudAnnouncement(
          id: 'a1',
          title: 'Toplantı',
          content: 'Perşembe',
          priority: 'normal',
          createdAt: zaman,
          updatedAt: zaman,
        ),
      ],
      messages: [
        CloudMessage(
          id: 'm1',
          studentCloudId: 'stu_t_720',
          parentUserId: 'veli1',
          authorRole: 'teacher',
          authorName: 'Selin Öğretmen',
          teacherUid: 'uid_selin',
          body: 'Merhaba',
          createdAt: zaman,
        ),
      ],
      appointments: const [],
      lastSeenMessages: null,
      studentCloudId: 'stu_t_720',
    );
    expect(liste, hasLength(2));
    expect(liste.every((n) => n.studentCloudId == 'stu_t_720'), isTrue);
    expect(liste.firstWhere((n) => n.kind == NotificationKind.message).targetId, 'uid_selin');
  });

  testWidgets('KRITIK: satıra dokununca bildirim merkezi kapanır ve bildirim iletilir', (tester) async {
    AppNotification? gelen;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => NotificationCenterScreen.show(
              context,
              notifications: [bildirim(NotificationKind.message, stu: 'stu_t_738', hedef: 'uid_selin')],
              onTap: (n) => gelen = n,
            ),
            child: const Text('aç'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('aç'));
    await tester.pumpAndSettle();
    expect(find.byType(NotificationCenterScreen), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('bildirim_n_message')));
    await tester.pumpAndSettle();
    expect(find.byType(NotificationCenterScreen), findsNothing, reason: 'geri tuşu Özet\'e dönsün');
    expect(gelen?.studentCloudId, 'stu_t_738');
    expect(gelen?.targetId, 'uid_selin');
  });
}
