import 'dart:convert';
import '../../../../core/utils/turkish_text.dart';

/// Haftalık tekrarı elenmiş tekil kazanım (BEP tohumu vb.).
class UniqueOutcomeHit {
  final String code;
  final String description;
  final String unitTitle;
  final String subjectCode;
  final String subjectName;
  final List<String> steps;
  final String values;

  const UniqueOutcomeHit({
    required this.code,
    required this.description,
    required this.unitTitle,
    required this.subjectCode,
    required this.subjectName,
    this.steps = const [],
    this.values = '',
  });

  /// Kod açıklamada yoksa öne eklenir; varsa tekrar yazılmaz.
  String get label {
    if (code.isEmpty) return description;
    final d = description.trim();
    // denetim: turkce-buyuk — kazanım kodu karşılaştırması, iki taraf aynı dönüşüm
    if (d.toUpperCase().startsWith(code.toUpperCase())) return d;
    return '$code  $d';
  }
}

/// Haftalık tekrarları eleyerek BEP tohum listesi üretir.
///
/// Aynı kazanım 3 hafta sürebilir; kod (veya metin) bir kez çıkar.
/// `outcome_description` çoğu satırda kodu tekrarlar — o önek silinir.
List<UniqueOutcomeHit> uniqueOutcomeHits(
  Iterable<Map<String, dynamic>> raw, {
  int limit = 40,
}) {
  final seen = <String>{};
  final out = <UniqueOutcomeHit>[];
  for (final m in raw) {
    if (_isNonInstructionalWeek(m)) continue;
    final unitTitle = m['unit_title'] as String? ?? '';
    final subjectCode = m['subject_code'] as String? ?? '';
    final subjectName = m['subject_name'] as String? ?? '';

    for (final seed in _outcomeSeeds(m)) {
      final textKey = 't:${_foldOutcome(seed.text)}';
      final codeKey = seed.code.isNotEmpty ? 'c:${seed.code}' : textKey;
      if (seen.contains(codeKey) || seen.contains(textKey)) continue;
      seen.add(codeKey);
      seen.add(textKey);
      out.add(UniqueOutcomeHit(
        code: seed.code,
        description: seed.text,
        unitTitle: unitTitle,
        subjectCode: subjectCode,
        subjectName: subjectName,
        steps: seed.steps,
        values: (m['maarif_values'] as String?)?.trim() ?? '',
      ));
      if (out.length >= limit) return out;
    }
  }
  return out;
}

Iterable<({String code, String text, List<String> steps})> _outcomeSeeds(
  Map<String, dynamic> m,
) sync* {
  final rawParts = m['outcome_parts'];
  final parts = rawParts is String
      ? OutcomePart.listFromDbText(rawParts)
      : OutcomePart.listFromJson(rawParts);
  if (parts.isNotEmpty) {
    for (final p in parts) {
      final code = normalizeOutcomeCode(p.code ?? '');
      final raw = p.text.trim().isNotEmpty
          ? p.text
          : (p.steps.isNotEmpty ? p.steps.first : '');
      final text = _cleanOutcomeText(raw, code);
      if (text.isNotEmpty) {
        yield (code: code, text: text, steps: p.steps);
      }
    }
    return;
  }
  final code = normalizeOutcomeCode((m['outcome_code'] as String?) ?? '');
  final text = _cleanOutcomeText((m['outcome_description'] as String?) ?? '', code);
  if (text.isNotEmpty) yield (code: code, text: text, steps: const []);
}

/// OTP, sosyal etkinlik ve tatil haftası BEP kazanımı değildir.
bool _isNonInstructionalWeek(Map<String, dynamic> m) {
  if ((m['is_holiday_week'] as int? ?? 0) == 1) return true;
  if ((m['is_otp_week'] as int? ?? 0) == 1) return true;
  if ((m['is_social_event_week'] as int? ?? 0) == 1) return true;
  final blob = trFold([
    m['unit_title'],
    m['topic_title'],
    m['outcome_description'],
    m['holiday_note'],
  ].whereType<String>().join(' '));
  const markers = [
    'okul temelli',
    'sosyal etkinlik',
    'yaz tatili',
    'ara tatil',
    'yarıyıl tatili',
    'yariyil tatili',
    'resmî tatil',
    'resmi tatil',
    'bayram tatili',
    'dinlenme dönemi',
    'dinlenme donemi',
  ];
  for (final k in markers) {
    if (blob.contains(trFold(k))) return true;
  }
  return false;
}

String normalizeOutcomeCode(String raw) {
  // denetim: turkce-buyuk — kazanım kodu (T.D.5.3), ASCII
  return raw.trim().toUpperCase().replaceAll(RegExp(r'\.+$'), '');
}

String _foldOutcome(String raw) =>
    trFold(raw).replaceAll(RegExp(r'\s+'), ' ').trim();

/// "MAT.5.1.1. Sayıları okur | a) ..." → "Sayıları okur"
String _cleanOutcomeText(String raw, String code) {
  var t = raw.trim();
  if (t.isEmpty) return '';
  if (code.isNotEmpty) {
    final escaped = RegExp.escape(code);
    t = t.replaceFirst(RegExp('^$escaped\\.\\s*', caseSensitive: false), '');
    t = t.replaceFirst(RegExp('^$escaped\\s+', caseSensitive: false), '');
  }
  t = t.replaceFirst(RegExp(r'^[A-ZÇĞİÖŞÜ]{2,10}\.[\dA-Z.]+\.?\s*'), '');
  final pipe = t.indexOf(' |');
  if (pipe > 8) t = t.substring(0, pipe);
  t = t.replaceAll(RegExp(r'\s+'), ' ').replaceAll(RegExp(r'\|+\s*$'), '').trim();
  return t;
}

/// SınıfCepte - Müfredat Haftalık Konu ve Kazanım Veri Modeli
class CurriculumOutcomeModel {
  final int? id;
  final String docId;
  final int gradeLevel; // 1 to 12
  final String subjectCode; // Örn: "BILISIM", "MAT", "FEN", "TURKCE"
  final String subjectName; // Örn: "Bilişim Teknolojileri ve Yazılım", "Matematik"
  /// Okul türü: "Anadolu Lisesi", "Fen Lisesi" veya boş.
  ///
  /// KAYNAK BİLGİSİ DEĞİL. Önce bu alan üç işi birden yapıyordu
  /// (kaynak, okul türü, "bilinmiyor" için "MEB Yayınları") ve Maarif
  /// rozetinin yanlış basılmasına yol açıyordu. Kaynak artık
  /// [sourcePortal] ve [sourceProgram] alanlarında.
  final String publisher;

  /// Verinin geldiği MEB sitesi: 'tymm' | 'dogm' | ''.
  ///
  /// İkisi de resmî MEB yayını, farklı genel müdürlük: TYMM genel
  /// dersleri, DÖGM imam hatip ve din derslerini yayımlıyor.
  final String sourcePortal;

  /// Öğretim programı: 'maarif' | 'legacy' | ''.
  ///
  /// Excel sütun başlığından ölçülür, tahmin edilmez:
  ///   "ÖĞRENME ÇIKTILARI VE SÜREÇ BİLEŞENLERİ" -> maarif
  ///   "KAZANIM" + "KAZANIM AÇIKLAMASI"         -> legacy
  final String sourceProgram;
  final String fullTitle; // Örn: "5. Sınıf - Bilişim Teknolojileri ve Yazılım - TYMM (Maarif Modeli)"
  final String category; // 'core', 'elective', 'course', 'iho', 'harezmi'
  final int weekNumber; // 1 to 39 (Takvim Sırası)
  final int? teachingWeekNumber; // 1 to 36 (Ders Sırası)
  final String unitTitle; // Örn: "Bilişim Teknolojilerinin Sınıflandırılması"
  final String topicTitle; // Örn: "Bilişim Teknolojilerinin Sınıflandırılması"
  final String? outcomeCode; // Örn: "BTY.5.1.1"
  final String outcomeDescription; // Kazanım açıklaması

  /// Haftanın kazanımları, koda göre ayrıştırılmış hâlde.
  ///
  /// MEB planlarında bir haftaya birden fazla kazanım düşebiliyor
  /// (ör. MAT.5.1.2 ve MAT.5.1.3 aynı hafta). Düz metin olarak
  /// gösterilince hangi "a) b) c)" maddesinin hangi kazanıma ait olduğu
  /// anlaşılmıyordu; bu liste her kazanımı ayrı blok yapar.
  final List<OutcomePart> outcomeParts;

  /// OTP / sosyal etkinlik haftaları için branşa uygun örnek etkinlikler.
  ///
  /// MEB bu haftalarda içerik belirlemez; ne yapılacağına zümre karar
  /// verir. Bunlar resmî kazanım DEĞİL, öğretmene fikir vermek için
  /// hazırlanmış önerilerdir ve kartta öyle etiketlenir.
  final List<String> suggestedActivities;

  /// Aynı kazanım birden çok hafta sürüyorsa: kaçıncı hafta / toplam.
  ///
  /// MEB planlarında bir kazanım 2-5 hafta sürebiliyor ve o haftaların
  /// metni birebir aynı oluyor. Bu bir veri hatası değil, planın gereği;
  /// kart "3 haftalık kazanımın 2. haftası" diyerek bunu görünür kılar.
  final int? spanIndex;
  final int? spanTotal;

  /// MEB'in öğretim programı PDF'inde bu kazanım için yazdığı ders
  /// anlatımı ("Öğrenme-Öğretme Uygulamaları").
  ///
  /// Bizim ürettiğimiz [maarifSummary] alanından farklı olarak RESMÎ
  /// metindir; kartta kaynağı belirtilerek gösterilir.
  final String? officialActivity;

  /// Haftalık dağılım MEB tarafından yayımlanmadı mı?
  ///
  /// Seçmeli derslerde MEB taslak yıllık plan yayımlamıyor; kazanımlar
  /// öğretim programından alınıp haftalara EŞİT dağıtılıyor. Kazanımın
  /// kendisi resmîdir, yalnızca hangi hafta işleneceği tahmindir.
  final bool isEstimatedSchedule;
  final String academicYear; // "2026-2027"
  final bool isHolidayWeek;
  final String? holidayNote;
  final String? dateRangeStr;
  final bool isFavorite;

  /// Boru hattının ürettiği ham OTP bayrağı (bkz. [isOtpWeek]).
  final bool isOtpWeekFlag;

  /// Boru hattının ürettiği ham sosyal etkinlik bayrağı (bkz. [isSocialEventWeek]).
  final bool isSocialEventWeekFlag;
  final String? maarifSummary; // Maarif Modeli Ders Özeti & Pedagojik İpucu
  final String? maarifValues; // Erdem-Değer-Eylem
  final String? maarifSkills; // Alan ve Kavramsal Beceriler (KB/AB/SDB)
  final String? differentiation; // Zenginleştirme / Destekleme İpuçları

  /// MEB yıllık planının o haftaya yazdığı sütunlar (paket 10):
  /// `lessonHours` ("3+(2)*"), `assessment`, `specialDays`, `hasOtpNote`
  /// (kazanımla birlikte OTP), `calendarNotes` (bayram şeridi),
  /// `isPlaceholder` (MEB o haftaya içerik yazmamış), `isContinuation`,
  /// `sourceFile` / `sourceSheet`. Önce ders saati elle tutulan tablodan
  /// tahmin ediliyordu; MEB planı haftaya özgü saati ("2+(1)*") veriyor.
  final Map<String, dynamic> planMeta;

  /// MEB planındaki haftalık ders saati metni; yoksa null.
  String? get lessonHours => _metinOrNull(planMeta['lessonHours']);

  /// MEB planının ölçme-değerlendirme sütunu; yoksa null.
  String? get assessment => _metinOrNull(planMeta['assessment']);

  /// MEB planının belirli gün ve haftalar sütunu; yoksa null.
  String? get specialDays => _metinOrNull(planMeta['specialDays']);

  /// Haftanın bir bölümü okul temelli planlamaya ayrılmış (kazanımla birlikte).
  bool get hasOtpNote => planMeta['hasOtpNote'] == true;

  /// MEB o haftaya içerik yazmamış; plan boş basılır, uydurulmaz.
  bool get isPlaceholder => planMeta['isPlaceholder'] == true;

  const CurriculumOutcomeModel({
    this.id,
    required this.docId,
    required this.gradeLevel,
    required this.subjectCode,
    required this.subjectName,
    this.publisher = '',
    this.sourcePortal = '',
    this.sourceProgram = '',
    this.fullTitle = '',
    this.category = 'core',
    required this.weekNumber,
    this.teachingWeekNumber,
    required this.unitTitle,
    required this.topicTitle,
    this.outcomeCode,
    required this.outcomeDescription,
    this.outcomeParts = const [],
    this.suggestedActivities = const [],
    this.spanIndex,
    this.spanTotal,
    this.officialActivity,
    this.isEstimatedSchedule = false,
    // denetim: zaman-bombasi — kazanım paketinin yılı; paket her satırda
    // yılı taşır, alan mantıkta okunmaz (yalnız etiket).
    this.academicYear = '2026-2027',
    this.isHolidayWeek = false,
    this.holidayNote,
    this.dateRangeStr,
    this.isFavorite = false,
    this.isOtpWeekFlag = false,
    this.isSocialEventWeekFlag = false,
    this.maarifSummary,
    this.maarifValues,
    this.maarifSkills,
    this.differentiation,
    this.planMeta = const {},
  });

  CurriculumOutcomeModel copyWith({
    int? id,
    String? docId,
    int? gradeLevel,
    String? subjectCode,
    String? subjectName,
    String? publisher,
    String? sourcePortal,
    String? sourceProgram,
    String? fullTitle,
    String? category,
    int? weekNumber,
    int? teachingWeekNumber,
    String? unitTitle,
    String? topicTitle,
    String? outcomeCode,
    String? outcomeDescription,
    List<OutcomePart>? outcomeParts,
    List<String>? suggestedActivities,
    int? spanIndex,
    int? spanTotal,
    String? officialActivity,
    bool? isEstimatedSchedule,
    String? academicYear,
    bool? isHolidayWeek,
    String? holidayNote,
    String? dateRangeStr,
    bool? isFavorite,
    bool? isOtpWeekFlag,
    bool? isSocialEventWeekFlag,
    String? maarifSummary,
    String? maarifValues,
    String? maarifSkills,
    String? differentiation,
    Map<String, dynamic>? planMeta,
  }) {
    return CurriculumOutcomeModel(
      id: id ?? this.id,
      docId: docId ?? this.docId,
      gradeLevel: gradeLevel ?? this.gradeLevel,
      subjectCode: subjectCode ?? this.subjectCode,
      subjectName: subjectName ?? this.subjectName,
      publisher: publisher ?? this.publisher,
      sourcePortal: sourcePortal ?? this.sourcePortal,
      sourceProgram: sourceProgram ?? this.sourceProgram,
      fullTitle: fullTitle ?? this.fullTitle,
      category: category ?? this.category,
      weekNumber: weekNumber ?? this.weekNumber,
      teachingWeekNumber: teachingWeekNumber ?? this.teachingWeekNumber,
      unitTitle: unitTitle ?? this.unitTitle,
      topicTitle: topicTitle ?? this.topicTitle,
      outcomeCode: outcomeCode ?? this.outcomeCode,
      outcomeDescription: outcomeDescription ?? this.outcomeDescription,
      outcomeParts: outcomeParts ?? this.outcomeParts,
      suggestedActivities: suggestedActivities ?? this.suggestedActivities,
      spanIndex: spanIndex ?? this.spanIndex,
      spanTotal: spanTotal ?? this.spanTotal,
      officialActivity: officialActivity ?? this.officialActivity,
      isEstimatedSchedule: isEstimatedSchedule ?? this.isEstimatedSchedule,
      academicYear: academicYear ?? this.academicYear,
      isHolidayWeek: isHolidayWeek ?? this.isHolidayWeek,
      holidayNote: holidayNote ?? this.holidayNote,
      dateRangeStr: dateRangeStr ?? this.dateRangeStr,
      isFavorite: isFavorite ?? this.isFavorite,
      isOtpWeekFlag: isOtpWeekFlag ?? this.isOtpWeekFlag,
      isSocialEventWeekFlag: isSocialEventWeekFlag ?? this.isSocialEventWeekFlag,
      maarifSummary: maarifSummary ?? this.maarifSummary,
      maarifValues: maarifValues ?? this.maarifValues,
      maarifSkills: maarifSkills ?? this.maarifSkills,
      differentiation: differentiation ?? this.differentiation,
      planMeta: planMeta ?? this.planMeta,
    );
  }

  factory CurriculumOutcomeModel.fromMap(Map<String, dynamic> map) {
    return CurriculumOutcomeModel(
      id: map['id'] as int?,
      docId: map['doc_id'] as String? ?? '',
      gradeLevel: map['grade_level'] as int? ?? 5,
      subjectCode: map['subject_code'] as String? ?? 'GENEL',
      subjectName: map['subject_name'] as String? ?? 'Genel Ders',
      publisher: map['publisher'] as String? ?? '',
      sourcePortal: map['source_portal'] as String? ?? '',
      sourceProgram: map['source_program'] as String? ?? '',
      fullTitle: map['full_title'] as String? ?? '',
      category: map['category'] as String? ?? 'core',
      weekNumber: map['week_number'] as int? ?? 1,
      teachingWeekNumber: map['teaching_week_number'] as int?,
      unitTitle: map['unit_title'] as String? ?? '',
      topicTitle: map['topic_title'] as String? ?? '',
      outcomeCode: map['outcome_code'] as String?,
      outcomeDescription: map['outcome_description'] as String? ?? '',
      outcomeParts: OutcomePart.listFromDbText(map['outcome_parts'] as String?),
      suggestedActivities:
          _stringListFromDbText(map['suggested_activities'] as String?),
      spanIndex: map['span_index'] as int?,
      spanTotal: map['span_total'] as int?,
      officialActivity: map['official_activity'] as String?,
      isEstimatedSchedule: (map['is_estimated_schedule'] as int? ?? 0) == 1,
      // denetim: zaman-bombasi — aynı gerekçe (paket yılı, yalnız etiket)
      academicYear: map['academic_year'] as String? ?? '2026-2027',
      isHolidayWeek: (map['is_holiday_week'] as int? ?? 0) == 1,
      holidayNote: map['holiday_note'] as String?,
      dateRangeStr: map['date_range_str'] as String?,
      isFavorite: (map['is_favorite'] as int? ?? 0) == 1,
      isOtpWeekFlag: (map['is_otp_week'] as int? ?? 0) == 1,
      isSocialEventWeekFlag: (map['is_social_event_week'] as int? ?? 0) == 1,
      maarifSummary: map['maarif_summary'] as String?,
      maarifValues: map['maarif_values'] as String?,
      maarifSkills: map['maarif_skills'] as String?,
      differentiation: map['differentiation'] as String?,
      planMeta: _mapFromDbText(map['plan_meta'] as String?),
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'doc_id': docId,
      'grade_level': gradeLevel,
      'subject_code': subjectCode,
      'subject_name': subjectName,
      'publisher': publisher,
      'full_title': fullTitle,
      'category': category,
      'week_number': weekNumber,
      'teaching_week_number': teachingWeekNumber,
      'unit_title': unitTitle,
      'topic_title': topicTitle,
      'outcome_code': outcomeCode,
      'outcome_description': outcomeDescription,
      'outcome_parts': OutcomePart.listToDbText(outcomeParts),
      'suggested_activities': suggestedActivities.isEmpty
          ? null
          : jsonEncode(suggestedActivities),
      'span_index': spanIndex,
      'span_total': spanTotal,
      'official_activity': officialActivity,
      'is_estimated_schedule': isEstimatedSchedule ? 1 : 0,
      'is_maarif': isMaarif ? 1 : 0,
      'source_portal': sourcePortal,
      'source_program': sourceProgram,
      'academic_year': academicYear,
      'is_holiday_week': isHolidayWeek ? 1 : 0,
      'is_otp_week': isOtpWeekFlag ? 1 : 0,
      'is_social_event_week': isSocialEventWeekFlag ? 1 : 0,
      'holiday_note': holidayNote,
      'date_range_str': dateRangeStr,
      'maarif_summary': maarifSummary,
      'maarif_values': maarifValues,
      'maarif_skills': maarifSkills,
      'differentiation': differentiation,
      'plan_meta': planMeta.isEmpty ? null : jsonEncode(planMeta),
    };
  }

  factory CurriculumOutcomeModel.fromJson(Map<String, dynamic> json) {
    String? formattedRange;
    if (json['dateRange'] is Map) {
      formattedRange = (json['dateRange'] as Map)['formatted'] as String?;
    }

    return CurriculumOutcomeModel(
      docId: json['id'] as String? ?? '',
      gradeLevel: json['gradeLevel'] as int? ?? 5,
      subjectCode: json['subjectCode'] as String? ?? 'GENEL',
      subjectName: json['subjectName'] as String? ?? 'Genel Ders',
      publisher: json['publisher'] as String? ?? '',
      sourcePortal: json['sourcePortal'] as String? ?? '',
      sourceProgram: json['sourceProgram'] as String? ?? '',
      fullTitle: json['fullTitle'] as String? ?? '',
      category: json['category'] as String? ?? 'core',
      weekNumber: json['weekNumber'] as int? ?? 1,
      teachingWeekNumber: json['teachingWeekNumber'] as int?,
      unitTitle: json['unitTitle'] as String? ?? '',
      topicTitle: json['topicTitle'] as String? ?? '',
      outcomeCode: json['outcomeCode'] as String?,
      outcomeDescription: json['outcomeDescription'] as String? ?? '',
      outcomeParts: OutcomePart.listFromJson(json['outcomeParts']),
      suggestedActivities: _stringListFromJson(json['suggestedActivities']),
      spanIndex: json['spanIndex'] as int?,
      spanTotal: json['spanTotal'] as int?,
      officialActivity: json['officialActivity'] as String?,
      isEstimatedSchedule: json['isEstimatedSchedule'] as bool? ?? false,
      // denetim: zaman-bombasi — aynı gerekçe (paket yılı, yalnız etiket)
      academicYear: json['academicYear'] as String? ?? '2026-2027',
      isHolidayWeek: json['isHolidayWeek'] as bool? ?? false,
      isOtpWeekFlag: json['isOtpWeek'] as bool? ?? false,
      isSocialEventWeekFlag: json['isSocialEventWeek'] as bool? ?? false,
      holidayNote: json['holidayNote'] as String?,
      dateRangeStr: formattedRange ?? (json['dateRangeStr'] as String?),
      maarifSummary: json['maarifSummary'] as String?,
      maarifValues: json['maarifValues'] as String?,
      maarifSkills: json['maarifSkills'] as String?,
      differentiation: json['differentiation'] as String?,
      planMeta: {
        for (final k in planMetaKeys)
          if (json[k] != null && json[k] != false && json[k] != '') k: json[k],
      },
    );
  }

  /// Paket kaydından `planMeta`ya taşınan alanlar (scripts/maarif/build_curriculum.py).
  static const planMetaKeys = <String>[
    'lessonHours', 'assessment', 'specialDays', 'hasOtpNote', 'calendarNotes',
    'isPlaceholder', 'isContinuation', 'sourceFile', 'sourceSheet',
  ];

  Map<String, dynamic> toJson() {
    return {
      'id': docId,
      'gradeLevel': gradeLevel,
      'subjectCode': subjectCode,
      'subjectName': subjectName,
      'publisher': publisher,
      'sourcePortal': sourcePortal,
      'sourceProgram': sourceProgram,
      'fullTitle': fullTitle,
      'category': category,
      'weekNumber': weekNumber,
      'teachingWeekNumber': teachingWeekNumber,
      'unitTitle': unitTitle,
      'topicTitle': topicTitle,
      'outcomeCode': outcomeCode,
      'outcomeDescription': outcomeDescription,
      'outcomeParts': outcomeParts.map((p) => p.toJson()).toList(),
      'suggestedActivities': suggestedActivities,
      'spanIndex': spanIndex,
      'spanTotal': spanTotal,
      'officialActivity': officialActivity,
      'isEstimatedSchedule': isEstimatedSchedule,
      'academicYear': academicYear,
      'isHolidayWeek': isHolidayWeek,
      'isOtpWeek': isOtpWeek,
      'isSocialEventWeek': isSocialEventWeek,
      'holidayNote': holidayNote,
      'dateRangeStr': dateRangeStr,
      'maarifSummary': maarifSummary,
      'maarifValues': maarifValues,
      'maarifSkills': maarifSkills,
      'differentiation': differentiation,
      ...planMeta,
    };
  }

  /// Güncel öğretim programına (Maarif Modeli) göre mi?
  ///
  /// Önce METİN ARAMASIYLA karar veriliyordu: publisher veya başlıkta
  /// "maarif"/"tymm" geçiyor mu. Ölçüm: 89 ders rozet alması
  /// gerekirken almıyor, 2 ders yanlış alıyordu — çünkü publisher
  /// hem kaynağı hem okul türünü taşıyordu ve bulunamayınca
  /// "MEB Yayınları" yazılıyordu.
  ///
  /// Artık kaynak veriden geliyor ve Excel sütun başlığından
  /// ölçülüyor. MEB aynı dosyada iki programı birden yayımlıyor
  /// (Fen Bilimleri 3 Maarif, 4 eski program), bu yüzden kademeden
  /// çıkarım da yeterli değil.
  bool get isMaarif => sourceProgram == 'maarif';

  /// Kaynağın okunabilir adı — öğretmene detayda gösterilir.
  String get sourceLabel => switch (sourcePortal) {
        'tymm' => 'MEB TYMM',
        'dogm' => 'MEB DÖGM',
        _ => '',
      };

  /// Okul Temelli Planlama (OTP) Haftası mı?
  ///
  /// Hafta numarası MEB'in her yıl tebliğle belirlediği takvime göre değişir;
  /// bu yüzden karar verinin kendi bayrağıyla verilir. 8/17/29 gibi sabit
  /// hafta numaraları takvim kaydığında yanlış etiket üretiyordu.
  bool get isOtpWeek =>
      isOtpWeekFlag ||
      trFold(topicTitle).contains('okul temelli') ||
      trFold(unitTitle).contains('okul temelli') ||
      trFold(outcomeDescription).contains('okul temelli');

  /// Dönem Sonu MEB Sosyal Etkinlikler Haftası mı?
  bool get isSocialEventWeek =>
      isSocialEventWeekFlag ||
      trFold(topicTitle).contains('sosyal etkinlik') ||
      trFold(unitTitle).contains('sosyal etkinlik') ||
      trFold(outcomeDescription).contains('sosyal etkinlik');
}


/// Tek bir kazanım: kodu, açıklaması ve süreç bileşenleri.
class OutcomePart {
  const OutcomePart({
    this.code,
    this.text = '',
    this.steps = const [],
    this.lead,
    this.explanation,
    this.groupTitle,
    this.programTitle,
    this.skill,
    this.programRef,
    this.explanationRef,
  });

  /// Kazanım kodu (ör. "MAT.5.1.2"). Kaynakta kod yoksa null olabilir.
  final String? code;

  /// Kazanımın kendi açıklaması.
  final String text;

  /// "a) ... b) ..." biçimindeki süreç bileşenleri.
  final List<String> steps;

  /// İlk kazanımdan önce gelen ünite/konu başlığı (yalnızca ilk blokta).
  final String? lead;

  /// MEB planının "KAZANIM AÇIKLAMASI" metni (eski programlar) ya da
  /// maddeden önceki harfsiz cümle.
  ///
  /// 7 Kasım 2026'ya kadar bu alan modelde YOKTU: paket taşısa bile
  /// tohumlama `fromJson -> toMap` zincirinde sessizce düşüyordu.
  final String? explanation;

  /// MEB'in grup başlığı: "OKUMA (METNİ ANLAMA VE ÇÖZÜMLEME) KAZANIMLARI"
  /// (TDE 12), "ARP.6.1.1. DİNLEME/İZLEME-ANLAMLANDIRMA" (Arapça).
  final String? groupTitle;

  /// Programdaki resmî kazanım adı; kazanım metni temaya özgü cümleyse
  /// (TDE: "TDE4.4. Süreci Değerlendirebilme").
  final String? programTitle;

  /// Türkçe beceri alanı ("Dinleme/İzleme", "Okuma"…).
  final String? skill;

  /// Kazanım planda yazılı değil, programdan açıldı ("EK 6"): MEB planı
  /// "C.1.2-C.1.17 kazanım ve açıklamaları için bkz. EK 6" diyor.
  final String? programRef;

  /// Kazanım planda, açıklaması programdan alındı ("EK 2").
  final String? explanationRef;

  bool get isEmpty => (code == null || code!.isEmpty) &&
      text.trim().isEmpty && steps.isEmpty;

  factory OutcomePart.fromJson(Map<String, dynamic> json) {
    final rawSteps = json['steps'];
    String? metin(String anahtar) {
      final v = json[anahtar];
      if (v is! String) return null;
      final t = v.trim();
      return t.isEmpty ? null : t;
    }

    return OutcomePart(
      code: json['code'] as String?,
      text: json['text'] as String? ?? '',
      steps: rawSteps is List
          ? rawSteps.map((e) => e.toString()).toList()
          : const [],
      lead: json['lead'] as String?,
      explanation: metin('explanation'),
      groupTitle: metin('groupTitle'),
      programTitle: metin('programTitle'),
      skill: metin('skill'),
      programRef: metin('programRef'),
      explanationRef: metin('explanationRef'),
    );
  }

  Map<String, dynamic> toJson() => {
        'code': code,
        'text': text,
        'steps': steps,
        if (lead != null) 'lead': lead,
        if (explanation != null) 'explanation': explanation,
        if (groupTitle != null) 'groupTitle': groupTitle,
        if (programTitle != null) 'programTitle': programTitle,
        if (skill != null) 'skill': skill,
        if (programRef != null) 'programRef': programRef,
        if (explanationRef != null) 'explanationRef': explanationRef,
      };

  static List<OutcomePart> listFromJson(Object? raw) {
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((e) => OutcomePart.fromJson(Map<String, dynamic>.from(e)))
        .where((p) => !p.isEmpty)
        .toList();
  }

  /// SQLite'ta tek sütunda JSON metni olarak saklanır.
  static List<OutcomePart> listFromDbText(String? text) {
    if (text == null || text.trim().isEmpty) return const [];
    try {
      return listFromJson(jsonDecode(text));
    } catch (_) {
      return const [];
    }
  }

  static String? listToDbText(List<OutcomePart> parts) {
    if (parts.isEmpty) return null;
    return jsonEncode(parts.map((p) => p.toJson()).toList());
  }
}


/// JSON'dan metin listesi okur; biçim beklenmedikse boş liste döner.
List<String> _stringListFromJson(Object? raw) {
  if (raw is! List) return const [];
  return raw.map((e) => e.toString()).where((e) => e.trim().isNotEmpty).toList();
}

/// SQLite'ta JSON metni olarak saklanan listeyi çözer.
String? _metinOrNull(Object? v) {
  if (v == null) return null;
  final t = v.toString().trim();
  return t.isEmpty ? null : t;
}

Map<String, dynamic> _mapFromDbText(String? text) {
  if (text == null || text.trim().isEmpty) return const {};
  try {
    final v = jsonDecode(text);
    return v is Map ? Map<String, dynamic>.from(v) : const {};
  } catch (_) {
    return const {};
  }
}

List<String> _stringListFromDbText(String? text) {
  if (text == null || text.trim().isEmpty) return const [];
  try {
    return _stringListFromJson(jsonDecode(text));
  } catch (_) {
    return const [];
  }
}
