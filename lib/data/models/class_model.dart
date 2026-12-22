/// Sınıf Model Sınıfı (ClassModel)
class ClassModel {
  final int? id;
  final String name; // Örn: 10-A
  final String subject; // Örn: Matematik
  final String academicYear; // Örn: 2024-2025
  final String? description;
  final bool isHomeroom; // Öğretmenin Rehberlik / Şube Sınıfı mı?

  /// Tayinde eski okulda kalan sınıfın okulu (A4, 22 Aralık 2026); boşsa
  /// etkin sınıf. Eski okul sınıfı listede ayrı grupta durur, veli
  /// bölümü kapalıdır, atlatılmaz.
  ///
  /// [toMap]'e BİLEREK girmez: sınıf düzenlenip kaydedilince (ya da
  /// atlatılınca) bu alan sessizce silinmesin. Yalnız
  /// `ClassRepository.eskiOkulaAl` yazar.
  final String? eskiOkul;

  bool get eskiOkulda => (eskiOkul ?? '').isNotEmpty;

  const ClassModel({
    this.id,
    required this.name,
    required this.subject,
    required this.academicYear,
    this.description,
    this.isHomeroom = false,
    this.eskiOkul,
  });

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'name': name,
      'subject': subject,
      'academic_year': academicYear,
      'description': description,
      'is_homeroom': isHomeroom ? 1 : 0,
    };
  }

  factory ClassModel.fromMap(Map<String, dynamic> map) {
    return ClassModel(
      id: map['id'] as int?,
      name: map['name'] as String,
      subject: map['subject'] as String,
      academicYear: map['academic_year'] as String,
      description: map['description'] as String?,
      isHomeroom: (map['is_homeroom'] as int? ?? 0) == 1,
      eskiOkul: map['eski_okul'] as String?,
    );
  }

  ClassModel copyWith({
    int? id,
    String? name,
    String? subject,
    String? academicYear,
    String? description,
    bool? isHomeroom,
  }) {
    return ClassModel(
      id: id ?? this.id,
      name: name ?? this.name,
      subject: subject ?? this.subject,
      academicYear: academicYear ?? this.academicYear,
      description: description ?? this.description,
      isHomeroom: isHomeroom ?? this.isHomeroom,
      eskiOkul: eskiOkul,
    );
  }
}
