import 'package:flutter/foundation.dart';

import 'bulut_anahtarlari.dart';

/// SınıfCepte bulut kimlik şeması.
///
/// Yerel SQLite kimlikleri (`int id`) yalnızca tek cihazda anlamlıdır: iki
/// farklı öğretmenin veritabanında da `student.id = 5` bulunur. Bulutta
/// çakışmayan, sahibi kimliğinden okunabilen dizeler gerekir.
///
/// ## Şema
/// ```text
/// cls_{teacherUid}_{anahtar}   → /class_rooms/{classCloudId}
/// stu_{teacherUid}_{anahtar}   → parent_links içindeki studentCloudId
/// ```
/// `anahtar` satırın kalıcı bulut anahtarıdır ([BulutAnahtarlari], 1 Aralık
/// 2026): eski satırlarda yerel numara (`43`), yenilerde rastgele (`r…`).
/// Yerel numaradan türetmek yedeksiz yeniden kurulumda eski veli bağlarını
/// yeni ve başka öğrencilere denk getiriyordu.
///
/// ## Neden öğretmen UID'si kimliğin içinde
/// `firestore.rules` sahiplik denetimini desen eşlemesiyle yapıyor:
/// ```
/// function ownsClassRoom(classCloudId) {
///   return classCloudId.matches('cls_' + request.auth.uid + '_.*');
/// }
/// ```
/// Böylece sahiplik kontrolü için ekstra doküman okuması gerekmez —
/// kural motoru kimliğin kendisinden karar verir. Bu, hem maliyet hem
/// gecikme açısından en ucuz sahiplik modelidir.
///
/// ## Kararlılık uyarısı
/// Bu şema **geri dönüşü zordur**: bulutta veri oluştuktan sonra desen
/// değişirse mevcut tüm bağlantılar kırılır. Değiştirmeden önce göç
/// (migration) planı gerekir.
class CloudIds {
  CloudIds._();

  static const String classPrefix = 'cls';
  static const String studentPrefix = 'stu';

  /// Sınıfın bulut kimliği: `cls_{teacherUid}_{anahtar}`
  static String classId({
    required String teacherUid,
    required int localClassId,
  }) {
    _assertUid(teacherUid);
    return '${classPrefix}_${teacherUid}_${BulutAnahtarlari.sinif(teacherUid, localClassId)}';
  }

  /// Öğrencinin bulut kimliği: `stu_{teacherUid}_{anahtar}`
  ///
  /// Öğrenci sınıf öğretmeninin ağacında yaşar. Branş öğretmenleri aynı
  /// öğrenciye mesaj gönderebilir ancak öğrenci kaydının sahibi değildir.
  static String studentId({
    required String teacherUid,
    required int localStudentId,
  }) {
    _assertUid(teacherUid);
    return '${studentPrefix}_${teacherUid}_${BulutAnahtarlari.ogrenci(teacherUid, localStudentId)}';
  }

  /// Veli–öğrenci bağı doküman kimliği: `{parentUid}_{studentCloudId}`
  ///
  /// Kural dosyası `id.matches(request.auth.uid + '_.*')` ile velinin
  /// yalnızca kendi bağlarını okumasını sağlar. Deterministik olduğu için
  /// sorgu değil doğrudan `get()` yapılabilir — tek doküman okuması.
  static String parentLinkId({
    required String parentUid,
    required String studentCloudId,
  }) {
    _assertUid(parentUid);
    return '${parentUid}_$studentCloudId';
  }

  /// Velinin sınıf erişim kaydı: `{parentUid}_{classCloudId}`
  static String parentClassAccessId({
    required String parentUid,
    required String classCloudId,
  }) {
    _assertUid(parentUid);
    return '${parentUid}_$classCloudId';
  }

  /// Bulut sınıf kimliğinden sahibi öğretmenin UID'sini çıkarır.
  ///
  /// Desen bozuksa `null` döner — çağıran taraf bunu erişim reddi
  /// olarak değerlendirmelidir.
  static String? ownerUidOfClass(String classCloudId) =>
      _ownerUid(classCloudId, classPrefix);

  /// Bulut öğrenci kimliğinden sahibi öğretmenin UID'sini çıkarır.
  static String? ownerUidOfStudent(String studentCloudId) =>
      _ownerUid(studentCloudId, studentPrefix);

  /// Verilen öğretmen bu sınıfın sahibi mi?
  static bool teacherOwnsClass({
    required String teacherUid,
    required String classCloudId,
  }) =>
      teacherUid.isNotEmpty && ownerUidOfClass(classCloudId) == teacherUid;

  /// Yerel kimliği bulut kimliğinden geri okur (yalnızca sahibi cihazda anlamlı).
  ///
  /// Bilinmeyen anahtar `null` döner: yedeksiz yeniden kurulumda eski
  /// `stu_{uid}_43` bağı yeni 43 numaralı öğrenci sayılmaz.
  static int? localIdOf(String cloudId) {
    final parts = cloudId.split('_');
    if (parts.length != 3) return null;
    final sinifMi = parts[0] == classPrefix;
    if (!sinifMi && parts[0] != studentPrefix) return int.tryParse(parts.last);
    return BulutAnahtarlari.yerelKimlik(sinifMi: sinifMi, teacherUid: parts[1], anahtar: parts[2]);
  }

  /// Anahtar: eski sayısal (`43`) ya da rastgele (`r…`); harf ve rakam.
  static final RegExp _anahtarDeseni = RegExp(r'^[A-Za-z0-9]+$');

  static String? _ownerUid(String cloudId, String expectedPrefix) {
    final parts = cloudId.split('_');
    // Beklenen: [prefix, uid, anahtar] — UID'de alt çizgi bulunmaz.
    if (parts.length != 3) return null;
    if (parts[0] != expectedPrefix) return null;
    if (parts[1].isEmpty) return null;
    if (!_anahtarDeseni.hasMatch(parts[2])) return null;
    return parts[1];
  }

  /// Verilen kimlik gerçek bir Firebase UID mi?
  ///
  /// Firebase UID'leri alt çizgi içermez. Google girişi yapılmamışsa
  /// öğretmen profili `local_teacher` gibi yer tutucu bir kimlik taşır;
  /// bu kimlikle bulut yolu üretilirse sahiplik kontrolü sessizce yanlış
  /// sonuç verir.
  static bool isValidUid(String uid) =>
      uid.isNotEmpty && !uid.contains('_');

  /// Kimlik geçersizse geliştiriciyi uyarır.
  ///
  /// Eskiden `assert` ile ÇÖKERTİYORDU. Yer tutucu kimlikle (giriş
  /// yapılmamış öğretmen) bulut ekranı açıldığında uygulama kapanıyor ve
  /// kullanıcı sebebini anlamıyordu. Artık yalnızca loglanır; çağıran
  /// taraf [isValidUid] ile önden kontrol edip kullanıcıya anlamlı bir
  /// mesaj göstermelidir.
  static void _assertUid(String uid) {
    if (!isValidUid(uid)) {
      debugPrint(
        'CloudIds: geçersiz UID ("$uid"). Google girişi yapılmamış olabilir; '
        'bulut özellikleri bu kimlikle çalışmaz.',
      );
    }
  }
}
