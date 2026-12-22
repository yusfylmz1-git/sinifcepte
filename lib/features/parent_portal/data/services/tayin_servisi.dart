import 'package:flutter/foundation.dart';

import '../../../../core/cloud/cloud_ids.dart';
import '../../../../data/repositories/class_repository.dart';
import '../../../../data/repositories/student_repository.dart';
import '../../../auth_profile/data/repositories/school_directory_repository.dart';
import '../repositories/cloud_communication_repository.dart';
import 'bekleyen_veli_isleri.dart';
import 'student_lifecycle_coordinator.dart';

/// Tayinin sonucu: öğretmene ne olduğunu söylemek için.
class TayinSonucu {
  const TayinSonucu({
    required this.sinif,
    required this.veli,
    required this.kadro,
    required this.bulutTamam,
    required this.kadroTamam,
    required this.dizinTamam,
  });

  /// Eski okulda kalan sınıf sayısı.
  final int sinif;

  /// Bağı kapanan veli sayısı.
  final int veli;

  /// Çıkılan kadro sayısı (başka öğretmenlerin sınıfları).
  final int kadro;

  final bool bulutTamam;
  final bool kadroTamam;
  final bool dizinTamam;

  bool get tamam => bulutTamam && kadroTamam && dizinTamam;
}

/// Tayin (H5, H6, H8; A4, 22 Aralık 2026): öğretmen başka okula atandı.
///
/// ## Neden
/// Okul değişince hiçbir şey olmuyordu: öğretmen eski okulun dizininde ve
/// başka öğretmenlerin kadrolarında kalıyor, eski sınıflarının ve kadroda
/// olduğu sınıfların velileri ona yazmaya devam ediyordu.
///
/// ## Kullanıcı kararları (22 Aralık 2026)
/// - Profilde okul değişince sorulur ("yalnız okul bilgisini düzelttim"
///   seçilebilir).
/// - Hangi sınıfların eski okulda kaldığını öğretmen tayin penceresinde
///   seçer (iki okulda görev, H6); sınıflara ayrıca okul bilgisi tutulmaz.
/// - Eski okul sınıfları telefonda ayrı grupta kalır; veli bölümü kapalı,
///   veriler açılır ve düzenlenebilir.
///
/// ## Adımlar
/// 1. Eski okul sınıflarının veli bağları ve kodları kapanır (veliye
///    "sınıf öğretmeni başka okula atandı").
/// 2. Sınıflar eski okul grubuna alınır (rehberlik unvanı düşer).
/// 3. Eski okulun kadrolarından çıkılır. Okulu yazılmamış eski odalar da
///    eski okul sayılır: tek okullu öğretmen için doğru olan budur; iki
///    okullu öğretmeni gerekirse sınıf öğretmeni yeniden ekler.
/// 4. Eski okulun dizin kaydı silinir.
///
/// Bir bulut adımı düşerse ötekiler yine yapılır; sonuç neyin
/// tamamlanmadığını söyler.
class TayinServisi {
  TayinServisi({
    required this.koordinator,
    required this.iletisim,
    SchoolDirectoryRepository? dizin,
    ClassRepository? siniflar,
    StudentRepository? ogrenciler,
    BekleyenVeliIsleri? bekleyen,
  })  : dizin = dizin ?? SchoolDirectoryRepository(),
        siniflar = siniflar ?? ClassRepository(),
        ogrenciler = ogrenciler ?? StudentRepository(),
        bekleyen = bekleyen ?? BekleyenVeliIsleri();

  final StudentLifecycleCoordinator koordinator;
  final CloudCommunicationRepository iletisim;
  final SchoolDirectoryRepository dizin;
  final ClassRepository siniflar;
  final StudentRepository ogrenciler;
  final BekleyenVeliIsleri bekleyen;

  Future<TayinSonucu> uygula({
    required List<int> eskiOkulSiniflari,
    required String eskiOkulId,
    required String eskiOkulAdi,
    required String uid,
  }) async {
    final ogrenciKimlikleri = <int>[];
    for (final id in eskiOkulSiniflari) {
      for (final o in await ogrenciler.getStudentsByClassId(id)) {
        if (o.id != null) ogrenciKimlikleri.add(o.id!);
      }
    }

    var veli = 0;
    var bulutTamam = true;
    if (ogrenciKimlikleri.isNotEmpty) {
      final s = await koordinator.handleTeacherReassignment(studentIds: ogrenciKimlikleri, teacherUid: uid);
      veli = s.affectedParents;
      bulutTamam = s.cloudSynced;
    }

    await siniflar.eskiOkulaAl(eskiOkulSiniflari, eskiOkulAdi);

    var kadro = 0;
    var kadroTamam = true;
    var dizinTamam = true;
    if (CloudIds.isValidUid(uid)) {
      try {
        // Sunucudan: önbellek internetsizken boş dönüp "kadro yok" derdi (A5).
        for (final k in await iletisim.fetchMyStaffClasses(uid, sunucudan: true)) {
          if (k.schoolId.isNotEmpty && k.schoolId != eskiOkulId) continue;
          if (await iletisim.kadrodanCik(classCloudId: k.classCloudId, teacherUid: uid)) {
            kadro++;
          } else {
            kadroTamam = false;
          }
        }
      } catch (e) {
        debugPrint('Tayin: kadro sınıfları okunamadı ($e)');
        kadroTamam = false;
      }
      if (eskiOkulId.isNotEmpty) {
        dizinTamam = await dizin.unregisterTeacher(teacherUid: uid, schoolId: eskiOkulId);
      }
      // Kadro ya da dizin adımı düştüyse iş saklanır, internet gelince
      // yeniden denenir (A5). Veli bağlarını koordinatör kendisi saklar.
      if (!kadroTamam || !dizinTamam) {
        await bekleyen.tayinEkle(uid: uid, eskiOkulId: eskiOkulId);
      }
    }

    debugPrint('TESHIS tayin: sinif=${eskiOkulSiniflari.length} veli=$veli kadro=$kadro '
        'bulut=$bulutTamam kadroTamam=$kadroTamam dizin=$dizinTamam');
    return TayinSonucu(
      sinif: eskiOkulSiniflari.length,
      veli: veli,
      kadro: kadro,
      bulutTamam: bulutTamam,
      kadroTamam: kadroTamam,
      dizinTamam: dizinTamam,
    );
  }
}
