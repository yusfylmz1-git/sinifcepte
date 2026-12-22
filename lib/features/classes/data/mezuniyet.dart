import '../../../core/utils/input_sanitizer.dart';
import '../../../core/utils/turkish_text.dart';
import '../../../data/models/class_model.dart';

/// Okul türünün son sınıfı: ilkokul 4, ortaokul 8, lise 12.
///
/// Yıl sonu "Sınıfları Atlat"ta bu sınıflar mezun sayılıp işaretli gelir
/// (22 Aralık 2026 kararı). Tür bilinmiyorsa `null`: hiçbiri işaretli
/// gelmez, öğretmen kendisi seçer. Birleştirilmiş okullarda (ilk-ortaokul)
/// tür ortaokul yazar; 4. sınıf mezun sayılmaz, doğru olan da budur.
int? mezuniyetSinifi(String? okulTuru) {
  final t = trFold(okulTuru ?? '');
  if (t.isEmpty) return null;
  if (t.contains('ilkokul')) return 4;
  if (t.contains('ortaokul')) return 8;
  if (t.contains('lise') || t.contains('imam hatip') || t.contains('mesleki') || t.contains('teknik')) {
    return 12;
  }
  return null;
}

/// Sınıfın düzeyi ("8-A" → 8); yoksa `null`.
int? sinifDuzeyi(ClassModel sinif) {
  final ham = InputSanitizer.extractGradeLevel(sinif.name);
  return ham == null ? null : int.tryParse(ham);
}

/// Atlatma penceresinde baştan işaretli gelecek mezun sınıflar.
Set<int> varsayilanMezunlar(List<ClassModel> siniflar, String? okulTuru) {
  final son = mezuniyetSinifi(okulTuru);
  if (son == null) return {};
  return {
    for (final s in siniflar)
      if (s.id != null && sinifDuzeyi(s) == son) s.id!,
  };
}
