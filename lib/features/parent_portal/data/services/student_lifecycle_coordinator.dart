import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/cloud/cloud_ids.dart';
import '../../providers/parent_token_provider.dart';
import '../repositories/cloud_communication_repository.dart';
import '../repositories/cloud_token_repository.dart';
import '../repositories/devir_deposu.dart';
import '../repositories/parent_token_repository.dart';
import 'bekleyen_veli_isleri.dart';
import 'kvkk_consent_service.dart';
import 'parent_lifecycle_service.dart';
import 'student_lifecycle_policy.dart';

/// Bir yaşam döngüsü işleminin sonucu (öğretmene gösterilir).
class LifecycleOutcome {
  /// Erişimi kapatılan veli sayısı.
  final int affectedParents;

  /// Kapatılan referans kodu sayısı.
  final int revokedTokens;

  /// Bulut tarafı tamamlanabildi mi? (İnternet yoksa false.)
  final bool cloudSynced;

  /// Bulut adımı telefonda saklandı; internet gelince kendiliğinden
  /// tamamlanacak (A5). [cloudSynced] false iken anlamlı.
  final bool bekliyor;

  const LifecycleOutcome({
    this.affectedParents = 0,
    this.revokedTokens = 0,
    this.cloudSynced = true,
    this.bekliyor = false,
  });

  bool get hadParents => affectedParents > 0;

  /// Öğretmene gösterilecek özet.
  String get summary {
    if (!cloudSynced) {
      // İnternetsizken kaç veli olduğu bilinmez (bağlar buluttan okunur).
      return bekliyor
          ? 'İnternet yok; velilerin bağlantısı internet gelince kendiliğinden kapanacak.'
          : 'Veli bağlantıları kapatılamadı. Biraz sonra yeniden deneyin.';
    }
    if (affectedParents == 0 && revokedTokens == 0) {
      return 'Bu öğrenciye bağlı veli erişimi yoktu.';
    }
    final parts = <String>[];
    if (affectedParents > 0) parts.add('$affectedParents veli erişimi');
    if (revokedTokens > 0) parts.add('$revokedTokens referans kodu');
    final what = parts.join(' ve ');
    return '$what kapatıldı.';
  }
}

/// Öğrenci yaşam döngüsü olaylarını uçtan uca yürütür.
///
/// [StudentLifecyclePolicy] neyin yapılacağına karar verir; bu sınıf onu
/// hem cihazda hem bulutta uygular.
///
/// Bu katman yoktu: `ParentLifecycleService` yazılmıştı ama hiçbir
/// yerden çağrılmıyordu ve yalnızca cihazdaki veriye dokunuyordu. Sonuç
/// olarak okuldan ayrılmış bir öğrencinin velisi duyuruları görmeye ve
/// öğretmene yazmaya devam edebiliyordu — bağ ve sınıf erişimi bulutta
/// ayakta kaldığı için.
class StudentLifecycleCoordinator {
  final ParentTokenRepository _tokens;
  final CloudTokenRepository _cloud;
  final CloudCommunicationRepository _iletisim;
  final DevirDeposu _tasima;
  final BekleyenVeliIsleri _bekleyen;

  /// Ayrılış sebebinin veliye söylenecek karşılığı (V9, 22 Aralık 2026).
  static BagKapanisSebebi _sebep(DepartureReason reason) => switch (reason) {
        DepartureReason.graduated => BagKapanisSebebi.mezun,
        DepartureReason.transferredToAnotherSchool => BagKapanisSebebi.nakil,
        DepartureReason.movedToAnotherTeachersClass => BagKapanisSebebi.subeDegisti,
        DepartureReason.teacherReassigned => BagKapanisSebebi.tayin,
        DepartureReason.deleted => BagKapanisSebebi.silindi,
      };

  StudentLifecycleCoordinator({
    ParentTokenRepository? tokens,
    CloudTokenRepository? cloud,
    CloudCommunicationRepository? iletisim,
    DevirDeposu? tasima,
    BekleyenVeliIsleri? bekleyen,
  })  : _tokens = tokens ?? ParentTokenRepository(),
        _cloud = cloud ?? CloudTokenRepository(),
        _iletisim = iletisim ?? CloudCommunicationRepository(),
        _tasima = tasima ?? DevirDeposu(),
        _bekleyen = bekleyen ?? BekleyenVeliIsleri();

  /// Öğrenci okuldan ayrıldı: mezuniyet, başka okula nakil veya silme.
  ///
  /// Üç durumda da veli erişimi tamamen kapatılır. [teacherUid] bulut
  /// kimliklerini üretmek için gereklidir; boşsa yalnızca cihaz temizlenir
  /// (masaüstü yerel modda Google girişi yoktur).
  Future<LifecycleOutcome> handleDeparture({
    required int studentId,
    required DepartureReason reason,
    required String teacherUid,
    String note = '',
    // Öğretmenin buluttaki bağları; sınıf silinirken bir kez okunup
    // her öğrenciye verilir (öğrenci başına ayrı sorgu olmasın).
    List<BulutVeliBagi>? bulutBaglari,
    // Toplu işte bağlar okunamadı: bu öğrencinin bağları bilinmiyor.
    bool baglarOkunamadi = false,
  }) async {
    final decision = StudentLifecyclePolicy.forDeparture(reason);

    final links = await _tokens.getLinkedParentsForStudent(studentId);
    var cloudOk = !baglarOkunamadi;
    var bulutBagSayisi = 0;

    // 1. Buluttaki bağ ve sınıf erişimini kaldır.
    if (decision.endParentLinks && CloudIds.isValidUid(teacherUid)) {
      final studentCloudId = CloudIds.studentId(
        teacherUid: teacherUid,
        localStudentId: studentId,
      );

      for (final link in links) {
        final classCloudId = link.classCloudId.isNotEmpty
            ? link.classCloudId
            : CloudIds.classId(
                teacherUid: teacherUid,
                localClassId: link.classId,
              );

        final ok = await _cloud.unlinkParent(
          parentUid: link.parentUserId,
          studentCloudId: link.studentCloudId.isNotEmpty
              ? link.studentCloudId
              : studentCloudId,
          classCloudId: classCloudId,
        );
        if (!ok) cloudOk = false;
      }

      // 1b. Buluttaki bağlar BULUTTAN bulunur (1 Aralık 2026).
      //
      // Yukarıdaki döngü bağları öğretmenin CİHAZINDA arıyor; bağ ise
      // velinin cihazında tutulur. Öğretmenin telefonunda liste boş
      // olduğu için öğrenci silinse de velinin bulut erişimi kalıyordu.
      final bulut = bulutBaglari ??
          await () async {
            // Sunucudan: önbellek internetsizken boş döner (A5).
            final sonuc = await _cloud.ogretmeninBaglari(teacherUid, sunucudan: true);
            if (sonuc.hata != null) cloudOk = false;
            return sonuc.baglar;
          }();
      final kaldirilacak =
          bulut.where((b) => b.bag.studentCloudId == studentCloudId).toList();
      for (final b in kaldirilacak) {
        // Velinin aynı sınıfta başka çocuğu varsa duyuru erişimi kalır.
        final kardesVar = bulut.any((o) =>
            o.bag.parentUserId == b.bag.parentUserId &&
            o.bag.classCloudId == b.bag.classCloudId &&
            o.bag.studentCloudId != studentCloudId);
        // Veliye sebebi söylenir (V9): mezun oldu, okuldan ayrıldı ya da
        // kaydı silindi.
        final hata = await _cloud.bagiKaldir(b, erisimKalsin: kardesVar, sebep: _sebep(reason));
        if (hata != null) cloudOk = false;
      }
      bulutBagSayisi = kaldirilacak.length;
    }

    // 2. Kodları buluttan düşür (veli artık kod giremesin).
    final activeTokens = await _tokens.getTokensForStudent(studentId);
    if (decision.revokeTokens) {
      for (final token in activeTokens) {
        final ok = await _cloud.revokeToken(token.codeHash);
        if (!ok) cloudOk = false;
      }
    }

    // 2b. Bulut adımı tamamlanamadıysa iş telefonda saklanır, internet
    // gelince yeniden denenir (A5). Kod özetleri şimdi saklanır: öğrenci
    // aşağıda telefondan silinince kaybolurlar.
    var bekliyor = false;
    if (!cloudOk && decision.endParentLinks && CloudIds.isValidUid(teacherUid)) {
      await _bekleyen.kapatEkle(
        uid: teacherUid,
        ogrenciler: [CloudIds.studentId(teacherUid: teacherUid, localStudentId: studentId)],
        sebep: _sebep(reason),
        kodlar: [if (decision.revokeTokens) for (final t in activeTokens) t.codeHash],
      );
      bekliyor = true;
    }

    // 3. Cihazdaki kayıtları güncelle.
    final revoked = await _tokens.closeTokensForStudent(
      studentId: studentId,
      newStatus: decision.tokenStatus,
    );
    await _tokens.closeLinksForStudent(
      studentId: studentId,
      newStatus: decision.tokenStatus,
    );

    // 4. Silme, KVKK unutulma hakkı gereği cihazdan da tamamen kaldırır.
    if (decision.purgeLocalData) {
      await ParentLifecycleService.cascadeDeleteStudentParentData(
        studentId: studentId,
        actorId: teacherUid,
      );
    } else {
      await KvkkConsentService.logAudit(
        actorId: teacherUid,
        actorRole: 'teacher',
        action: 'student_${decision.tokenStatus}',
        targetId: 'student_$studentId',
        details: note.isEmpty
            ? 'Veli erişimleri kapatıldı.'
            : 'Veli erişimleri kapatıldı. Not: $note',
      );
    }

    return LifecycleOutcome(
      affectedParents: links.length > bulutBagSayisi ? links.length : bulutBagSayisi,
      revokedTokens: revoked,
      cloudSynced: cloudOk,
      bekliyor: bekliyor,
    );
  }

  /// Sınıf silinmeden önce her öğrencinin veli erişimini kapatır.
  ///
  /// ## Neden (1 Aralık 2026)
  /// Sınıf silme yalnız telefondaki satırı siliyordu: öğrencilerin
  /// kodları açık, buluttaki veli bağları ayakta kalıyordu. Veli silinmiş
  /// sınıfın kutusuna yazmaya devam ediyor, mesajlar öğretmene hiç
  /// ulaşmıyordu; bu bir de gizlilik açığıydı (silinmiş sınıfın velisi
  /// erişimini koruyordu). Bağlar bir kez okunur, her öğrenciye verilir.
  Future<LifecycleOutcome> handleClassDeletion({
    required List<int> studentIds,
    required String teacherUid,
  }) =>
      _topluAyrilis(
        studentIds: studentIds,
        teacherUid: teacherUid,
        reason: DepartureReason.deleted,
        note: 'Sınıf silindi',
      );

  /// Yıl sonu mezuniyeti (Ö6, 22 Aralık 2026).
  ///
  /// "Sınıfları Atlat" 8-A'yı 9-A yapıyor, veli bağları sonsuza kadar
  /// sürüyordu. Kullanıcı kararı: mezun sınıf atlatılmaz; bağlar ve kodlar
  /// kapanır, veliye "mezun oldu" söylenir; sınıf ve öğrenciler telefonda
  /// olduğu gibi kalır (öğretmen sonra siler).
  Future<LifecycleOutcome> handleClassGraduation({
    required List<int> studentIds,
    required String teacherUid,
  }) =>
      _topluAyrilis(
        studentIds: studentIds,
        teacherUid: teacherUid,
        reason: DepartureReason.graduated,
        note: 'Mezun oldu',
      );

  /// Tayin (A4, 22 Aralık 2026): eski okulda kalan sınıfların veli bağları
  /// ve kodları kapanır; veliye "öğretmeniniz başka okula atandı".
  Future<LifecycleOutcome> handleTeacherReassignment({
    required List<int> studentIds,
    required String teacherUid,
  }) =>
      _topluAyrilis(
        studentIds: studentIds,
        teacherUid: teacherUid,
        reason: DepartureReason.teacherReassigned,
        note: 'Öğretmen başka okula atandı',
      );

  Future<LifecycleOutcome> _topluAyrilis({
    required List<int> studentIds,
    required String teacherUid,
    required DepartureReason reason,
    required String note,
  }) async {
    var cloudOk = true;
    var okunamadi = false;
    var bulut = const <BulutVeliBagi>[];
    if (CloudIds.isValidUid(teacherUid)) {
      // Sunucudan: önbellek internetsizken boş döner (A5).
      final sonuc = await _cloud.ogretmeninBaglari(teacherUid, sunucudan: true);
      if (sonuc.hata != null) {
        cloudOk = false;
        okunamadi = true;
      }
      bulut = sonuc.baglar;
    }
    var veli = 0;
    var kod = 0;
    var bekliyor = false;
    for (final id in studentIds) {
      final sonuc = await handleDeparture(
        studentId: id,
        reason: reason,
        teacherUid: teacherUid,
        note: note,
        bulutBaglari: bulut,
        baglarOkunamadi: okunamadi,
      );
      veli += sonuc.affectedParents;
      kod += sonuc.revokedTokens;
      if (!sonuc.cloudSynced) cloudOk = false;
      if (sonuc.bekliyor) bekliyor = true;
    }
    return LifecycleOutcome(
      affectedParents: veli,
      revokedTokens: kod,
      cloudSynced: cloudOk,
      bekliyor: bekliyor,
    );
  }

  /// Öğrenciler aynı öğretmenin başka şubesine geçti (Ö4).
  ///
  /// Bağ korunur, sınıfı ve duyuru erişimi yeni şubeye geçer; veli yeniden
  /// kod almaz. Kodlar da yeni şubeye geçer.
  ///
  /// ## Neden yeniden yazıldı (A5, 23 Aralık 2026)
  /// Eskiden bağlar öğretmenin TELEFONUNDA aranıyordu (orada boş; bağ
  /// velinin telefonunda) ve kural da öğretmene velinin bağını
  /// değiştirtmiyordu: taşıma hiç olmuyor, veli eski şubede kalıyordu.
  /// Şimdi bağlar buluttan okunur, taşımayı `baglariTasi` fonksiyonu yapar
  /// (bütün öğrenciler tek çağrıda). İnternet yoksa iş bekleyen işlere
  /// yazılır.
  ///
  /// ## Ad/numara düzeltme (Ö11, 24 Aralık 2026)
  /// [kimlikler] verilirse (öğrenci düzenleme penceresi) bağdaki ad ve
  /// numara, koddaki ad da güncellenir; şube aynı kalsa bile. Eskiden veli
  /// çocuğunu düzeltmeden önceki adıyla görmeye devam ediyordu.
  Future<LifecycleOutcome> handleClassChange({
    required List<int> studentIds,
    required int oldClassId,
    required int newClassId,
    required String newClassName,
    required String teacherUid,
    String teacherName = '',
    String schoolId = '',
    String schoolName = '',
    Map<int, ({String ad, int no})> kimlikler = const {},
  }) async {
    final decision = StudentLifecyclePolicy.forClassChange(
      oldClassId: oldClassId,
      newClassId: newClassId,
    );
    final subeDegisti = !decision.isNoOp;
    if ((!subeDegisti && kimlikler.isEmpty) || studentIds.isEmpty) return const LifecycleOutcome();

    var cloudOk = true;
    var bekliyor = false;
    var veli = 0;

    if (CloudIds.isValidUid(teacherUid)) {
      final yeniSinif = CloudIds.classId(teacherUid: teacherUid, localClassId: newClassId);
      final bulutKimligi = {
        for (final id in studentIds) id: CloudIds.studentId(teacherUid: teacherUid, localStudentId: id),
      };
      final ogrenciler = bulutKimligi.values.toSet();
      final tasimalar = [
        for (final e in bulutKimligi.entries)
          BagTasima(
            eski: e.value,
            yeni: e.value,
            sinif: yeniSinif,
            sinifAdi: newClassName,
            ogrenciAdi: kimlikler[e.key]?.ad ?? '',
            okulNo: kimlikler[e.key]?.no ?? 0,
          ),
      ];
      final oda = {
        'classCloudId': yeniSinif,
        'className': newClassName,
        'teacherName': teacherName,
        'schoolId': schoolId,
        'schoolName': schoolName,
      };
      var kodVar = false;
      for (final id in studentIds) {
        if ((await _tokens.getTokensForStudent(id)).isNotEmpty) kodVar = true;
      }

      final baglar = await _cloud.ogretmeninBaglari(teacherUid, sunucudan: true);
      var sakla = false;
      if (baglar.hata != null) {
        cloudOk = false;
        sakla = true;
      } else {
        veli = baglar.baglar.where((b) => ogrenciler.contains(b.bag.studentCloudId)).length;
        // Velisi ya da kodu olmayan öğrenci için fonksiyon çağrılmaz.
        if (veli > 0 || kodVar) {
          final odaTamam = await _iletisim.ensureClassRoom(
            classCloudId: yeniSinif,
            className: newClassName,
            teacherUid: teacherUid,
            teacherName: teacherName,
            schoolId: schoolId,
            schoolName: schoolName,
          );
          final r = odaTamam ? await _tasima.baglariTasi(tasimalar) : null;
          if (r == null || r.hata != null) {
            cloudOk = false;
            // Sunucu reddettiyse yeniden denemek işe yaramaz; öteki her
            // durumda (internet yok, yanıt yok) iş saklanır.
            sakla = r == null || !r.kalici;
            if (r != null && r.kalici) debugPrint('Şube taşıma reddedildi: ${r.hata}');
          }
        }
      }
      if (sakla) {
        await _bekleyen.tasiEkle(uid: teacherUid, tasimalar: tasimalar, odalar: [oda]);
        bekliyor = true;
      }
    }

    if (!subeDegisti) {
      return LifecycleOutcome(affectedParents: veli, cloudSynced: cloudOk, bekliyor: bekliyor);
    }

    // Cihazdaki bağ ve kod kayıtlarını yeni şubeye taşı.
    for (final id in studentIds) {
      await _tokens.moveStudentTokensAndLinks(
        studentId: id,
        newClassId: newClassId,
        newClassName: newClassName,
      );
    }

    if (veli > 0) {
      await KvkkConsentService.logAudit(
        actorId: teacherUid,
        actorRole: 'teacher',
        action: 'student_class_changed',
        targetId: 'class_$oldClassId',
        details: 'Şube değişikliği: $oldClassId → $newClassId, ${studentIds.length} öğrenci '
            '(veli bağları korundu, sınıf erişimi taşındı).',
      );
    }

    return LifecycleOutcome(
      affectedParents: veli,
      cloudSynced: cloudOk,
      bekliyor: bekliyor,
    );
  }

  /// Bu öğrencilere bağlı veli sayısı; silme onayında gösterilir (Ö12).
  ///
  /// Bağlar buluttan sayılır: öğretmenin telefonunda bağ tutulmaz (eski
  /// `linkedParents` orada arıyordu, hep boş dönüyordu). İki çocuğu olan
  /// veli bir kez sayılır. Okunamazsa `null`: pencere sayı söylemez.
  Future<int?> bagliVeliSayisi({required List<int> studentIds, required String teacherUid}) async {
    if (studentIds.isEmpty || !CloudIds.isValidUid(teacherUid)) return 0;
    // Sunucudan: önbellek internetsizken boş döner, "veli yok" sanılırdı.
    final sonuc = await _cloud.ogretmeninBaglari(teacherUid, sunucudan: true);
    if (sonuc.hata != null) return null;
    final ogrenciler = {
      for (final id in studentIds) CloudIds.studentId(teacherUid: teacherUid, localStudentId: id),
    };
    return {
      for (final b in sonuc.baglar)
        if (ogrenciler.contains(b.bag.studentCloudId)) b.bag.parentUserId,
    }.length;
  }
}

final studentLifecycleCoordinatorProvider =
    Provider<StudentLifecycleCoordinator>((ref) {
  return StudentLifecycleCoordinator(
    tokens: ref.read(parentTokenRepositoryProvider),
    bekleyen: ref.read(bekleyenVeliIsleriProvider),
  );
});
