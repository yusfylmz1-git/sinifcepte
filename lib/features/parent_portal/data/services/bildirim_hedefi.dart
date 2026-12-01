import '../models/app_notification.dart';
import '../models/parent_link_model.dart';

/// Veli bildirimine dokununca açılacak yer.
enum BildirimHedefTuru {
  /// Öğretmenle sohbet.
  sohbet(-1),

  /// Çocuğun Duyurular sekmesi.
  duyurular(0),

  /// Öğretmenler sekmesi (randevular burada istenir).
  ogretmenler(1),

  /// Velinin öğretmene gönderdiği bildirimler.
  bildirimlerim(2);

  const BildirimHedefTuru(this.sekme);

  /// Çocuk ayrıntı ekranındaki sekme sırası; sohbette kullanılmaz.
  final int sekme;
}

class BildirimHedefi {
  const BildirimHedefi({
    required this.cocuk,
    required this.tur,
    this.teacherUid = '',
    this.ad = '',
  });

  final ParentLinkModel cocuk;
  final BildirimHedefTuru tur;

  /// Sohbette karşıdaki öğretmen.
  final String teacherUid;

  /// Öğretmenin adı kadroda bulunamazsa sohbet başlığında yazılan ad.
  final String ad;
}

/// Bildirimin hangi çocuğa ve hangi ekrana götüreceği (1 Aralık 2026).
///
/// Kullanıcı: "gelen bildirimlerin üzerine tıklanınca ilgili mesaja
/// gitmeli." Bildirim merkezi satırları eskiden dokunulmazdı.
///
/// Çocuk bulunamazsa (bağ bu arada kaldırıldı) `null`: hiçbir şey açılmaz.
/// Eski bildirimde çocuk kimliği yoksa ve tek çocuk varsa o çocuk alınır.
BildirimHedefi? bildirimHedefi(AppNotification n, List<ParentLinkModel> cocuklar) {
  final kimlik = n.studentCloudId ?? '';
  ParentLinkModel? cocuk;
  for (final c in cocuklar) {
    if (kimlik.isNotEmpty && c.studentCloudId == kimlik) cocuk = c;
  }
  if (cocuk == null && kimlik.isEmpty && cocuklar.length == 1) cocuk = cocuklar.first;
  if (cocuk == null) return null;

  switch (n.kind) {
    case NotificationKind.message:
      final uid = n.targetId ?? '';
      // Öğretmen kimliği olmayan eski mesaj: öğretmen listesi açılır.
      if (uid.isEmpty) return BildirimHedefi(cocuk: cocuk, tur: BildirimHedefTuru.ogretmenler);
      return BildirimHedefi(cocuk: cocuk, tur: BildirimHedefTuru.sohbet, teacherUid: uid, ad: n.title);
    case NotificationKind.announcement:
    case NotificationKind.exam:
      return BildirimHedefi(cocuk: cocuk, tur: BildirimHedefTuru.duyurular);
    case NotificationKind.appointment:
      return BildirimHedefi(cocuk: cocuk, tur: BildirimHedefTuru.ogretmenler);
    case NotificationKind.statusReport:
      return BildirimHedefi(cocuk: cocuk, tur: BildirimHedefTuru.bildirimlerim);
  }
}
