import 'package:flutter/foundation.dart';
import '../../../../core/cloud/bulut_hatasi.dart';
import '../../../../core/cloud/cloud_ids.dart';
import '../models/parent_link_model.dart';
import '../models/parent_token_model.dart';
import '../repositories/cloud_token_repository.dart';

/// Köprü sonucu: veli tarafında kod doğrulamasının çıktısı.
class BridgeLinkResult {
  final bool success;
  final String message;

  /// Bağlanan çocuğun bulut kimliği (başarılıysa).
  final String? studentCloudId;
  final String? studentName;
  final String? className;
  final String? schoolName;

  /// Velinin cihazında saklanacak bağ kaydı.
  ///
  /// Bulut kimliklerini taşır; veli ekranı duyuru ve mesajları bunun
  /// üzerinden okur. Ağ kesildiğinde de çocuk listesi görünmeye devam
  /// etsin diye yerelde tutulur.
  final ParentLinkModel? link;

  const BridgeLinkResult({
    required this.success,
    required this.message,
    this.studentCloudId,
    this.studentName,
    this.className,
    this.schoolName,
    this.link,
  });

  factory BridgeLinkResult.failure(String message) =>
      BridgeLinkResult(success: false, message: message);
}

/// Bağlantı kurulmadan önce veliye gösterilen özet.
///
/// Veli "doğru çocuğa mı bağlanıyorum?" sorusunu bu ekranda yanıtlar.
class BridgeLinkPreview {
  final String studentName;
  final String className;
  final String schoolName;
  final int studentNumber;

  const BridgeLinkPreview({
    required this.studentName,
    required this.className,
    required this.schoolName,
    required this.studentNumber,
  });

  /// "Cumhuriyet Ortaokulu · 7-B" biçiminde tek satırlık konum bilgisi.
  String get locationLine =>
      [schoolName, className].where((p) => p.isNotEmpty).join(' · ');
}

/// Öğretmen ↔ veli token köprüsü.
///
/// Projenin kopuk halkasını kapatan servis. İki yönü vardır:
///
/// **Öğretmen yönü** ([publishTokenToCloud]): yerelde üretilmiş kodu buluta
/// yansıtır. Ağ yoksa öğretmene açıkça bildirilir — kod yerelde durur ama
/// veli bağlanamaz, bu sessizce geçilmemelidir.
///
/// **Veli yönü** ([verifyAndLink]): girilen kodu buluttan doğrular ve bağı
/// yazar. Veli cihazında yerel token deposu **yoktur**; doğrulama tamamen
/// bulut üzerinden yapılır.
class ParentLinkBridge {
  ParentLinkBridge({CloudTokenRepository? cloudRepo})
      : _cloud = cloudRepo ?? CloudTokenRepository();

  final CloudTokenRepository _cloud;

  /// Öğretmen yönü: yerel tokenı buluta yayımlar.
  Future<bool> publishTokenToCloud({
    required ParentTokenModel token,
    required String teacherUid,
    required String teacherName,
  }) async {
    if (teacherUid.isEmpty) {
      debugPrint('ParentLinkBridge: teacherUid boş, token buluta yayımlanamadı.');
      return false;
    }
    return _cloud.publishToken(
      token: token,
      teacherUid: teacherUid,
      teacherName: teacherName,
    );
  }

  /// Öğretmen yönü: kod iptalini buluta yansıtır.
  Future<bool> revokeTokenInCloud(String codeHash) =>
      _cloud.revokeToken(codeHash);

  /// Veli yönü: kodu doğrular ve bağı kurar.
  ///
  /// Doğrulama sırası bilinçlidir — önce ucuz kontroller, sonra bulut
  /// okuması, en sonda yazma. Böylece hatalı girişler tek okuma bile
  /// harcamadan elenir.
  Future<BridgeLinkResult> verifyAndLink({
    required String inputCode,
    required String inputStudentNumber,
    required String parentUid,
    required String parentName,
    required String relation,
    Future<bool> Function(BridgeLinkPreview preview)? confirm,
  }) async {
    final cleanCode = ParentTokenModel.normalizeCode(inputCode);
    final cleanNumber = inputStudentNumber.replaceAll(' ', '').trim();

    if (cleanCode.isEmpty) {
      return BridgeLinkResult.failure('Lütfen referans kodunu girin.');
    }
    if (cleanNumber.isEmpty) {
      return BridgeLinkResult.failure('Lütfen öğrencinin okul numarasını girin.');
    }
    if (parentUid.isEmpty) {
      return BridgeLinkResult.failure(
        'Bağlantı için önce Google ile giriş yapmanız gerekiyor.',
      );
    }

    try {
      final codeHash = ParentTokenModel.generateSha256(cleanCode);
      final token = await _cloud.lookupByCodeHash(codeHash);

      // Okuma HATASI "kod yok" değildir: yavaş bağlantıda doğru kodu
      // giren veli "Geçersiz referans kodu" görüyordu.
      if (token.hata != null) {
        return BridgeLinkResult.failure(token.hata!.metin('Kod doğrulanamadı'));
      }
      if (!token.found) {
        return BridgeLinkResult.failure(
          'Geçersiz referans kodu. Lütfen öğretmeninizin verdiği kodu kontrol edin.',
        );
      }

      if (token.status == 'revoked') {
        return BridgeLinkResult.failure(
          'Bu referans kodu öğretmen tarafından iptal edilmiş. Lütfen yeni kod isteyin.',
        );
      }
      if (token.isExpired) {
        return BridgeLinkResult.failure(
          'Bu referans kodunun süresi dolmuş. Lütfen öğretmeninizden güncel kod isteyin.',
        );
      }
      if (token.linkedParentCount >= token.maxLinkedParents) {
        return BridgeLinkResult.failure(
          'Bu referans koduna izin verilen maksimum veli sayısı (${token.maxLinkedParents}) bağlanmış.',
        );
      }

      // İkinci faktör: öğrencinin okul numarası (yalnızca hash karşılaştırması).
      final inputNumberHash = ParentTokenModel.generateSha256(cleanNumber);
      if (token.secondFactorHash != inputNumberHash) {
        return BridgeLinkResult.failure(
          'Öğrenci okul numarası eşleşmedi! Güvenlik nedeniyle bağlantı kurulamadı.',
        );
      }

      // Bağlanmadan ÖNCE veliye "kime bağlanıyorsun?" diye sor.
      //
      // Veliye okul/sınıf SEÇTİRİLMEZ: kod zaten tek bir öğrenciye aittir ve
      // okul, sınıf, öğrenci bilgisini kendi taşır. Seçim yaptırmak hem
      // gereksiz sürtünme yaratır (55 bin okul arasında arama) hem de
      // seçimle kodun çelişmesi gibi çözülmesi gereken yeni bir durum doğurur.
      //
      // Ama veli neye bağlandığını ONAYLAMALIDIR: yanlış kod girildiğinde
      // (örneğin öğretmen iki öğrenciye ait kodu karıştırdığında) bağ
      // kurulmadan fark edilsin.
      if (confirm != null) {
        final accepted = await confirm(
          BridgeLinkPreview(
            studentName: token.studentName ?? '',
            className: token.className ?? '',
            schoolName: token.schoolName ?? '',
            // Veliden gelen numara; token belgesinde artik yok.
            studentNumber: int.tryParse(inputStudentNumber.trim()) ?? 0,
          ),
        );
        if (!accepted) {
          return BridgeLinkResult.failure('Bağlantı iptal edildi.');
        }
      }

      final hata = await _cloud.commitParentLink(
        parentUid: parentUid,
        parentName: parentName,
        relation: relation,
        token: token,
        codeHash: codeHash,
        // Veliden gelen numara — token belgesinden DEĞİL.
        studentNumber: int.tryParse(inputStudentNumber.trim()) ?? 0,
      );

      if (hata != null) {
        return BridgeLinkResult.failure(hata.metin('Bağlantı kaydedilemedi'));
      }

      final studentCloudId = token.studentCloudId!;
      final link = ParentLinkModel(
        id: CloudIds.parentLinkId(
          parentUid: parentUid,
          studentCloudId: studentCloudId,
        ),
        parentUserId: parentUid,
        parentName: parentName.trim().isNotEmpty ? parentName.trim() : 'Veli',
        studentId: CloudIds.localIdOf(studentCloudId) ?? 0,
        studentName: token.studentName ?? '',
        studentNumber: int.tryParse(inputStudentNumber.trim()) ?? 0,
        schoolId: token.schoolId ?? '',
        schoolName: token.schoolName ?? '',
        classId: CloudIds.localIdOf(token.classCloudId ?? '') ?? 0,
        className: token.className ?? '',
        relation: relation,
        linkedAt: DateTime.now(),
        // Düz kod saklanmaz; bağ kurulduktan sonra gereği de kalmaz.
        linkedViaTokenCode: '',
        status: 'active',
        classCloudId: token.classCloudId ?? '',
        studentCloudId: studentCloudId,
        teacherUid: token.teacherUid ?? '',
      );

      return BridgeLinkResult(
        success: true,
        message:
            '${token.studentName} (${token.className}) başarıyla bağlandı!',
        studentCloudId: studentCloudId,
        studentName: token.studentName,
        className: token.className,
        schoolName: token.schoolName,
        link: link,
      );
    } catch (e, stackTrace) {
      debugPrint('---------------- HATA DETAYI (ParentLinkBridge.verifyAndLink) ----------------');
      debugPrint('Hata Mesajı : $e');
      debugPrint('Kod Satırı   : $stackTrace');
      debugPrint('-----------------------------------------------------------------------------');
      return BridgeLinkResult.failure(
        BulutHatasi.siniflandir(e).metin('Bağlantı kurulamadı'),
      );
    }
  }
}
