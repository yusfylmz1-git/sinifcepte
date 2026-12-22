import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import '../../../../core/cloud/bulut_hatasi.dart';
import '../../../../core/cloud/firestore_client.dart';

/// Bulut duyurusu.
///
/// Görsel yardımcıları (`priorityIcon`, `priorityColor`) yerel
/// `ClassAnnouncementModel` ile aynı sözleşmeyi izler; böylece arayüz
/// kodu iki model arasında geçişte değişmek zorunda kalmaz.
class CloudAnnouncement {
  final String id;
  final String title;
  final String content;
  final String priority; // 'normal' | 'urgent' | 'event'
  final String authorName;

  /// Duyuruyu yazan öğretmen (kadrodaki öğretmen de yazabilir). Veli
  /// duyuruyu bildirince kural bu kimliği doğrular.
  final String authorUid;
  final DateTime createdAt;
  final DateTime updatedAt;
  final int readCount;

  /// Bu velinin duyuruyu okuyup okumadığı.
  ///
  /// Okundu bilgisi artık duyuru dokümanında değil, ayrı bir alt
  /// koleksiyonda tutulur (maliyet kararı #1); bu alan o kayıttan
  /// doldurulur.
  final bool readByMe;

  /// Duyurunun işaret ettiği tarih (sınav günü, etkinlik tarihi).
  ///
  /// Sınav takvimi için ayrı bir koleksiyon açılmadı: öğretmen sınavı
  /// duyuru olarak yayımlar, yalnızca görünümü farklıdır. Böylece ek
  /// yazma/okuma maliyeti doğmaz. Tarihi olmayan duyurularda null.
  final DateTime? eventAt;

  const CloudAnnouncement({
    required this.id,
    required this.title,
    required this.content,
    this.priority = 'normal',
    this.authorName = '',
    this.authorUid = '',
    required this.createdAt,
    required this.updatedAt,
    this.readCount = 0,
    this.readByMe = false,
    this.eventAt,
  });

  /// Buluttaki belgeden okur.
  ///
  /// `eventAt` 18 Ekim 2026'ya kadar hiç okunmuyordu: öğretmen sınav
  /// tarihini yazıyor, veli tarafı atlıyordu. Velinin takvimi yalnız
  /// tarihli duyuruları gösterdiği için sınavlar takvime hiç düşmüyordu.
  factory CloudAnnouncement.fromMap(String id, Map<String, dynamic> data) {
    return CloudAnnouncement(
      id: id,
      title: data['title'] as String? ?? '',
      content: data['content'] as String? ?? '',
      priority: data['priority'] as String? ?? 'normal',
      authorName: data['authorName'] as String? ?? '',
      authorUid: data['authorUid'] as String? ?? '',
      createdAt: DateTime.tryParse(data['createdAt'] as String? ?? '') ?? DateTime.now(),
      updatedAt: DateTime.tryParse(data['updatedAt'] as String? ?? '') ?? DateTime.now(),
      eventAt: DateTime.tryParse(data['eventAt'] as String? ?? ''),
    );
  }

  bool get isUrgent => priority == 'urgent';
  bool get isEvent => priority == 'event';

  /// Sınav duyurusu mu?
  bool get isExam => priority == 'exam';

  /// Takvimde yer alır mı? (tarihi olan her duyuru)
  bool get hasDate => eventAt != null;

  /// Tarihi henüz gelmemiş mi?
  bool get isUpcoming {
    final at = eventAt;
    if (at == null) return false;
    return at.isAfter(DateTime.now());
  }

  /// Sınava/etkinliğe kalan gün (geçmişse negatif, tarihsizse null).
  int? get daysUntil {
    final at = eventAt;
    if (at == null) return null;
    final now = DateTime.now();
    final target = DateTime(at.year, at.month, at.day);
    final today = DateTime(now.year, now.month, now.day);
    return target.difference(today).inDays;
  }

  CloudAnnouncement copyWith({bool? readByMe, int? readCount}) {
    return CloudAnnouncement(
      id: id,
      title: title,
      content: content,
      priority: priority,
      authorName: authorName,
      authorUid: authorUid,
      createdAt: createdAt,
      updatedAt: updatedAt,
      readCount: readCount ?? this.readCount,
      readByMe: readByMe ?? this.readByMe,
      eventAt: eventAt,
    );
  }

  IconData get priorityIcon {
    switch (priority) {
      case 'urgent':
        return Icons.notification_important_rounded;
      case 'exam':
        return Icons.assignment_rounded;
      case 'event':
        return Icons.event_available_rounded;
      case 'normal':
      default:
        return Icons.campaign_rounded;
    }
  }

  Color get priorityColor {
    switch (priority) {
      case 'urgent':
        return const Color(0xFFEF4444);
      case 'exam':
        return const Color(0xFF0EA5E9);
      case 'event':
        return const Color(0xFF8B5CF6);
      case 'normal':
      default:
        return const Color(0xFFF59E0B);
    }
  }
}

/// Bulut mesajı.
class CloudMessage {
  final String id;
  final String studentCloudId;
  final String parentUserId;
  final String authorRole; // 'teacher' | 'parent'
  final String authorName;
  final String authorUid;
  final String body;
  final DateTime createdAt;

  /// Yazismanin karsi tarafindaki ogretmen.
  ///
  /// Bu alan yoktu: mesajlar yalnizca `studentCloudId` ile filtrelendigi
  /// icin velinin TUM ogretmenlerle yazismasi tek sohbette birikiyordu.
  /// Veli matematik ogretmenine yazdigini beden egitimi ogretmeni de
  /// goruyordu. Sohbetler bu alanla ayrisir.
  final String teacherUid;

  /// Öğrencinin adı (18 Ekim 2026'dan sonra yazılan mesajlarda).
  ///
  /// Kadrodaki branş öğretmeni velinin bağ kaydını okuyamaz; gelen
  /// kutusunda kimin velisiyle yazıştığını bu alandan görür. Eski
  /// mesajlarda boştur.
  final String studentName;

  const CloudMessage({
    required this.id,
    required this.studentCloudId,
    required this.parentUserId,
    required this.authorRole,
    required this.authorName,
    this.authorUid = '',
    this.teacherUid = '',
    this.studentName = '',
    required this.body,
    required this.createdAt,
  });

  bool get isFromTeacher => authorRole == 'teacher';
}

/// Veli durum bildirimi (erken çıkış, geç kalma, özel not).
///
/// Sağlık verisi toplanmaz: "İlaç Kullanımı" türü KVKK'daki özel nitelikli
/// veri yükü nedeniyle kaldırıldı (Karar: 18 Ağustos 2026).
///
/// Veli oluşturur, öğretmen görür ve onaylar. Öğrencinin sağlık/durum
/// bilgisi taşıdığı için yalnızca ilgili sınıfın öğretmenleri ve bildirimi
/// gönderen veli erişebilir — kural motoru bunu zorunlu kılar.
class CloudStatusReport {
  final String id;
  final String studentCloudId;
  final String studentName;
  final String parentUserId;
  final String parentName;
  final String relation;

  /// 'early_leave' | 'late' | 'note'
  final String type;
  final String title;
  final String details;
  final String? timeInfo;
  final DateTime createdAt;

  /// 'pending' | 'acknowledged' | 'completed'
  final String status;
  final DateTime? acknowledgedAt;
  final String? teacherNote;

  const CloudStatusReport({
    required this.id,
    required this.studentCloudId,
    required this.studentName,
    required this.parentUserId,
    required this.parentName,
    this.relation = 'Anne',
    required this.type,
    required this.title,
    required this.details,
    this.timeInfo,
    required this.createdAt,
    this.status = 'pending',
    this.acknowledgedAt,
    this.teacherNote,
  });

  bool get isAcknowledged => status == 'acknowledged' || status == 'completed';
  bool get isLate => type == 'late';
  bool get isEarlyLeave => type == 'early_leave';

  IconData get typeIcon {
    switch (type) {
      case 'late':
        return Icons.schedule_rounded;
      case 'early_leave':
        return Icons.directions_walk_rounded;
      case 'note':
      default:
        return Icons.sticky_note_2_rounded;
    }
  }

  Color get typeColor {
    switch (type) {
      case 'late':
        return const Color(0xFF10B981);
      case 'early_leave':
        return const Color(0xFFF59E0B);
      case 'note':
      default:
        return const Color(0xFF3B82F6);
    }
  }
}

/// Veli–öğretmen görüşme randevusu.
class CloudAppointment {
  final String id;
  final String studentCloudId;
  final String studentName;
  final String parentUserId;
  final String parentName;
  final String relation;
  final String teacherName;
  final String branch;
  final DateTime appointmentDate;
  final String timeSlot;
  final String topic;

  /// 'pending' | 'confirmed' | 'rejected' | 'completed' | 'cancelled'
  final String status;
  final DateTime createdAt;
  final String? responseNote;

  /// Randevu istenen öğretmen (18 Ekim 2026'dan sonraki taleplerde).
  ///
  /// Kadrodaki öğretmen sınıfın bütün randevularını okuyabilir; gelen
  /// kutusunda yalnız kendine istenenleri göstermek için. Eski taleplerde
  /// boştur, o zaman öğretmen adına bakılır.
  final String teacherUid;

  const CloudAppointment({
    required this.id,
    required this.studentCloudId,
    required this.studentName,
    required this.parentUserId,
    required this.parentName,
    this.relation = 'Anne',
    required this.teacherName,
    this.branch = '',
    required this.appointmentDate,
    required this.timeSlot,
    required this.topic,
    this.status = 'pending',
    required this.createdAt,
    this.responseNote,
    this.teacherUid = '',
  });

  bool get isPending => status == 'pending';
  bool get isConfirmed => status == 'confirmed';
  bool get isRejected => status == 'rejected';

  Color get statusColor {
    switch (status) {
      case 'confirmed':
        return const Color(0xFF10B981);
      case 'rejected':
      case 'cancelled':
        return const Color(0xFFEF4444);
      case 'completed':
        return const Color(0xFF6366F1);
      case 'pending':
      default:
        return const Color(0xFFF59E0B);
    }
  }

  /// Kullanıcıya gösterilecek Türkçe durum metni.
  ///
  /// Ad, yerel `ParentAppointmentModel` ile aynı tutulur: arayüz kodu iki
  /// model arasında geçerken değişmek zorunda kalmasın.
  String get statusTitleTr {
    switch (status) {
      case 'confirmed':
        return 'Onaylandı';
      case 'rejected':
        return 'Reddedildi';
      case 'cancelled':
        return 'İptal edildi';
      case 'completed':
        return 'Tamamlandı';
      case 'pending':
      default:
        return 'Onay bekliyor';
    }
  }
}

/// Sınıfın ders öğretmeni kadrosundan bir üye.
///
/// Mesajlaşma yetkisi **Firebase UID**'ye bağlıdır, isme değil. Sınıf
/// öğretmeni branş öğretmeninin UID'sini bilemeyeceği için kayıt iki
/// aşamada tamamlanır:
///
/// 1. **Beklemede** ([isPending]): satır yalnızca ad/branş içerir,
///    doküman kimliği geçici `pending_{kod}` biçimindedir. Veli öğretmeni
///    listede görür ama mesajlaşma açılmaz.
/// 2. **Etkin**: branş öğretmeni [joinCode] ile katılır, kayıt kendi
///    UID'siyle yeniden yazılır ve mesajlaşma açılır.
/// Öğretmenin kadrosunda olduğu (başka öğretmenin) sınıfı.
class KadroSinifi {
  final String classCloudId;
  final String className;
  final String homeroomTeacherName;
  final String branch;

  /// Odanın okulu (tayinde yalnız eski okulun kadrolarından çıkılır).
  final String schoolId;

  const KadroSinifi({
    required this.classCloudId,
    required this.className,
    required this.homeroomTeacherName,
    required this.branch,
    this.schoolId = '',
  });
}

class CloudStaffMember {
  /// Öğretmenin Firebase UID'si.
  final String teacherUid;
  final String teacherName;
  final String branch;
  final bool isHomeroom;
  final String meetingDay;
  final String meetingTime;

  const CloudStaffMember({
    required this.teacherUid,
    required this.teacherName,
    required this.branch,
    this.isHomeroom = false,
    this.meetingDay = '',
    this.meetingTime = '',
  });

  /// Veliye gösterilecek etiket: "Selin Demir — Fizik"
  String get displayTitle =>
      branch.isEmpty ? teacherName : '$teacherName — $branch';
}

/// Faz 3 — iletişim katmanının bulut erişimi.
///
/// ## Maliyet mimarisi
/// Bu sınıf, planın en pahalı üç kalemini adresler:
///
/// **#2 Delta sorgu.** Veli her açılışta tüm duyuruları indirmez; yalnızca
/// son senkrondan sonra değişenleri çeker. Sınıfta günde ortalama 0,2
/// duyuru yayımlandığı için açılışların büyük çoğunluğu **sıfır doküman**
/// okur — boş sorgu neredeyse bedavadır.
///
/// **#1 Okundu bilgisi alt dokümanda.** Duyuru dokümanındaki `readBy[]`
/// dizisi yerine `announcements/{id}/reads/{parentUid}`. Eski tasarımda 30
/// veli aynı dokümanı okuyup diziye kendini ekleyip geri yazıyordu; artık
/// her veli yalnızca kendi küçük dokümanını yazar ve çakışma olmaz.
/// Öğretmen sayıyı [countReads] ile toplama sorgusundan alır — bu, doküman
/// başına değil sorgu başına ücretlendirilir.
///
/// **#4 Dinleyici yok.** Tüm okumalar tek seferliktir; anlık bildirim
/// gerekiyorsa FCM push kullanılır.
class CloudCommunicationRepository {
  CloudCommunicationRepository({FirestoreClient? client})
      : _client = client ?? FirestoreClient.instance;

  final FirestoreClient _client;

  /// Sorgu zaman aşımı.
  ///
  /// Firestore sorgularının varsayılan zaman aşımı yoktur; ağ yanıt
  /// vermezse arayüz süresiz bekler ve Android ANR raporlar. Offline-first
  /// ilkesi gereği hızlıca vazgeçip boş liste dönmek doğru davranıştır.
  static const Duration _queryTimeout = Duration(seconds: 8);

  static const String _classRooms = 'class_rooms';

  /// Duyuruları getirir.
  ///
  /// [since] verilirse yalnızca o andan sonra güncellenenler çekilir
  /// (maliyet kararı #2). [limit] son N duyuruyla sınırlar — veli arayüzü
  /// geçmişin tamamını göstermez.
  Future<List<CloudAnnouncement>> fetchAnnouncements({
    required String classCloudId,
    required String parentUid,
    DateTime? since,
    int limit = 20,
  }) async {
    await _client.ensureConfigured();
    final db = _client.db;
    if (db == null) return const [];

    try {
      Query<Map<String, dynamic>> query = db
          .collection(_classRooms)
          .doc(classCloudId)
          .collection('announcements');

      if (since != null) {
        query = query.where(
          'updatedAt',
          isGreaterThan: since.toIso8601String(),
        );
      }

      final snap =
          await query.orderBy('updatedAt', descending: true).limit(limit).get().timeout(_queryTimeout);

      await _client.recordQueryReads(snap.docs.length);

      return snap.docs.map((d) => CloudAnnouncement.fromMap(d.id, d.data())).toList();
    } catch (e, stackTrace) {
      debugPrint('fetchAnnouncements hatası: $e\n$stackTrace');
      return const [];
    }
  }

  /// Sınıf odasının bulutta var olduğundan emin olur.
  ///
  /// Duyuru ve mesajlar sınıf odasının alt koleksiyonlarıdır; ayrıca veli
  /// erişim kuralları bu dokümanın varlığına dayanır. Kod üretimi sırasında
  /// zaten yazılır, ancak öğretmen kod üretmeden duyuru yayımlayabileceği
  /// için burada da güvenceye alınır.
  ///
  /// Yalnızca sınıfın kimliği, adı ve öğretmeni yazılır — öğrenci listesi
  /// buluta çıkmaz.
  Future<bool> ensureClassRoom({
    required String classCloudId,
    required String className,
    required String teacherUid,
    required String teacherName,
    String schoolId = '',
    String schoolName = '',
    String meetingDay = '',
    String meetingTime = '',
  }) {
    // Sınıf öğretmeni kendi kadrosuna da yazılır.
    //
    // Önceden yazılmıyordu: `isHomeroom` hiçbir yerde true olmadığı için
    // sınıf öğretmeni kadroda hiç görünmüyordu. Veli onunla yazışmak
    // istediğinde "öğretmen bağlı değil" uyarısı alıyordu — oysa sınıfın
    // sahibi zaten oydu.
    //
    // Tek batch: oda var olup kadro satırı olmazsa hata yine sürerdi.
    return _client.commitBatch(<String, Map<String, dynamic>?>{
      '$_classRooms/$classCloudId': {
        'classCloudId': classCloudId,
        'className': className,
        'teacherUid': teacherUid,
        'teacherName': teacherName,
        'schoolId': schoolId,
        'schoolName': schoolName,
        'updatedAt': DateTime.now().toIso8601String(),
      },
      '$_classRooms/$classCloudId/staff/$teacherUid': {
        'teacherUid': teacherUid,
        'teacherName': teacherName,
        'branch': 'Sınıf Öğretmeni',
        'isHomeroom': true,
        'meetingDay': meetingDay,
        'meetingTime': meetingTime,
        'updatedAt': DateTime.now().toIso8601String(),
      },
    });
  }

  /// Öğretmen duyuru yayımlar.
  ///
  /// `updatedAt` alanı delta sorgunun dayanağıdır; her yazımda tazelenir.
  Future<bool> publishAnnouncement({
    required String classCloudId,
    required String announcementId,
    required String title,
    required String content,
    required String authorName,
    required String authorUid,
    String priority = 'normal',
    DateTime? eventAt,
  }) async {
    final now = DateTime.now().toIso8601String();
    return _client.setDoc(
      '$_classRooms/$classCloudId/announcements/$announcementId',
      {
        'title': title,
        'content': content,
        'priority': priority,
        'authorName': authorName,
        'authorUid': authorUid,
        'createdAt': now,
        'updatedAt': now,
        // Sınav/etkinlik tarihi; tarihsiz duyurularda yazılmaz.
        if (eventAt != null) 'eventAt': eventAt.toIso8601String(),
      },
    );
  }

  /// Öğretmen duyuruyu siler.
  ///
  /// Okundu alt koleksiyonu Firestore'da otomatik silinmez, ancak duyuru
  /// dokümanı olmadan erişilemez ve sorgulara girmez. Boyutu küçük olduğu
  /// için ayrıca temizlenmesi maliyeti hak etmiyor.
  Future<bool> deleteAnnouncement({
    required String classCloudId,
    required String announcementId,
  }) {
    return _client
        .deleteDoc('$_classRooms/$classCloudId/announcements/$announcementId');
  }

  /// Veli duyuruyu okuduğunu işaretler (maliyet kararı #1).
  ///
  /// Yalnızca kendi küçük dokümanını yazar; duyuru dokümanına dokunmaz.
  Future<bool> markAnnouncementRead({
    required String classCloudId,
    required String announcementId,
    required String parentUid,
  }) {
    return _client.setDoc(
      '$_classRooms/$classCloudId/announcements/$announcementId/reads/$parentUid',
      {'readAt': DateTime.now().toIso8601String()},
    );
  }

  /// Bu velinin duyuruyu okuyup okumadığı (tek doküman okuması).
  Future<bool> hasRead({
    required String classCloudId,
    required String announcementId,
    required String parentUid,
  }) async {
    final data = await _client.getDoc(
      '$_classRooms/$classCloudId/announcements/$announcementId/reads/$parentUid',
    );
    return data != null;
  }

  /// Duyuruyu kaç velinin okuduğu.
  ///
  /// `count()` toplama sorgusu kullanır: 1000 dokümana kadar tek okuma
  /// olarak ücretlendirilir. Dokümanları tek tek çekmekten çok daha ucuzdur.
  Future<int> countReads({
    required String classCloudId,
    required String announcementId,
  }) async {
    await _client.ensureConfigured();
    final db = _client.db;
    if (db == null) return 0;

    try {
      final agg = await db
          .collection(_classRooms)
          .doc(classCloudId)
          .collection('announcements')
          .doc(announcementId)
          .collection('reads')
          .count()
          .get().timeout(_queryTimeout);
      // Toplama sorgusu 1000 dokümana kadar tek okuma ücretlendirilir.
      await _client.recordQueryReads(1);
      return agg.count ?? 0;
    } catch (e, stackTrace) {
      debugPrint('countReads hatası: $e\n$stackTrace');
      return 0;
    }
  }

  /// Mesajları getirir (delta destekli).
  ///
  /// Veli yalnızca kendi çocuğuna ait mesajları görür; kural motoru bunu
  /// `parentHasStudent` ile zorunlu kılar, sorgu da aynı filtreyi uygular.
  /// Bir ogrenci-ogretmen ikilisinin yazismasini getirir.
  ///
  /// [teacherUid] verilmezse ogrencinin tum yazismalari doner (ogretmen
  /// tarafinda toplu gorunum icin). Veli sohbetinde MUTLAKA verilmelidir:
  /// aksi halde velinin diger ogretmenlerle yazismasi da ekrana gelir.
  Future<List<CloudMessage>> fetchMessages({
    required String classCloudId,
    required String studentCloudId,
    String? teacherUid,
    DateTime? since,
    int limit = 50,
    // true ise hata boş liste yerine [BulutIstisnasi] olarak fırlar.
    // Sohbet ekranı bunu kullanır: okunamayan sohbet "Henüz mesaj yok"
    // diye görünüyordu (23 Kasım 2026, kural reddettiğinde).
    bool hatayiBildir = false,
  }) async {
    await _client.ensureConfigured();
    final db = _client.db;
    if (db == null) {
      if (hatayiBildir) throw const BulutIstisnasi(BulutHatasi.hazirDegil);
      return const [];
    }

    try {
      Query<Map<String, dynamic>> query = db
          .collection(_classRooms)
          .doc(classCloudId)
          .collection('messages')
          .where('studentCloudId', isEqualTo: studentCloudId);

      // Sunucu tarafinda filtrelenir: ek okuma maliyeti yoktur, aksine
      // her sohbette daha az dokuman cekilir.
      if (teacherUid != null && teacherUid.isNotEmpty) {
        query = query.where('teacherUid', isEqualTo: teacherUid);
      }

      if (since != null) {
        query = query.where('createdAt', isGreaterThan: since.toIso8601String());
      }

      final snap =
          await query.orderBy('createdAt', descending: true).limit(limit).get().timeout(_queryTimeout);

      await _client.recordQueryReads(snap.docs.length);

      return snap.docs.map((d) {
        final data = d.data();
        return CloudMessage(
          id: d.id,
          studentCloudId: data['studentCloudId'] as String? ?? '',
          parentUserId: data['parentUserId'] as String? ?? '',
          authorRole: data['authorRole'] as String? ?? 'teacher',
          authorName: data['authorName'] as String? ?? '',
          authorUid: data['authorUid'] as String? ?? '',
          teacherUid: data['teacherUid'] as String? ?? '',
          studentName: data['studentName'] as String? ?? '',
          body: data['body'] as String? ?? '',
          createdAt:
              DateTime.tryParse(data['createdAt'] as String? ?? '') ??
                  DateTime.now(),
        );
      }).toList();
    } catch (e, stackTrace) {
      debugPrint('fetchMessages hatası: $e\n$stackTrace');
      if (hatayiBildir) throw BulutIstisnasi(BulutHatasi.siniflandir(e));
      return const [];
    }
  }

  /// Gelen kutusu: bu sınıfta öğretmene yazılmış (ve onun yazdığı)
  /// mesajlar, [since] sonrası yeniler önce.
  ///
  /// Delta uygulanır (maliyet kararı #2): [since] verilirse yalnız ondan
  /// sonraki mesajlar okunur; yeni mesaj yoksa sıfır doküman. Kural,
  /// kadrodaki öğretmene yalnız `teacherUid == kendisi` sorgusunu açar.
  /// İndeks: messages (teacherUid ASC, createdAt DESC).
  Future<List<CloudMessage>> fetchTeacherInbox({
    required String classCloudId,
    required String teacherUid,
    DateTime? since,
    int limit = 100,
  }) async {
    await _client.ensureConfigured();
    final db = _client.db;
    if (db == null) return const [];

    try {
      Query<Map<String, dynamic>> query = db
          .collection(_classRooms)
          .doc(classCloudId)
          .collection('messages')
          .where('teacherUid', isEqualTo: teacherUid);
      if (since != null) {
        query = query.where('createdAt', isGreaterThan: since.toIso8601String());
      }
      final snap = await query
          .orderBy('createdAt', descending: true)
          .limit(limit)
          .get()
          .timeout(_queryTimeout);

      await _client.recordQueryReads(snap.docs.length);

      return snap.docs.map((d) {
        final data = d.data();
        return CloudMessage(
          id: d.id,
          studentCloudId: data['studentCloudId'] as String? ?? '',
          parentUserId: data['parentUserId'] as String? ?? '',
          authorRole: data['authorRole'] as String? ?? 'teacher',
          authorName: data['authorName'] as String? ?? '',
          authorUid: data['authorUid'] as String? ?? '',
          teacherUid: data['teacherUid'] as String? ?? '',
          studentName: data['studentName'] as String? ?? '',
          body: data['body'] as String? ?? '',
          createdAt:
              DateTime.tryParse(data['createdAt'] as String? ?? '') ??
                  DateTime.now(),
        );
      }).toList();
    } catch (e, stackTrace) {
      debugPrint('fetchTeacherInbox hatası: $e\n$stackTrace');
      rethrow;
    }
  }

  /// Öğretmenin kadrosunda olduğu sınıflar (kendi sınıfları hariç).
  ///
  /// Branş öğretmeninin kadrosunda olduğu sınıfı açan hiçbir yol yoktu;
  /// veli ona yazınca mesaj kimsenin görmediği yere düşüyordu (17 Ekim
  /// 2026 tespiti). Collection group sorgusu yalnız kendi satırlarını
  /// getirir (kural). Okuma: kadro satırı sayısı + her sınıf odası için 1.
  /// Öğretmen başkasının kadrosundan kendini çıkarır (tayin, A4).
  Future<bool> kadrodanCik({required String classCloudId, required String teacherUid}) =>
      _client.deleteDoc('class_rooms/$classCloudId/staff/$teacherUid');

  /// [sunucudan]: yalnız sunucudan oku; okunamazsa hata fırlat (tayinin
  /// bekleyen işi, A5). Önbellek internet yokken boş liste döndürüp "çıkılacak
  /// kadro yok" dedirtiyordu.
  Future<List<KadroSinifi>> fetchMyStaffClasses(String teacherUid, {bool sunucudan = false}) async {
    await _client.ensureConfigured();
    final db = _client.db;
    if (db == null) {
      if (sunucudan) throw const BulutIstisnasi(BulutHatasi.hazirDegil);
      return const [];
    }
    final secenek = sunucudan ? const GetOptions(source: Source.server) : null;

    try {
      final snap = await db
          .collectionGroup('staff')
          .where('teacherUid', isEqualTo: teacherUid)
          .get(secenek)
          .timeout(_queryTimeout);
      await _client.recordQueryReads(snap.docs.length);

      final siniflar = <KadroSinifi>[];
      for (final d in snap.docs) {
        final sinifRef = d.reference.parent.parent;
        if (sinifRef == null) continue;
        // Kendi sınıfı (sınıf öğretmeni satırı) zaten "sınıflarım"da.
        if (sinifRef.id.startsWith('cls_${teacherUid}_')) continue;
        var ad = '';
        var sinifOgretmeni = '';
        var okul = '';
        try {
          final oda = await sinifRef.get(secenek).timeout(_queryTimeout);
          await _client.recordQueryReads(1);
          ad = oda.data()?['className'] as String? ?? '';
          sinifOgretmeni = oda.data()?['teacherName'] as String? ?? '';
          okul = oda.data()?['schoolId'] as String? ?? '';
        } catch (e) {
          debugPrint('Kadro sınıfı okunamadı ($e)');
          // Okulu bilinmeyen oda tayinde eski okul sayılırdı.
          if (sunucudan) rethrow;
        }
        siniflar.add(KadroSinifi(
          classCloudId: sinifRef.id,
          className: ad,
          homeroomTeacherName: sinifOgretmeni,
          branch: d.data()['branch'] as String? ?? '',
          schoolId: okul,
        ));
      }
      return siniflar;
    } catch (e, stackTrace) {
      debugPrint('fetchMyStaffClasses hatası: $e\n$stackTrace');
      rethrow;
    }
  }

  /// Mesaj gönderir.
  ///
  /// [authorRole] kural motorunda doğrulanır: veli 'teacher' rolüyle mesaj
  /// gönderemez (kimlik taklidi koruması).
  /// Başarıda `null`, değilse sebebini döndürür (ekran doğru mesajı
  /// göstersin diye; eskiden her hata "internet" sayılıyordu).
  Future<BulutHatasi?> sendMessage({
    required String classCloudId,
    required String messageId,
    required String studentCloudId,
    required String parentUserId,
    required String authorRole,
    required String authorName,
    required String authorUid,
    required String teacherUid,
    required String body,
    String studentName = '',
  }) {
    return _client.yaz(
      '$_classRooms/$classCloudId/messages/$messageId',
      {
        'studentCloudId': studentCloudId,
        'parentUserId': parentUserId,
        'authorRole': authorRole,
        'authorName': authorName,
        'authorUid': authorUid,
        // Yazismanin hangi ogretmenle oldugunu belirler; olmadan tum
        // ogretmenlerin yazismalari tek sohbette birikiyordu.
        'teacherUid': teacherUid,
        // Kadrodaki ogretmen gelen kutusunda ogrenciyi bu alandan gorur.
        if (studentName.isNotEmpty) 'studentName': studentName,
        'body': body,
        'createdAt': DateTime.now().toIso8601String(),
      },
      merge: false, // mesajlar değiştirilemez
      zamanAsimi: FirestoreClient.kullaniciYazmaSuresi,
    );
  }

  /// Sınıfın ders öğretmeni kadrosunu getirir.
  ///
  /// Velinin "çocuğumun dersine kimler giriyor" listesi buradan gelir.
  Future<List<CloudStaffMember>> fetchStaff(String classCloudId) async {
    await _client.ensureConfigured();
    final db = _client.db;
    if (db == null) return const [];

    try {
      final snap = await db
          .collection(_classRooms)
          .doc(classCloudId)
          .collection('staff')
          .get().timeout(_queryTimeout);

      await _client.recordQueryReads(snap.docs.length);

      return snap.docs.map((d) {
        final data = d.data();
        return CloudStaffMember(
          teacherUid: d.id,
          teacherName: data['teacherName'] as String? ?? '',
          branch: data['branch'] as String? ?? '',
          isHomeroom: data['isHomeroom'] as bool? ?? false,
          meetingDay: data['meetingDay'] as String? ?? '',
          meetingTime: data['meetingTime'] as String? ?? '',
        );
      }).toList();
    } catch (e, stackTrace) {
      debugPrint('fetchStaff hatası: $e\n$stackTrace');
      return const [];
    }
  }

  /// Kadrodan öğretmen çıkarır (mesajlaşma yetkisi de kalkar).
  Future<bool> removeStaff({
    required String classCloudId,
    required String teacherUid,
  }) {
    return _client.deleteDoc('$_classRooms/$classCloudId/staff/$teacherUid');
  }

  /// Aynı okuldaki bir öğretmeni doğrudan kadroya ekler.
  ///
  /// Tercih edilen yol budur: öğretmen okulunu zaten seçmiş olduğu için
  /// UID'si `school_teachers` dizininde bulunur. Kod alışverişine,
  /// beklemeye ve karşı tarafın işlem yapmasına gerek kalmaz —
  /// eklendiği anda mesajlaşma açılır.
  ///
  /// Kadroya eklemenin tek yolu budur. Eskiden katılım kodlu bir yedek
  /// yol da vardı; kaldırıldı. Uygulamaya hiç girmemiş öğretmen zaten
  /// mesajlaşamadığı için kadroda görünmesi veliye yanlış bir söz
  /// veriyordu: veli mesaj atıyor, karşılık gelmiyordu.
  Future<bool> addStaffDirectly({
    required String classCloudId,
    required String teacherUid,
    required String teacherName,
    required String branch,
    String meetingDay = '',
    String meetingTime = '',
    bool isHomeroom = false,
  }) {
    return _client.setDoc('$_classRooms/$classCloudId/staff/$teacherUid', {
      'teacherUid': teacherUid,
      'teacherName': teacherName,
      'branch': branch,
      'isHomeroom': isHomeroom,
      'meetingDay': meetingDay,
      'meetingTime': meetingTime,
      'addedAt': DateTime.now().toIso8601String(),
    });
  }


  // --- Durum bildirimleri (veli → öğretmen) ---

  /// Durum bildirimlerinin saklama süresi (KVKK: sınırlı süre ilkesi).
  ///
  /// Bildirimler geçici bilgilendirmelerdir ("bugün erken alınacak");
  /// süresiz saklanmaları için hiçbir gerekçe yoktur. 30 gün sonra
  /// silinirler — bu hem "ne kadar saklıyorsunuz?" sorusuna net yanıt
  /// verir hem depolamayı sabit tutar.
  ///
  /// Silme, veli veya öğretmen ekranı açtığında fırsatçı olarak yapılır;
  /// ayrı bir sunucu işi (Cloud Function) gerekmez — Spark planında
  /// zaten kısıtlıdır. Silme işlemleri okumadan üç kat ucuzdur.
  static const Duration statusReportRetention = Duration(days: 30);

  /// Randevu kayıtlarının saklama süresi.
  static const Duration appointmentRetention = Duration(days: 90);

  /// Mesaj ve duyuruların saklama süresi: **bir öğretim yılı**.
  ///
  /// KVKK "gerektiği kadar sakla" diyor; öğretim yılı bu iş için doğal
  /// sınır. Eylül'de başlayan yazışma ertesi Haziran'da anlamını yitirir:
  /// öğrenci sınıf değiştirir, veli bağı kapanır.
  ///
  /// Süresiz saklamak hem KVKK açısından savunulamaz hem de her sınıfın
  /// mesaj koleksiyonu yıllar içinde sınırsız büyür.
  static const Duration messageRetention = Duration(days: 365);

  /// Duyurular da aynı süre saklanır.
  static const Duration announcementRetention = Duration(days: 365);

  /// Saklama süresi dolmuş durum bildirimlerini siler.
  ///
  /// Hata durumunda sessizce geçer: temizlik yapılamadı diye kullanıcının
  /// akışı kesilmemelidir.
  Future<int> purgeExpiredStatusReports(String classCloudId) async {
    return _purgeExpired(
      classCloudId: classCloudId,
      subcollection: 'status_reports',
      dateField: 'createdAt',
      retention: statusReportRetention,
    );
  }

  /// Saklama süresi dolmuş randevuları siler.
  Future<int> purgeExpiredAppointments(String classCloudId) async {
    return _purgeExpired(
      classCloudId: classCloudId,
      subcollection: 'appointments',
      dateField: 'createdAt',
      retention: appointmentRetention,
    );
  }

  /// Saklama süresi dolmuş mesajları siler (bir öğretim yılı).
  Future<int> purgeExpiredMessages(String classCloudId) async {
    return _purgeExpired(
      classCloudId: classCloudId,
      subcollection: 'messages',
      dateField: 'createdAt',
      retention: messageRetention,
    );
  }

  /// Saklama süresi dolmuş duyuruları siler (bir öğretim yılı).
  Future<int> purgeExpiredAnnouncements(String classCloudId) async {
    return _purgeExpired(
      classCloudId: classCloudId,
      subcollection: 'announcements',
      dateField: 'createdAt',
      retention: announcementRetention,
    );
  }

  Future<int> _purgeExpired({
    required String classCloudId,
    required String subcollection,
    required String dateField,
    required Duration retention,
  }) async {
    await _client.ensureConfigured();
    final db = _client.db;
    if (db == null) return 0;

    try {
      final cutoff = DateTime.now().subtract(retention).toIso8601String();

      final snap = await db
          .collection(_classRooms)
          .doc(classCloudId)
          .collection(subcollection)
          .where(dateField, isLessThan: cutoff)
          .limit(50) // tek seferde makul bir parça
          .get().timeout(_queryTimeout);

      if (snap.docs.isEmpty) return 0;
      await _client.recordQueryReads(snap.docs.length);

      // Tek batch: 50 ayrı silme isteği yerine tek tur.
      final deletions = <String, Map<String, dynamic>?>{
        for (final d in snap.docs)
          '$_classRooms/$classCloudId/$subcollection/${d.id}': null,
      };

      final ok = await _client.commitBatch(deletions);
      if (ok) {
        debugPrint(
          'Saklama süresi dolan ${snap.docs.length} $subcollection kaydı silindi.',
        );
      }
      return ok ? snap.docs.length : 0;
    } catch (e, stackTrace) {
      debugPrint('Saklama süresi temizliği başarısız ($subcollection): $e');
      debugPrint('$stackTrace');
      return 0;
    }
  }

  /// Veli durum bildirimi gönderir (erken çıkış, geç kalma, not).
  Future<bool> createStatusReport({
    required String classCloudId,
    required String reportId,
    required String studentCloudId,
    required String studentName,
    required String parentUserId,
    required String parentName,
    required String relation,
    required String type,
    required String title,
    required String details,
    String? timeInfo,
  }) {
    return _client.setDoc(
      '$_classRooms/$classCloudId/status_reports/$reportId',
      {
        'studentCloudId': studentCloudId,
        'studentName': studentName,
        'parentUserId': parentUserId,
        'parentName': parentName,
        'relation': relation,
        'type': type,
        'title': title,
        'details': details,
        'timeInfo': timeInfo,
        'status': 'pending',
        'createdAt': DateTime.now().toIso8601String(),
      },
      merge: false,
    );
  }

  /// Bildirimleri getirir.
  ///
  /// [studentCloudId] verilirse yalnızca o öğrenciye ait olanlar (veli
  /// görünümü); verilmezse sınıfın tamamı (öğretmen görünümü).
  Future<List<CloudStatusReport>> fetchStatusReports({
    required String classCloudId,
    String? studentCloudId,
    int limit = 50,
  }) async {
    await _client.ensureConfigured();
    final db = _client.db;
    if (db == null) return const [];

    try {
      Query<Map<String, dynamic>> query = db
          .collection(_classRooms)
          .doc(classCloudId)
          .collection('status_reports');

      if (studentCloudId != null) {
        query = query.where('studentCloudId', isEqualTo: studentCloudId);
      }

      final snap =
          await query.orderBy('createdAt', descending: true).limit(limit).get().timeout(_queryTimeout);

      await _client.recordQueryReads(snap.docs.length);

      return snap.docs.map((d) {
        final data = d.data();
        return CloudStatusReport(
          id: d.id,
          studentCloudId: data['studentCloudId'] as String? ?? '',
          studentName: data['studentName'] as String? ?? '',
          parentUserId: data['parentUserId'] as String? ?? '',
          parentName: data['parentName'] as String? ?? '',
          relation: data['relation'] as String? ?? 'Anne',
          type: data['type'] as String? ?? 'note',
          title: data['title'] as String? ?? '',
          details: data['details'] as String? ?? '',
          timeInfo: data['timeInfo'] as String?,
          createdAt: DateTime.tryParse(data['createdAt'] as String? ?? '') ??
              DateTime.now(),
          status: data['status'] as String? ?? 'pending',
          acknowledgedAt:
              DateTime.tryParse(data['acknowledgedAt'] as String? ?? ''),
          teacherNote: data['teacherNote'] as String?,
        );
      }).toList();
    } catch (e, stackTrace) {
      debugPrint('fetchStatusReports hatası: $e\n$stackTrace');
      return const [];
    }
  }

  /// Öğretmen bildirimi "görüldü" olarak işaretler.
  Future<bool> acknowledgeStatusReport({
    required String classCloudId,
    required String reportId,
    String? teacherNote,
  }) {
    return _client.setDoc(
      '$_classRooms/$classCloudId/status_reports/$reportId',
      {
        'status': 'acknowledged',
        'acknowledgedAt': DateTime.now().toIso8601String(),
        if (teacherNote != null && teacherNote.isNotEmpty)
          'teacherNote': teacherNote,
      },
    );
  }

  // --- Randevular (veli → öğretmen) ---

  /// Veli randevu talebi oluşturur.
  ///
  /// Çakışma denetimi çağrı öncesinde [hasAppointmentConflict] ile yapılır;
  /// kural motoru bunu doğrulayamaz (sorgu gerektirir) ama iki velinin aynı
  /// dilime düşmesi kritik bir hata değildir — öğretmen zaten onaylıyor.
  Future<bool> requestAppointment({
    required String classCloudId,
    required String appointmentId,
    required String studentCloudId,
    required String studentName,
    required String parentUserId,
    required String parentName,
    required String relation,
    required String teacherName,
    required String branch,
    required DateTime appointmentDate,
    required String timeSlot,
    required String topic,
    String teacherUid = '',
  }) {
    return _client.setDoc(
      '$_classRooms/$classCloudId/appointments/$appointmentId',
      {
        // Kadrodaki ogretmen gelen kutusunda yalniz kendine istenenleri gorur.
        if (teacherUid.isNotEmpty) 'teacherUid': teacherUid,
        'studentCloudId': studentCloudId,
        'studentName': studentName,
        'parentUserId': parentUserId,
        'parentName': parentName,
        'relation': relation,
        'teacherName': teacherName,
        'branch': branch,
        'appointmentDate': appointmentDate.toIso8601String(),
        'timeSlot': timeSlot,
        'topic': topic,
        'status': 'pending',
        'createdAt': DateTime.now().toIso8601String(),
      },
      merge: false,
    );
  }

  /// Aynı öğretmen ve zaman diliminde onaylanmış randevu var mı?
  Future<bool> hasAppointmentConflict({
    required String classCloudId,
    required String teacherName,
    required DateTime appointmentDate,
    required String timeSlot,
  }) async {
    await _client.ensureConfigured();
    final db = _client.db;
    if (db == null) return false;

    try {
      final snap = await db
          .collection(_classRooms)
          .doc(classCloudId)
          .collection('appointments')
          .where('teacherName', isEqualTo: teacherName)
          .where('timeSlot', isEqualTo: timeSlot)
          .where('appointmentDate', isEqualTo: appointmentDate.toIso8601String())
          .limit(5)
          .get().timeout(_queryTimeout);

      // İptal/reddedilmiş randevular dilimi meşgul etmez.
      return snap.docs.any((d) {
        final status = d.data()['status'] as String? ?? 'pending';
        return status == 'pending' || status == 'confirmed';
      });
    } catch (e, stackTrace) {
      debugPrint('hasAppointmentConflict hatası: $e\n$stackTrace');
      return false; // Denetim yapılamadıysa talebi engelleme.
    }
  }

  /// Randevuları getirir.
  ///
  /// [studentCloudId] verilirse veli görünümü, verilmezse sınıfın tamamı.
  ///
  /// [teacherUid]: kadrodaki öğretmen yalnız kendisine istenen randevuları
  /// okuyabilir; kural süzgeçsiz sorguyu reddeder (18 Ekim 2026). İndeks:
  /// appointments (teacherUid ASC, createdAt DESC).
  Future<List<CloudAppointment>> fetchAppointments({
    required String classCloudId,
    String? studentCloudId,
    String? teacherUid,
    int limit = 50,
  }) async {
    await _client.ensureConfigured();
    final db = _client.db;
    if (db == null) return const [];

    try {
      Query<Map<String, dynamic>> query = db
          .collection(_classRooms)
          .doc(classCloudId)
          .collection('appointments');

      if (studentCloudId != null) {
        query = query.where('studentCloudId', isEqualTo: studentCloudId);
      }
      if (teacherUid != null) {
        query = query.where('teacherUid', isEqualTo: teacherUid);
      }

      final snap =
          await query.orderBy('createdAt', descending: true).limit(limit).get().timeout(_queryTimeout);

      await _client.recordQueryReads(snap.docs.length);

      return snap.docs.map((d) {
        final data = d.data();
        return CloudAppointment(
          id: d.id,
          studentCloudId: data['studentCloudId'] as String? ?? '',
          studentName: data['studentName'] as String? ?? '',
          parentUserId: data['parentUserId'] as String? ?? '',
          parentName: data['parentName'] as String? ?? '',
          relation: data['relation'] as String? ?? 'Anne',
          teacherName: data['teacherName'] as String? ?? '',
          branch: data['branch'] as String? ?? '',
          appointmentDate:
              DateTime.tryParse(data['appointmentDate'] as String? ?? '') ??
                  DateTime.now(),
          timeSlot: data['timeSlot'] as String? ?? '',
          topic: data['topic'] as String? ?? '',
          status: data['status'] as String? ?? 'pending',
          createdAt: DateTime.tryParse(data['createdAt'] as String? ?? '') ??
              DateTime.now(),
          responseNote: data['responseNote'] as String?,
          teacherUid: data['teacherUid'] as String? ?? '',
        );
      }).toList();
    } catch (e, stackTrace) {
      debugPrint('fetchAppointments hatası: $e\n$stackTrace');
      return const [];
    }
  }

  /// Öğretmen randevuyu onaylar veya reddeder.
  Future<bool> updateAppointmentStatus({
    required String classCloudId,
    required String appointmentId,
    required String status,
    String? responseNote,
  }) {
    return _client.setDoc(
      '$_classRooms/$classCloudId/appointments/$appointmentId',
      {
        'status': status,
        'respondedAt': DateTime.now().toIso8601String(),
        if (responseNote != null && responseNote.isNotEmpty)
          'responseNote': responseNote,
      },
    );
  }
}
