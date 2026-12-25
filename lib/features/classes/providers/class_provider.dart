import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../data/models/class_model.dart';
import '../../../data/repositories/class_repository.dart';
import '../../../data/repositories/silinen_sinif_deposu.dart';

/// ClassRepository Provider
final classRepositoryProvider = Provider<ClassRepository>((ref) {
  return ClassRepository();
});

/// Sınıf Listesi State Notifier Provider
final classListProvider =
    StateNotifierProvider<ClassListNotifier, AsyncValue<List<ClassModel>>>((ref) {
  final repository = ref.watch(classRepositoryProvider);
  return ClassListNotifier(repository, silinenler: ref.watch(silinenSinifDeposuProvider));
});

/// Öğretmenin Aktif Rehberlik Sınıfı Provider'ı (Yoksa null döner)
final homeroomClassProvider = Provider<ClassModel?>((ref) {
  final classListAsync = ref.watch(classListProvider);
  return classListAsync.valueOrNull?.where((c) => c.isHomeroom).firstOrNull;
});

class ClassListNotifier extends StateNotifier<AsyncValue<List<ClassModel>>> {
  final ClassRepository _repository;
  final SilinenSinifDeposu _silinenler;

  ClassListNotifier(this._repository, {SilinenSinifDeposu? silinenler})
      : _silinenler = silinenler ?? SilinenSinifDeposu(),
        super(const AsyncValue.loading()) {
    loadClasses();
  }

  /// Tüm sınıfları veritabanından yükle
  ///
  /// Okuma sürerken sağlayıcı kapanabilir (hesap değişince
  /// `invalidate`, ekran kapanınca): bitince kapanmış nesneye yazılmaz.
  Future<void> loadClasses() async {
    try {
      state = const AsyncValue.loading();
      final classes = await _repository.getAllClasses();
      if (!mounted) return;
      state = AsyncValue.data(classes);
    } catch (e, st) {
      debugPrint('---------------- HATA DETAYI (ClassList.loadClasses) ----------------');
      debugPrint('Hata Mesajı : $e');
      debugPrint('Kod Satırı   : $st');
      debugPrint('--------------------------------------------------------------------');
      if (mounted) state = AsyncValue.error(e, st);
    }
  }

  /// Yeni sınıf ekle
  Future<bool> addClass({
    required String name,
    required String subject,
    required String academicYear,
    String? description,
    bool isHomeroom = false,
  }) async {
    try {
      final newClass = ClassModel(
        name: name,
        subject: subject,
        academicYear: academicYear,
        description: description,
        isHomeroom: isHomeroom,
      );

      await _repository.insertClass(newClass);
      await loadClasses(); // Listeyi yenile
      return true;
    } catch (e, st) {
      debugPrint('---------------- HATA DETAYI (ClassList.addClass) ----------------');
      debugPrint('Hata Mesajı : $e');
      debugPrint('Kod Satırı   : $st');
      debugPrint('------------------------------------------------------------------');
      return false;
    }
  }

  /// Sınıf güncelle
  Future<bool> updateClass({
    required int id,
    required String name,
    required String subject,
    required String academicYear,
    String? description,
    bool isHomeroom = false,
  }) async {
    try {
      final updatedClass = ClassModel(
        id: id,
        name: name,
        subject: subject,
        academicYear: academicYear,
        description: description,
        isHomeroom: isHomeroom,
      );

      await _repository.updateClass(updatedClass);
      await loadClasses();
      return true;
    } catch (e, st) {
      debugPrint('---------------- HATA DETAYI (ClassList.updateClass) ----------------');
      debugPrint('Hata Mesajı : $e');
      debugPrint('Kod Satırı   : $st');
      debugPrint('---------------------------------------------------------------------');
      return false;
    }
  }

  /// Bir sınıfı Rehberlik Sınıfı olarak ata
  Future<bool> setHomeroomClass(int classId) async {
    try {
      await _repository.setHomeroomClass(classId);
      await loadClasses();
      return true;
    } catch (e, st) {
      debugPrint('---------------- HATA DETAYI (ClassList.setHomeroomClass) ----------------');
      debugPrint('Hata Mesajı : $e');
      debugPrint('Kod Satırı   : $st');
      debugPrint('-------------------------------------------------------------------------');
      return false;
    }
  }

  /// Rehberlik sınıfı unvanını kaldır
  Future<bool> clearHomeroomClass(int classId) async {
    try {
      await _repository.clearHomeroomClass(classId);
      await loadClasses();
      return true;
    } catch (e, st) {
      debugPrint('---------------- HATA DETAYI (ClassList.clearHomeroomClass) ----------------');
      debugPrint('Hata Mesajı : $e');
      debugPrint('Kod Satırı   : $st');
      debugPrint('---------------------------------------------------------------------------');
      return false;
    }
  }

  /// Sınıf sil. Kopyası 30 gün saklanır, "Silinen sınıflar"dan geri
  /// alınabilir (Ö2, kullanıcı kararı 1 Aralık 2026).
  Future<bool> deleteClass(int id) async {
    try {
      await _silinenler.sinifiSil(id);
      await loadClasses();
      return true;
    } catch (e, st) {
      debugPrint('---------------- HATA DETAYI (ClassList.deleteClass) ----------------');
      debugPrint('Hata Mesajı : $e');
      debugPrint('Kod Satırı   : $st');
      debugPrint('--------------------------------------------------------------------');
      return false;
    }
  }

  /// Yıl Sonu Sınıfları Atlat (Örn: 5-A -> 6-A)
  ///
  /// [mezunlar]: mezun olan sınıflar atlatılmaz, adları olduğu gibi kalır
  /// (22 Aralık 2026 kararı; eskiden 8-A 9-A oluyordu).
  Future<bool> upgradeAllClasses({Set<int> mezunlar = const {}}) async {
    try {
      final currentClasses = state.valueOrNull ?? [];
      if (currentClasses.isEmpty) return true;

      for (var c in currentClasses) {
        // Mezunlar ve eski okul sınıfları (tayin) atlatılmaz.
        if (mezunlar.contains(c.id) || c.eskiOkulda) continue;
        // İlk sayıyı bul ve 1 artır
        final updatedName = c.name.replaceFirstMapped(RegExp(r'\d+'), (match) {
          // Taşan sayı (çok uzun rakam dizisi) adı olduğu gibi bırakır;
          // int.parse burada bütün atlatmayı yarıda kesiyordu.
          final num = int.tryParse(match.group(0)!);
          return num == null ? match.group(0)! : (num + 1).toString();
        });

        // Eğer isminde bir sayı varsa ve arttıysa veritabanını güncelle
        if (updatedName != c.name) {
          final updatedClass = ClassModel(
            id: c.id,
            name: updatedName,
            subject: c.subject,
            academicYear: c.academicYear,
            description: c.description,
            isHomeroom: c.isHomeroom,
          );
          await _repository.updateClass(updatedClass);
        }
      }

      await loadClasses(); // Tüm işlemler bitince listeyi yenile
      return true;
    } catch (e, st) {
      debugPrint('---------------- HATA DETAYI (ClassList.upgradeAllClasses) ----------------');
      debugPrint('Hata Mesajı : $e');
      debugPrint('Kod Satırı   : $st');
      debugPrint('-------------------------------------------------------------------------');
      return false;
    }
  }
}
