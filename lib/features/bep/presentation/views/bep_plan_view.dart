import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/utils/input_sanitizer.dart';
import '../../../../core/utils/tarih_secici.dart';
import '../../../../data/models/class_model.dart';
import '../../../../data/models/student_model.dart';
import '../../../../shared/screens/pdf_preview_screen.dart';
import '../../../../shared/widgets/custom_app_bar.dart';
import '../../../auth_profile/data/models/teacher_profile_model.dart';
import '../../../outcomes/data/models/curriculum_outcome_model.dart';
import '../../../outcomes/data/repositories/curriculum_outcome_repository.dart';
import '../../data/bep_developmental_bank.dart';
import '../../data/models/bep_models.dart';
import '../../data/repositories/bep_repository.dart';
import '../../utils/bep_pdf_generator.dart';
import '../../utils/bep_coarse_pdf_generator.dart';
import '../widgets/bep_short_goal_editor.dart';
import '../../data/bep_option_banks.dart';
import '../widgets/bep_option_chips.dart';
import '../../data/bep_egitsel_tani.dart';

/// Kaba değerlendirme: Yapıyor / Yapamıyor → plana al → PDF.
class BepPlanView extends StatefulWidget {
  final int planId;
  final StudentModel student;
  final ClassModel classModel;
  final TeacherProfileModel teacher;

  const BepPlanView({
    super.key,
    required this.planId,
    required this.student,
    required this.classModel,
    required this.teacher,
  });

  @override
  State<BepPlanView> createState() => _BepPlanViewState();
}

class _BepPlanViewState extends State<BepPlanView> {
  /// Ekran üç görünümden biridir (23 Kasım 2026).
  ///
  /// ## Neden sekmeler kalktı
  /// Üç sekme ("Amaçlar", "Plan Bilgileri", "Belgeler") öğretmene sıra
  /// göstermiyordu: künye ikinci sekmedeydi ve oradaki düğme "amaçlara
  /// geç" diye geri gönderiyordu; kaba değerlendirme, plana alma ve
  /// dönem sonu değerlendirmesi aynı satırda iç içeydi. Öğretmen
  /// "çok karışık" dedi ve adım adım ilerleyen bir BEP programını
  /// örnek gösterdi. Artık:
  ///  * yeni plan 6 adımlık sihirbazla kurulur,
  ///  * kurulmuş plan özetle açılır (düzenle / dönem sonu / belgeler),
  ///  * dönem sonu değerlendirmesi ayrı bir görünümdür.
  _Gorunum _gorunum = _Gorunum.sihirbaz;
  int _adim = 0;

  /// Açılış görünümü bir kez seçilir; sonraki yenilemelerde öğretmen
  /// bulunduğu yerden koparılmaz.
  bool _gorunumSecildi = false;

  /// 4. adımdaki "Sık kullanılanları seç" düğmesinin seçtikleri.
  ///
  /// Sahada neredeyse her BEP'te geçen maddeler; öğretmen ekleyip
  /// çıkarabilir. Kendiliğinden SEÇİLMEZ. `bep_option_banks.dart` listelerinden birebir
  /// alınmıştır (yazım farkı olursa çip seçili görünmez).
  static const _varsayilanFiziksel =
      'Öğretmene yakın oturtma, Dikkat dağıtıcı uyaranların azaltılması';
  static const _varsayilanSosyal =
      'Akran desteği eşleştirmesi, Yönergelerin sadeleştirilmesi, '
      'Sık ve anında geri bildirim';
  static const _varsayilanDijital =
      'Etkileşimli tahta uygulamaları, Video destekli anlatım';

  final _repo = BepRepository();
  final _outcomes = CurriculumOutcomeRepository();
  final _ram = TextEditingController();
  final _perf = TextEditingController();

  /// Egitim ortami duzenlemeleri — virgulle ayrilmis secim metni.
  String _fiziksel = '';
  String _sosyal = '';
  String _dijital = '';

  // Planın geneli için yöntem, materyal, ölçme. Varsayılan SEÇİLMEZ:
  // belgeye öğretmenin seçmediği bir şey basılmasın (23 Kasım 2026).
  String _yontem = '';
  String _materyal = '';
  String _olcme = '';
  final _school = TextEditingController();
  /// Eğitsel tanı: virgülle ayrılmış seçim (yönetmelik listesi +
  /// RAM raporundan yazılanlar). Modeldeki `diagnosis` alanının kendisi.
  String _tani = '';
  final _digerTani = TextEditingController();

  /// Plan genelindeki olcut ve tarihler.
  ///
  /// Once ikisi de sabitti: her satira "4/5 (%80)" basiliyor, tarih
  /// ogretim yilindan hesaplanip bitis her zaman 31 Mayis oluyordu.
  /// Ogretmen sinifin duzeyine gore olcutu, RAM kararina gore tarihi
  /// degistiremiyordu.
  String _olcut = '';
  final _olcutAlani = TextEditingController();
  DateTime? _baslangic;
  DateTime? _bitis;

  BepPlan? _plan;
  List<BepLongGoal> _goals = const [];
  List<UniqueOutcomeHit> _bank = const [];
  Map<String, bool> _coarse = const {};
  bool _loading = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  void dispose() {
    _ram.dispose();
    _perf.dispose();
    _school.dispose();
    _digerTani.dispose();
    _olcutAlani.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    final plan = await _repo.getPlan(widget.planId);
    final goals =
        plan?.id == null ? <BepLongGoal>[] : await _repo.longGoals(plan!.id!);
    final code = plan?.subjectCode.trim() ?? '';
    var bank = <UniqueOutcomeHit>[];
    var coarse = <String, bool>{};
    if (plan != null && code.isNotEmpty) {
      if (plan.programKind == BepProgramKind.developmental) {
        bank = BepDevelopmentalBank.hits(code);
      } else if (plan.gradeLevel >= 1) {
        bank = await _outcomes.searchUniqueOutcomes(
          gradeLevel: plan.gradeLevel,
          subjectCode: code,
          limit: 200,
        );
      }
      if (plan.id != null) {
        coarse = await _repo.coarseForPlan(plan.id!);
      }
    }
    if (!mounted) return;
    if (plan != null) {
      _ram.text = plan.ramDecision;
      _perf.text = plan.performanceLevel;
      // Ortam düzenlemeleri kayıtta ne ise o (23 Kasım 2026).
      //
      // Eskiden boş planda yaygın seçenekler hazır seçili geliyordu.
      // Adım geçişlerinde otomatik kayıt başlayınca bunlar öğretmen 4.
      // adımı hiç açmadan plana yazılıp PDF'e basılıyordu. Artık 4.
      // adımdaki "Sık kullanılanları seç" düğmesiyle bilerek seçilir.
      _fiziksel = plan.physicalArrangements;
      _sosyal = plan.socialArrangements;
      _dijital = plan.digitalSupports;
      _yontem = plan.teachingMethods;
      _materyal = plan.teachingMaterials;
      _olcme = plan.assessmentMethods;
      _school.text = plan.schoolName.isNotEmpty
          ? plan.schoolName
          : widget.teacher.schoolName;
      _tani = plan.diagnosis;
      _olcut = plan.defaultCriterion;
      _olcutAlani.text = _olcut;
      _baslangic = _tarihCoz(plan.startDate);
      _bitis = _tarihCoz(plan.endDate);
    }
    // Açılış: amaç girilmiş plan özetle, yeni plan 1. adımla açılır.
    if (!_gorunumSecildi && plan != null) {
      _gorunumSecildi = true;
      final amacVar = goals.any((g) => g.shorts.isNotEmpty);
      _gorunum = amacVar ? _Gorunum.ozet : _Gorunum.sihirbaz;
    }

    setState(() {
      _plan = plan;
      _goals = goals;
      _bank = bank;
      _coarse = coarse;
      _loading = false;
    });
  }

  BepShortGoal? _goalFor(UniqueOutcomeHit hit) {
    for (final g in _goals) {
      for (final s in g.shorts) {
        if (hit.code.isNotEmpty && s.outcomeCode == hit.code) return s;
        if (hit.code.isEmpty && s.outcomeDescription == hit.description) {
          return s;
        }
      }
    }
    return null;
  }

  String _coarseKey(UniqueOutcomeHit hit) =>
      hit.code.trim().isNotEmpty ? hit.code.trim() : 'd:${hit.description.trim()}';

  /// true = Yapıyor, false = Yapamıyor, null = işaretlenmedi.
  bool? _canDo(UniqueOutcomeHit hit) {
    if (_goalFor(hit) != null) return false;
    return _coarse[_coarseKey(hit)];
  }

  Future<void> _setCoarse(UniqueOutcomeHit hit, bool canDo) async {
    final plan = _plan;
    if (plan?.id == null || _busy) return;
    setState(() => _busy = true);
    try {
      await _repo.setCoarse(
        planId: plan!.id!,
        unitTitle: hit.unitTitle,
        outcomeCode: hit.code,
        outcomeDescription: hit.description,
        studentFirstName: widget.student.firstName,
        canDo: canDo,
        // Kaba Degerlendirme Formunun kunyesi. Yalnizca ILK
        // isarette yazilir; ogretmene ayrica form doldurtulmuyor.
        evaluatedBy: widget.teacher.fullName,
      );
      await _reload();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _markUnit(List<UniqueOutcomeHit> hits, {required bool canDo}) async {
    final plan = _plan;
    if (plan?.id == null || _busy) return;
    setState(() => _busy = true);
    try {
      for (final hit in hits) {
        await _repo.setCoarse(
          planId: plan!.id!,
          unitTitle: hit.unitTitle,
          outcomeCode: hit.code,
          outcomeDescription: hit.description,
          studentFirstName: widget.student.firstName,
          canDo: canDo,
        );
      }
      await _reload();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Plana alinmis TUM amaclara ayni degerlendirmeyi verir.
  ///
  /// ## Neden
  /// Donem sonunda ogretmen 20-30 amaci tek tek isaretliyordu. Cogu
  /// ayni durumda oluyor; once hepsine "Devam" verip sonra istisnalari
  /// duzeltmek cok daha hizli.
  Future<void> _tumStatus(BepEvalStatus status) async {
    if (_busy) return;
    final hedef = <BepShortGoal>[];
    for (final long in _goals) {
      for (final k in long.shorts) {
        if (k.id != null && k.latestStatus != status) hedef.add(k);
      }
    }
    if (hedef.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Tüm amaçlar zaten "${status.label}".')),
      );
      return;
    }

    final onay = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Toplu değerlendirme'),
        content: Text(
          '${hedef.length} amaç "${status.label}" olarak işaretlenecek. '
          'Sonra tek tek düzeltebilirsiniz.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Vazgeç'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('İşaretle'),
          ),
        ],
      ),
    );
    if (onay != true || !mounted) return;

    setState(() => _busy = true);
    try {
      for (final k in hedef) {
        await _repo.addEvaluation(shortGoalId: k.id!, status: status);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    await _reload();
  }

  /// Bankadaki butun kazanimlari plana alir.
  ///
  /// Unite basina "Hepsini plana al" vardi ama 8-10 unite icin ayri
  /// ayri basmak gerekiyordu.
  Future<void> _tumunuPlanaAl() async {
    if (_bank.isEmpty || _busy) return;
    final kalan = _bank.where((h) => _canDo(h) != false).toList();
    if (kalan.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Tüm kazanımlar zaten planda.')),
      );
      return;
    }

    final onay = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Tümünü plana al'),
        content: Text(
          '${kalan.length} kazanım "Yapamıyor" işaretlenip BEP amacı '
          'olarak plana alınacak. Yapabildiklerini sonra tek tek '
          'çıkarabilirsiniz.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Vazgeç'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Plana al'),
          ),
        ],
      ),
    );
    if (onay != true) return;
    await _markUnit(kalan, canDo: false);
  }

  Future<void> _setStatus(BepShortGoal short, BepEvalStatus status) async {
    if (short.id == null || short.latestStatus == status) return;
    await _repo.addEvaluation(shortGoalId: short.id!, status: status);
    await _reload();
  }

  Future<void> _pdf() async {
    final plan = _plan;
    if (plan == null) return;
    if (!mounted) return;
    await PdfPreviewScreen.open(
      context,
      title: 'BEP takip formu',
      subtitle: '${widget.student.fullName} · ${plan.subject}',
      fileName: 'BEP_${widget.student.fullName}_${plan.subject}.pdf',
      documentBuilder: (_) => BepPdfGenerator.build(
        plan: plan,
        student: widget.student,
        className: widget.classModel.name,
        schoolName: widget.teacher.schoolName,
        teacherName: widget.teacher.fullName,
        principalName: widget.teacher.schoolPrincipalName,
        goals: _goals,
        bank: _bank,
      ),
    );
  }

  /// Kaba Değerlendirme Formunu üretir.
  ///
  /// Bu form BEP'in girdisidir: öğretmen kazanımları "yapıyor /
  /// yapamıyor" diye işaretler, yapamadıkları plana kısa dönemli
  /// amaç olarak girer. İşaretleme zaten vardı; eksik olan belgenin
  /// kendisiydi — öğretmen formu okul dosyasına koyamıyordu.
  Future<void> _kabaDegerlendirmePdf() async {
    final plan = _plan;
    if (plan?.id == null) return;

    final marks = await _repo.coarseMarksForPlan(plan!.id!);
    if (!mounted) return;

    // Boş bir değerlendirme formu imzalanacak bir belge değil.
    if (marks.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Önce amaçları "Yapıyor / Yapamıyor" olarak değerlendirin.',
          ),
        ),
      );
      return;
    }

    final kunye = await _repo.coarseHeader(plan.id!);
    if (!mounted) return;

    await PdfPreviewScreen.open(
      context,
      title: 'Kaba Değerlendirme Formu',
      subtitle: '${widget.student.fullName} · ${plan.subject}',
      fileName:
          'Kaba_Degerlendirme_${widget.student.fullName}_${plan.subject}.pdf',
      documentBuilder: (_) => BepCoarsePdfGenerator.build(
        plan: plan,
        student: widget.student,
        className: widget.classModel.name,
        schoolName: widget.teacher.schoolName,
        marks: marks,
        evaluatedAt: _tarihMetni(kunye.tarih),
        evaluatedBy: kunye.kisi,
      ),
    );
  }

  /// ISO tarihi belgeye basılacak biçime çevirir.
  static String _tarihMetni(String iso) {
    final t = DateTime.tryParse(iso);
    if (t == null) return '';
    String iki(int n) => n.toString().padLeft(2, '0');
    return '${iki(t.day)}.${iki(t.month)}.${t.year}';
  }

  /// "gg.aa.yyyy" -> DateTime. Bozuk kayit uygulamayi dusurmemeli.
  static DateTime? _tarihCoz(String ham) {
    final p = ham.trim().split('.');
    if (p.length != 3) return null;
    final g = int.tryParse(p[0]);
    final a = int.tryParse(p[1]);
    final y = int.tryParse(p[2]);
    if (g == null || a == null || y == null) return null;
    if (a < 1 || a > 12 || g < 1 || g > 31) return null;
    return DateTime(y, a, g);
  }

  /// DateTime -> "gg.aa.yyyy". Bos ise bos metin: PDF o zaman eski
  /// hesabina doner.
  static String _tarihYaz(DateTime? t) {
    if (t == null) return '';
    String iki(int n) => n.toString().padLeft(2, '0');
    return '${iki(t.day)}.${iki(t.month)}.${t.year}';
  }

  /// Tarih girilmediginde belgeye basilacak deger.
  ///
  /// PDF ile AYNI hesabi kullanir ([BepPdfGenerator.planDateRange]),
  /// yoksa ekranda bir sey yazip belgeye baskasini basardik.
  String _hesaplanan(bool baslangic) {
    final plan = _plan;
    if (plan == null) return baslangic ? 'Başlangıç' : 'Bitiş';
    final aralik = BepPdfGenerator.planDateRange(
      plan.academicYear,
      plan.startMonth,
    );
    final p = aralik.split(' - ');
    if (p.length != 2) return baslangic ? 'Başlangıç' : 'Bitiş';
    return baslangic ? p[0] : p[1];
  }

  Future<void> _tarihSec({required bool baslangic}) async {
    final plan = _plan;
    // Takvim penceresi ogretim yilini kapsar; ogretmen yanlislikla
    // baska yila gitmesin diye genis ama sinirli.
    final yil = int.tryParse(
          (plan?.academicYear ?? '').split('-').first,
        ) ??
        DateTime.now().year;
    final secili = (baslangic ? _baslangic : _bitis) ??
        DateTime(yil, baslangic ? 9 : 6, baslangic ? 1 : 30);
    final sonuc = await tarihSec(
      context: context,
      initialDate: secili,
      firstDate: DateTime(yil - 1, 1, 1),
      lastDate: DateTime(yil + 2, 12, 31),
      helpText: baslangic ? 'Başlangıç tarihi' : 'Bitiş tarihi',
    );
    if (sonuc == null || !mounted) return;
    setState(() {
      if (baslangic) {
        _baslangic = sonuc;
      } else {
        _bitis = sonuc;
      }
    });
  }

  Future<void> _saveMeta() async {
    final plan = _plan;
    if (plan == null) return;
    final guncel = plan.copyWith(
      ramDecision: _ram.text,
      performanceLevel: _perf.text,
      physicalArrangements: _fiziksel,
      socialArrangements: _sosyal,
      digitalSupports: _dijital,
      teachingMethods: _yontem,
      teachingMaterials: _materyal,
      assessmentMethods: _olcme,
      schoolName: _school.text,
      diagnosis: _tani,
      defaultCriterion: _olcut,
      startDate: _tarihYaz(_baslangic),
      endDate: _tarihYaz(_bitis),
    );
    await _repo.updatePlan(guncel);
    // Bellekteki plan da güncellenir: PDF ekrandakini bassın.
    if (mounted) _plan = guncel;
    // Bildirim yok: adım geçişlerinde sessizce kaydedilir.
  }

  Future<void> _customGoal() async {
    final plan = _plan;
    if (plan == null || plan.id == null) return;
    var longId = _goals.where((g) => g.title == 'Özel amaçlar').firstOrNull?.id;
    longId ??= await _repo.insertLongGoal(BepLongGoal(
      planId: plan.id!,
      title: 'Özel amaçlar',
      orderIndex: _goals.length,
    ));
    if (!mounted) return;
    final goal = await BepShortGoalEditor.show(
      context,
      longGoalId: longId,
      gradeLevel: plan.gradeLevel > 0
          ? plan.gradeLevel
          : (int.tryParse(
                InputSanitizer.extractGradeLevel(widget.classModel.name) ?? '',
              ) ??
              0),
      subjectCode: plan.subjectCode,
    );
    if (goal == null) return;
    await _repo.insertShortGoal(goal);
    await _reload();
  }

  Map<String, List<UniqueOutcomeHit>> get _grouped {
    final map = <String, List<UniqueOutcomeHit>>{};
    for (final h in _bank) {
      final key = h.unitTitle.trim().isEmpty ? 'Diğer' : h.unitTitle.trim();
      map.putIfAbsent(key, () => []).add(h);
    }
    return map;
  }

  int get _planlanan => _goals.fold<int>(0, (a, g) => a + g.shorts.length);

  /// Planda en az bir amaç varsa plan "kurulmuş" sayılır; ekran
  /// özetle açılır.
  bool get _planDolu => _planlanan > 0;

  /// Adımın doldurulup doldurulmadığı (adım çubuğundaki işaret).
  ///
  /// Kaydedilmiş plana değil EKRANDAKİ değerlere bakar: öğretmen
  /// seçtiği anda işaret dolar.
  bool _adimDolu(int i) {
    switch (i) {
      case 0:
        return _tani.trim().isNotEmpty ||
            _ram.text.trim().isNotEmpty ||
            _baslangic != null ||
            _bitis != null;
      case 1:
        return _coarse.isNotEmpty || _planDolu;
      case 2:
        return _planDolu;
      case 3:
        // Kaydedilmiş plana bakılır: ekranda yaygın seçenekler hazır
        // seçili gelir (öğretmen kaydetmeden) ve işaret yanıltırdı.
        final p = _plan;
        return p != null &&
            (p.physicalArrangements.trim().isNotEmpty ||
                p.socialArrangements.trim().isNotEmpty ||
                p.digitalSupports.trim().isNotEmpty);
      case 4:
        return _yontem.trim().isNotEmpty ||
            _materyal.trim().isNotEmpty ||
            _olcme.trim().isNotEmpty ||
            _olcut.trim().isNotEmpty;
      default:
        return false;
    }
  }

  /// Adımlar arası geçiş: önce ekrandaki bilgiler kaydedilir.
  ///
  /// Kaydetme düğmesi yok; öğretmen "İleri"ye, "Geri"ye ya da adım
  /// çubuğuna bastığında yazılan kaybolmaz.
  Future<void> _adimaGit(int i) async {
    await _saveMeta();
    if (!mounted) return;
    setState(() {
      _gorunum = _Gorunum.sihirbaz;
      _adim = i.clamp(0, _adimlar.length - 1);
    });
  }

  Future<void> _ozeteDon() async {
    await _saveMeta();
    if (!mounted) return;
    setState(() => _gorunum = _Gorunum.ozet);
  }

  /// Üstteki geri düğmesi ve telefonun geri tuşu aynı şeyi yapar
  /// (bkz. PopScope): sihirbazda bir önceki adım, ilk adımda özet;
  /// değerlendirmede özet.
  Future<void> _geri() async {
    if (_gorunum == _Gorunum.degerlendirme) {
      setState(() => _gorunum = _Gorunum.ozet);
      return;
    }
    if (_gorunum == _Gorunum.sihirbaz && _adim > 0) {
      await _adimaGit(_adim - 1);
      return;
    }
    await _ozeteDon();
  }

  /// RAM raporundaki, listede olmayan tanıyı ekler.
  void _digerTaniEkle() {
    final yeni = _digerTani.text.trim().replaceAll(',', ' ');
    if (yeni.isEmpty) return;
    final liste = _tani
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    if (!liste.contains(yeni)) liste.add(yeni);
    setState(() {
      _tani = liste.join(', ');
      _digerTani.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final plan = _plan;

    // Yeni planda (amaç yokken) ilk adımda geri tuşu ekranı kapatır;
    // kurulmuş planda önce özete döner.
    final kapanabilir = _gorunum == _Gorunum.ozet ||
        (_gorunum == _Gorunum.sihirbaz && _adim == 0 && !_planDolu);

    return PopScope(
      canPop: kapanabilir,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          // Ekran kapanırken de yazılanlar kaybolmasın.
          _saveMeta();
          return;
        }
        _geri();
      },
      child: Scaffold(
        backgroundColor: isDark ? AppColors.darkBackground : Colors.white,
        appBar: CustomAppBar(
          title: plan == null ? 'BEP' : 'BEP · ${plan.subject}',
          showProfileAvatar: false,
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : plan == null
                ? const Center(child: Text('Plan bulunamadı'))
                : switch (_gorunum) {
                    _Gorunum.ozet => _ozet(isDark, plan),
                    _Gorunum.sihirbaz => _sihirbaz(isDark, plan),
                    _Gorunum.degerlendirme => _degerlendirme(isDark, plan),
                  },
      ),
    );
  }

  // ---------------------------------------------------------------
  // Sihirbaz: 6 adım
  // ---------------------------------------------------------------

  Widget _sihirbaz(bool isDark, BepPlan plan) {
    final sonAdim = _adim == _adimlar.length - 1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _kunye(isDark, plan),
        _AdimCubugu(
          adimlar: _adimlar,
          etkin: _adim,
          dolu: [for (var i = 0; i < _adimlar.length; i++) _adimDolu(i)],
          onSec: _busy ? null : _adimaGit,
        ),
        const Divider(height: 1),
        Expanded(
          child: ListView(
            key: PageStorageKey('bep_adim_$_adim'),
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
            children: switch (_adim) {
              0 => _adimTani(isDark, plan),
              1 => _adimKaba(isDark, plan),
              2 => _adimIcerik(isDark, plan),
              3 => _adimOrtam(),
              4 => _adimYontem(),
              _ => _adimBelgeler(isDark),
            },
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
            child: Row(
              children: [
                if (_adim > 0)
                  OutlinedButton.icon(
                    onPressed: _busy ? null : () => _adimaGit(_adim - 1),
                    icon: const Icon(Icons.arrow_back_rounded, size: 18),
                    label: const Text('Geri'),
                  ),
                const Spacer(),
                FilledButton.icon(
                  key: const ValueKey('bep_ileri'),
                  onPressed: _busy
                      ? null
                      : (sonAdim ? _ozeteDon : () => _adimaGit(_adim + 1)),
                  icon: Icon(
                    sonAdim ? Icons.check_rounded : Icons.arrow_forward_rounded,
                    size: 18,
                  ),
                  label: Text(sonAdim ? 'Bitir' : 'İleri'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  TextStyle _soluk(bool isDark) => TextStyle(
        fontSize: 12,
        height: 1.35,
        color: isDark ? Colors.white60 : AppColors.textSecondaryLight,
      );

  /// 1. adım: öğrenci ve tanı.
  List<Widget> _adimTani(bool isDark, BepPlan plan) => [
        TextField(
          controller: _school,
          maxLength: 120,
          maxLines: 1,
          inputFormatters: [LengthLimitingTextInputFormatter(120)],
          decoration: const InputDecoration(
            labelText: 'Okul',
            border: OutlineInputBorder(),
            counterText: '',
          ),
        ),
        const SizedBox(height: 16),
        BepOptionChips(
          baslik: 'Eğitsel tanı',
          banka: bepEgitselTaniBankasi,
          secili: _tani,
          ipucu: 'Seçenekler Özel Eğitim Hizmetleri Yönetmeliği\'nden. '
              'Birden fazla seçebilirsiniz.',
          onChanged: (v) => setState(() => _tani = v),
        ),
        const SizedBox(height: 8),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: TextField(
                key: const ValueKey('bep_diger_tani'),
                controller: _digerTani,
                maxLength: 120,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _digerTaniEkle(),
                decoration: const InputDecoration(
                  labelText: 'Listede olmayan tanı',
                  hintText: 'RAM raporundaki ifadeyle',
                  helperText: 'ör. Özel öğrenme güçlüğü',
                  border: OutlineInputBorder(),
                  counterText: '',
                ),
              ),
            ),
            const SizedBox(width: 6),
            IconButton.filledTonal(
              tooltip: 'Tanıyı ekle',
              onPressed: _digerTaniEkle,
              icon: const Icon(Icons.add_rounded),
            ),
          ],
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _ram,
          maxLength: 400,
          maxLines: 2,
          inputFormatters: [LengthLimitingTextInputFormatter(400)],
          decoration: const InputDecoration(
            labelText: 'RAM kararı (cihazda kalır)',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        // Plan tarihi.
        //
        // Once tarih ogretim yilindan HESAPLANIYORDU ve bitis her zaman
        // 31 Mayis'ti; RAM karari donem ortasinda biten bir plan
        // ongoruyorsa yazilamiyordu.
        Text(
          'Plan tarihi',
          style: Theme.of(context)
              .textTheme
              .labelLarge
              ?.copyWith(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 2),
        Text('Boş bırakırsanız okul takvimine göre hesaplanır.',
            style: _soluk(isDark)),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => _tarihSec(baslangic: true),
                icon: const Icon(Icons.event_outlined, size: 18),
                // Bos ise HESAPLANANI goster: ogretmen belgeye ne
                // basilacagini secmeden gormeli.
                label: Text(
                  _baslangic == null
                      ? _hesaplanan(true)
                      : _tarihYaz(_baslangic),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: _baslangic == null
                        ? Theme.of(context).hintColor
                        : null,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => _tarihSec(baslangic: false),
                icon: const Icon(Icons.event_available_outlined, size: 18),
                label: Text(
                  _bitis == null ? _hesaplanan(false) : _tarihYaz(_bitis),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: _bitis == null ? Theme.of(context).hintColor : null,
                  ),
                ),
              ),
            ),
            if (_baslangic != null || _bitis != null)
              IconButton(
                tooltip: 'Tarihi temizle',
                icon: const Icon(Icons.backspace_outlined, size: 18),
                onPressed: () => setState(() {
                  _baslangic = null;
                  _bitis = null;
                }),
              ),
          ],
        ),
        const SizedBox(height: 14),
        Text(
          'Bu adımdaki alanlar isteğe bağlıdır; boş bırakıp devam '
          'edebilirsiniz. Bilgiler cihazınızda kalır.',
          style: _soluk(isDark),
        ),
      ];

  /// 2. adım: kaba değerlendirme (Yapıyor / Yapamıyor).
  List<Widget> _adimKaba(bool isDark, BepPlan plan) {
    final grouped = _grouped;
    final degerlendirilen =
        _bank.where((h) => _canDo(h) != null).length;
    return [
      Text(
        'Öğrencinin bugün her kazanımı yapıp yapamadığını işaretleyin. '
        '"Yapamıyor" dedikleriniz 3. adımda BEP amacı olur.',
        style: _soluk(isDark),
      ),
      const SizedBox(height: 10),
      if (_bank.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Text(
            plan.programKind == BepProgramKind.developmental
                ? 'Bu gelişim alanı için hazır liste yok. 3. adımda özel '
                    'amaç yazabilirsiniz.'
                : '${plan.gradeLabel} ${plan.subject} için pakette kazanım '
                    'yok. 3. adımda özel amaç yazabilirsiniz.',
            style: _soluk(isDark),
          ),
        )
      else
        Row(
          children: [
            Expanded(
              child: Text(
                '$degerlendirilen / ${_bank.length} kazanım değerlendirildi',
                style: const TextStyle(
                    fontWeight: FontWeight.w800, fontSize: 13),
              ),
            ),
            TextButton(
              onPressed: _busy ? null : _tumunuPlanaAl,
              child: const Text('Tümü yapamıyor'),
            ),
          ],
        ),
      for (final entry in grouped.entries) ...[
        Padding(
          padding: const EdgeInsets.only(top: 12, bottom: 2),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  entry.key,
                  style: const TextStyle(
                      fontWeight: FontWeight.w800, fontSize: 14),
                ),
              ),
              TextButton(
                onPressed:
                    _busy ? null : () => _markUnit(entry.value, canDo: false),
                child: const Text('Hepsi yapamıyor'),
              ),
            ],
          ),
        ),
        for (final hit in entry.value)
          _KabaSatiri(
            hit: hit,
            canDo: _canDo(hit),
            enabled: !_busy,
            onCoarse: (v) => _setCoarse(hit, v),
          ),
      ],
      const SizedBox(height: 16),
      TextField(
        controller: _perf,
        maxLength: 400,
        maxLines: 2,
        inputFormatters: [LengthLimitingTextInputFormatter(400)],
        decoration: const InputDecoration(
          labelText: 'Mevcut performans (isteğe bağlı)',
          border: OutlineInputBorder(),
        ),
      ),
      const SizedBox(height: 4),
      OutlinedButton.icon(
        onPressed: _coarse.isEmpty ? null : _kabaDegerlendirmePdf,
        icon: const Icon(Icons.fact_check_outlined, size: 18),
        label: const Text('Kaba Değerlendirme Formu (PDF)'),
      ),
    ];
  }

  /// 3. adım: BEP içeriği — plana giren uzun ve kısa dönemli amaçlar.
  List<Widget> _adimIcerik(bool isDark, BepPlan plan) {
    final dolu = _goals.where((g) => g.shorts.isNotEmpty).toList();
    return [
      Text(
        'Ünite uzun dönemli, kazanım kısa dönemli amaçtır. Bir amacı '
        'çıkarmak için 2. adımda "Yapıyor" işaretleyin.',
        style: _soluk(isDark),
      ),
      const SizedBox(height: 10),
      if (dolu.isEmpty)
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF1E293B) : const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(
            'Henüz amaç yok. 2. adımda "Yapamıyor" işaretlediğiniz '
            'kazanımlar burada BEP amacı olur.',
            style: _soluk(isDark),
          ),
        )
      else
        Text(
          '$_planlanan kısa dönemli amaç',
          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
        ),
      for (final long in dolu) ...[
        Padding(
          padding: const EdgeInsets.only(top: 14, bottom: 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'UZUN DÖNEMLİ AMAÇ',
                style: TextStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.4,
                  color: AppColors.primary,
                ),
              ),
              Text(
                long.title,
                style:
                    const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
              ),
            ],
          ),
        ),
        for (final (i, s) in long.shorts.indexed)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 22,
                  child: Text('${i + 1}.', style: _soluk(isDark)),
                ),
                Expanded(
                  child: Text(
                    s.outcomeDescription?.trim().isNotEmpty == true
                        ? s.outcomeDescription!
                        : s.behavior,
                    style: const TextStyle(fontSize: 13.5, height: 1.3),
                  ),
                ),
                // Özel amaç (kazanıma bağlı değil) burada silinir;
                // kazanıma bağlı amaç 2. adımdan çıkarılır.
                if ((s.outcomeCode ?? '').isEmpty && s.id != null)
                  IconButton(
                    tooltip: 'Özel amacı sil',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.delete_outline, size: 18),
                    onPressed: _busy ? null : () => _ozelAmaciSil(s),
                  ),
              ],
            ),
          ),
      ],
      const SizedBox(height: 10),
      TextButton.icon(
        onPressed: _busy ? null : _customGoal,
        icon: const Icon(Icons.edit_outlined),
        label: const Text('Listede yoksa özel amaç yaz'),
      ),
    ];
  }

  Future<void> _ozelAmaciSil(BepShortGoal s) async {
    final onay = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Özel amacı sil'),
        content: Text(s.behavior),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Vazgeç'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Sil'),
          ),
        ],
      ),
    );
    if (onay != true) return;
    await _repo.deleteShortGoal(s.id!);
    await _reload();
  }

  /// 4. adım: eğitim ortamı düzenlemeleri.
  List<Widget> _adimOrtam() => [
        if (_fiziksel.trim().isEmpty &&
            _sosyal.trim().isEmpty &&
            _dijital.trim().isEmpty) ...[
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              key: const ValueKey('bep_sik_ortam'),
              onPressed: () => setState(() {
                _fiziksel = _varsayilanFiziksel;
                _sosyal = _varsayilanSosyal;
                _dijital = _varsayilanDijital;
              }),
              icon: const Icon(Icons.auto_awesome_outlined, size: 18),
              label: const Text('Sık kullanılanları seç'),
            ),
          ),
          const SizedBox(height: 12),
        ],
        // PDF'in alt blogundaki uc kutu once SADECE BASLIK basiyordu;
        // "one oturtma", "akran destegi" gibi asil BEP tedbirleri
        // belgeye hic yazilamiyordu.
        BepOptionChips(
          baslik: 'Fiziksel Ortam Düzenlemeleri',
          banka: bepFizikselBankasi,
          secili: _fiziksel,
          onChanged: (v) => setState(() => _fiziksel = v),
        ),
        const SizedBox(height: 14),
        BepOptionChips(
          baslik: 'Sosyal Etkileşim Ortamı',
          banka: bepSosyalBankasi,
          secili: _sosyal,
          onChanged: (v) => setState(() => _sosyal = v),
        ),
        const SizedBox(height: 14),
        BepOptionChips(
          baslik: 'Dijital Destekler',
          banka: bepDijitalBankasi,
          secili: _dijital,
          onChanged: (v) => setState(() => _dijital = v),
        ),
      ];

  /// 5. adım: yöntem, materyal, ölçme ve ölçüt — planın geneli.
  List<Widget> _adimYontem() => [
        // Eskiden seçilemiyordu; PDF her BEP'e bilişim dersine göre
        // yazılmış sabit liste basıyordu (23 Kasım 2026).
        BepOptionChips(
          baslik: 'Öğretim Yöntem ve Teknikleri',
          banka: bepYontemBankasi,
          secili: _yontem,
          onChanged: (v) => setState(() => _yontem = v),
        ),
        const SizedBox(height: 14),
        BepOptionChips(
          baslik: 'Kullanılacak Materyaller',
          banka: bepMateryalBankasi,
          secili: _materyal,
          onChanged: (v) => setState(() => _materyal = v),
        ),
        const SizedBox(height: 14),
        BepOptionChips(
          baslik: 'Ölçme-Değerlendirme',
          banka: bepOlcmeBankasi,
          secili: _olcme,
          onChanged: (v) => setState(() => _olcme = v),
        ),
        const SizedBox(height: 14),
        // Plan genelinde olcut. Her satira "4/5 (%80)" sabiti
        // basiliyordu; ogretmen sinifin duzeyine gore
        // degistiremiyordu. Tek tek amaca girilen olcut bundan ustundur.
        BepSingleChips(
          baslik: 'Varsayılan ölçüt',
          banka: bepOlcutBankasi,
          secili: _olcut,
          // Cip ile kutu ayni degeri gosterir; biri degisince oteki de
          // guncellenmeli.
          onChanged: (v) => setState(() {
            _olcut = v;
            _olcutAlani.text = v;
          }),
        ),
        const SizedBox(height: 6),
        TextField(
          key: const ValueKey('bep_olcut_alani'),
          controller: _olcutAlani,
          maxLength: 60,
          onChanged: (v) => _olcut = v,
          decoration: const InputDecoration(
            labelText: 'Kendi ölçütünüz',
            hintText: '%70 / 7 denemenin 5\'inde',
            helperText: 'Boş bırakılırsa 4/5 (%80) kullanılır.',
            border: OutlineInputBorder(),
            counterText: '',
          ),
        ),
      ];

  /// 6. adım: önizleme ve indir.
  List<Widget> _adimBelgeler(bool isDark) => _belgeler(isDark);

  /// Bu plandan üretilebilecek resmî evraklar (6. adım ve özet).
  ///
  /// Sırası önemli — kaba değerlendirme BEP'in girdisi. Kartlarda hazır
  /// olup olmadığı ve hazır değilse hangi adımda ne yapılacağı yazıyor.
  List<Widget> _belgeler(bool isDark) {
    final isaretli = _coarse.length;
    final yapamiyor = _coarse.values.where((v) => !v).length;
    return [
      _BelgeKarti(
        isDark: isDark,
        sira: 1,
        renk: const Color(0xFF0F766E),
        simge: Icons.fact_check_outlined,
        baslik: 'Kaba Değerlendirme Formu',
        aciklama: 'Kazanımların "Yapıyor / Yapamıyor" değerlendirmesi. '
            'BEP amaçları bu formdan çıkar.',
        durum: isaretli == 0
            ? 'Henüz değerlendirme yapılmadı'
            : '$isaretli kazanım değerlendirildi · '
                '$yapamiyor tanesi "Yapamıyor"',
        hazir: isaretli > 0,
        engelMetni: '2. adımda kazanımları "Yapıyor / Yapamıyor" olarak '
            'işaretleyin.',
        onTap: _kabaDegerlendirmePdf,
      ),
      const SizedBox(height: 12),
      _BelgeKarti(
        isDark: isDark,
        sira: 2,
        renk: AppColors.primary,
        simge: Icons.picture_as_pdf_outlined,
        baslik: 'BEP Formu',
        aciklama: 'Uzun ve kısa dönemli amaçlar, yöntem, materyal, ölçüt '
            've dönem değerlendirmeleriyle birlikte.',
        durum: _planlanan == 0
            ? 'Planda amaç yok'
            : '$_planlanan kısa dönemli amaç planda',
        hazir: _planDolu,
        engelMetni: '2. adımda en az bir kazanımı "Yapamıyor" işaretleyin '
            'ya da 3. adımda özel amaç yazın.',
        onTap: _pdf,
      ),
    ];
  }

  // ---------------------------------------------------------------
  // Özet: kurulmuş planın giriş sayfası
  // ---------------------------------------------------------------

  Widget _ozet(bool isDark, BepPlan plan) {
    final tani = _tani.trim();
    final degerlendirilen = _goals
        .expand((g) => g.shorts)
        .where((s) => s.latestStatus != null)
        .length;
    final aralik = '${_baslangic == null ? _hesaplanan(true) : _tarihYaz(_baslangic)}'
        ' - ${_bitis == null ? _hesaplanan(false) : _tarihYaz(_bitis)}';

    Widget satir(String etiket, String deger) => Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(width: 96, child: Text(etiket, style: _soluk(isDark))),
              Expanded(
                child: Text(deger,
                    style: const TextStyle(fontSize: 13, height: 1.3)),
              ),
            ],
          ),
        );

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: [
        _kunye(isDark, plan, kenar: 0),
        const SizedBox(height: 6),
        satir('Eğitsel tanı', tani.isEmpty ? 'Girilmedi' : tani),
        satir('Plan tarihi', aralik),
        satir('Amaçlar', '$_planlanan kısa dönemli amaç'),
        satir('Dönem sonu',
            '$degerlendirilen / $_planlanan amaç değerlendirildi'),
        const SizedBox(height: 12),
        FilledButton.icon(
          key: const ValueKey('bep_donem_sonu'),
          onPressed: _planDolu
              ? () => setState(() => _gorunum = _Gorunum.degerlendirme)
              : null,
          icon: const Icon(Icons.rule_rounded, size: 18),
          label: const Text('Dönem sonu değerlendirmesi'),
        ),
        const SizedBox(height: 18),
        Text(
          'PLANI DÜZENLE',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.5,
            color: isDark ? Colors.white60 : AppColors.textSecondaryLight,
          ),
        ),
        const SizedBox(height: 4),
        for (var i = 0; i < _adimlar.length - 1; i++)
          ListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            leading: _AdimNumarasi(
              sira: i + 1,
              etkin: false,
              dolu: _adimDolu(i),
            ),
            title: Text(_adimlar[i].ad,
                style: const TextStyle(fontWeight: FontWeight.w700)),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => _adimaGit(i),
          ),
        const SizedBox(height: 14),
        Text(
          'BELGELER',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.5,
            color: isDark ? Colors.white60 : AppColors.textSecondaryLight,
          ),
        ),
        const SizedBox(height: 8),
        ..._belgeler(isDark),
      ],
    );
  }

  // ---------------------------------------------------------------
  // Dönem sonu değerlendirmesi
  // ---------------------------------------------------------------

  /// Plana giren amaçların dönem sonu sonucu (Yeterli / Devam / ...).
  ///
  /// Eskiden kaba değerlendirmeyle aynı satırdaydı: öğretmen eylülde
  /// "Yapamıyor" işaretlerken haziranın sorusunu da görüyordu.
  Widget _degerlendirme(bool isDark, BepPlan plan) {
    final dolu = _goals.where((g) => g.shorts.isNotEmpty).toList();
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: [
        _kunye(isDark, plan, kenar: 0),
        Text(
          'Her amaç için dönem sonundaki durumu seçin; sonuç BEP '
          'formunun "Sonuç" sütununa basılır.',
          style: _soluk(isDark),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final d in BepEvalStatus.values)
              OutlinedButton(
                onPressed: _busy ? null : () => _tumStatus(d),
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  // Aile veren tema stili: çıplak TextStyle aile
                  // taşımıyor, düğme kendi varsayılanına düşüyordu.
                  textStyle: Theme.of(context)
                      .textTheme
                      .labelLarge
                      ?.copyWith(fontSize: 12),
                ),
                child: Text('Tümü: ${d.compactLabel}'),
              ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          'Toplu işaretledikten sonra istisnaları tek tek düzeltebilirsiniz.',
          style: _soluk(isDark),
        ),
        for (final long in dolu) ...[
          Padding(
            padding: const EdgeInsets.only(top: 14, bottom: 4),
            child: Text(
              long.title,
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
            ),
          ),
          for (final s in long.shorts)
            _DegerlendirmeSatiri(
              amac: s.outcomeDescription?.trim().isNotEmpty == true
                  ? s.outcomeDescription!
                  : s.behavior,
              durum: s.latestStatus,
              enabled: !_busy,
              onStatus: (d) => _setStatus(s, d),
            ),
        ],
        const SizedBox(height: 16),
        FilledButton(
          onPressed: () => setState(() => _gorunum = _Gorunum.ozet),
          child: const Text('Tamam'),
        ),
      ],
    );
  }

  /// Öğrenci ve ders künyesi — her görünümde üstte durur.
  ///
  /// [kenar]: liste içinde (özet, dönem sonu) liste kendi kenar
  /// boşluğunu verdiği için 0 geçilir; çift girinti olmasın.
  Widget _kunye(bool isDark, BepPlan plan, {double kenar = 16}) {
    return Padding(
      padding: EdgeInsets.fromLTRB(kenar, 10, kenar, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${widget.student.fullName} · ${widget.classModel.name} · '
            '${plan.academicYear}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              color: isDark ? Colors.white70 : AppColors.textSecondaryLight,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            '${plan.gradeLabel} · ${plan.subject}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
          ),
        ],
      ),
    );
  }
}

/// Ekranın üç görünümü.
enum _Gorunum { ozet, sihirbaz, degerlendirme }

/// Sihirbazın adımları. Sıra MEB BEP formunun okunuş sırasıdır:
/// künye ve tanı → mevcut performans (kaba değerlendirme) → amaçlar →
/// ortam → yöntem/materyal/ölçüt → belge.
const _adimlar = <({String ad, IconData simge})>[
  (ad: 'Öğrenci ve Tanı', simge: Icons.person_outline_rounded),
  (ad: 'Kaba Değerlendirme', simge: Icons.fact_check_outlined),
  (ad: 'BEP İçeriği', simge: Icons.flag_outlined),
  (ad: 'Eğitim Ortamı', simge: Icons.chair_alt_outlined),
  (ad: 'Yöntem, Materyal ve Ölçüt', simge: Icons.handyman_outlined),
  (ad: 'Önizleme ve İndir', simge: Icons.picture_as_pdf_outlined),
];

/// Adım çubuğu: numaralı daireler, altta etkin adımın adı.
///
/// Dairelere dokunarak istenen adıma gidilir; adımların hepsi isteğe
/// bağlı olduğu için sıra zorlanmaz.
class _AdimCubugu extends StatelessWidget {
  final List<({String ad, IconData simge})> adimlar;
  final int etkin;
  final List<bool> dolu;
  final ValueChanged<int>? onSec;

  const _AdimCubugu({
    required this.adimlar,
    required this.etkin,
    required this.dolu,
    required this.onSec,
  });

  @override
  Widget build(BuildContext context) {
    final koyu = Theme.of(context).brightness == Brightness.dark;
    final cizgi = koyu ? const Color(0xFF334155) : const Color(0xFFE2E8F0);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              for (var i = 0; i < adimlar.length; i++) ...[
                if (i > 0)
                  Expanded(child: Container(height: 2, color: cizgi)),
                Semantics(
                  button: true,
                  label: '${i + 1}. adım: ${adimlar[i].ad}',
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: onSec == null ? null : () => onSec!(i),
                    child: _AdimNumarasi(
                      sira: i + 1,
                      etkin: i == etkin,
                      dolu: dolu[i],
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 8),
          Text(
            '${etkin + 1}/${adimlar.length} · ${adimlar[etkin].ad}',
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
          ),
        ],
      ),
    );
  }
}

/// Tek adım dairesi: etkin = mavi çerçeve, dolu = onay işareti.
class _AdimNumarasi extends StatelessWidget {
  final int sira;
  final bool etkin;
  final bool dolu;

  const _AdimNumarasi({
    required this.sira,
    required this.etkin,
    required this.dolu,
  });

  @override
  Widget build(BuildContext context) {
    final koyu = Theme.of(context).brightness == Brightness.dark;
    final zemin = etkin
        ? AppColors.primary
        : dolu
            ? AppColors.primary.withValues(alpha: koyu ? 0.35 : 0.14)
            : (koyu ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9));
    final yazi = etkin
        ? Colors.white
        : dolu
            ? (koyu ? Colors.white : AppColors.primary)
            : (koyu ? Colors.white60 : const Color(0xFF64748B));
    return Container(
      width: 30,
      height: 30,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: zemin, shape: BoxShape.circle),
      child: dolu && !etkin
          ? Icon(Icons.check_rounded, size: 17, color: yazi)
          : Text(
              '$sira',
              style: TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 13,
                color: yazi,
              ),
            ),
    );
  }
}

/// Belgeler sekmesindeki tek bir evrak karti.
///
/// Hazir degilse dokunuldugunda NE yapilmasi gerektigini soyler —
/// eskiden dugme sadece soluklasiyordu ve ogretmen sebebini
/// goremiyordu.
class _BelgeKarti extends StatelessWidget {
  final bool isDark;
  final int sira;
  final Color renk;
  final IconData simge;
  final String baslik;
  final String aciklama;
  final String durum;
  final bool hazir;
  final String engelMetni;
  final VoidCallback onTap;

  const _BelgeKarti({
    required this.isDark,
    required this.sira,
    required this.renk,
    required this.simge,
    required this.baslik,
    required this.aciklama,
    required this.durum,
    required this.hazir,
    required this.engelMetni,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final solgun = isDark ? Colors.white54 : Colors.black54;

    return Opacity(
      opacity: hazir ? 1 : 0.75,
      child: Material(
        color: isDark ? const Color(0xFF1E293B) : Colors.white,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () {
            if (hazir) {
              onTap();
              return;
            }
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(engelMetni)),
            );
          },
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: hazir
                    ? renk.withValues(alpha: 0.45)
                    : (isDark
                        ? const Color(0xFF334155)
                        : const Color(0xFFE2E8F0)),
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: renk.withValues(alpha: hazir ? 0.14 : 0.07),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(simge,
                      size: 21, color: hazir ? renk : solgun),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          // Sira numarasi: KDF once, BEP sonra.
                          Text(
                            '$sira. ',
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 14,
                              color: solgun,
                            ),
                          ),
                          Expanded(
                            child: Text(
                              baslik,
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 14.5,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        aciklama,
                        style: TextStyle(fontSize: 12, color: solgun),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Icon(
                            hazir
                                ? Icons.check_circle_outline
                                : Icons.info_outline,
                            size: 14,
                            color: hazir ? renk : solgun,
                          ),
                          const SizedBox(width: 5),
                          Expanded(
                            child: Text(
                              durum,
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: hazir ? renk : solgun,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          onPressed: hazir ? onTap : null,
                          style: FilledButton.styleFrom(
                            backgroundColor: renk,
                            visualDensity: VisualDensity.compact,
                          ),
                          icon: const Icon(Icons.description_outlined,
                              size: 17),
                          label: const Text('Belgeyi oluştur'),
                        ),
                      ),
                      if (!hazir) ...[
                        const SizedBox(height: 6),
                        Text(
                          engelMetni,
                          style: TextStyle(fontSize: 11, color: solgun),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 2. adımın satırı: yalnız "Yapıyor / Yapamıyor".
///
/// Eskiden aynı satırda dönem sonu değerlendirmesi de vardı; öğretmen
/// eylülde mevcut durumu işaretlerken haziranın sorusunu görüyordu.
/// Dönem sonu artık ayrı görünümde.
class _KabaSatiri extends StatelessWidget {
  final UniqueOutcomeHit hit;
  final bool? canDo;
  final bool enabled;
  final ValueChanged<bool> onCoarse;

  const _KabaSatiri({
    required this.hit,
    required this.canDo,
    required this.enabled,
    required this.onCoarse,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            hit.label,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13.5, height: 1.3),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: enabled ? () => onCoarse(true) : null,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF15803D),
                    backgroundColor: canDo == true
                        ? const Color(0xFFDCFCE7)
                        : Colors.transparent,
                    side: BorderSide(
                      color: canDo == true
                          ? const Color(0xFF15803D)
                          : const Color(0xFF86EFAC),
                    ),
                  ),
                  child: const Text('+ Yapıyor'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton(
                  onPressed: enabled ? () => onCoarse(false) : null,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFFB45309),
                    backgroundColor: canDo == false
                        ? const Color(0xFFFEF3C7)
                        : Colors.transparent,
                    side: BorderSide(
                      color: canDo == false
                          ? const Color(0xFFB45309)
                          : const Color(0xFFFCD34D),
                    ),
                  ),
                  child: const Text('− Yapamıyor'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Dönem sonu görünümünün satırı — TEK SEÇİM.
///
/// Checkbox değil ChoiceChip: üç seçenek birbirini dışlıyor; Checkbox
/// bağımsız aç/kapa izlenimi veriyordu. İşaretlenen değer PDF'in
/// "Sonuç" sütununa basılır.
class _DegerlendirmeSatiri extends StatelessWidget {
  final String amac;
  final BepEvalStatus? durum;
  final bool enabled;
  final ValueChanged<BepEvalStatus> onStatus;

  const _DegerlendirmeSatiri({
    required this.amac,
    required this.durum,
    required this.enabled,
    required this.onStatus,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            amac,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13.5, height: 1.3),
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 6,
            children: [
              for (final s in BepEvalStatus.values)
                ChoiceChip(
                  label: Text(
                    s.compactLabel,
                    style: const TextStyle(fontSize: 11.5),
                  ),
                  selected: durum == s,
                  onSelected: enabled ? (_) => onStatus(s) : null,
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
            ],
          ),
        ],
      ),
    );
  }
}
