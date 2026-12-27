import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/date_formatter.dart';
import '../../../core/utils/input_sanitizer.dart';
import '../../../core/widgets/responsive_bottom_sheet.dart';
import '../../../data/models/class_model.dart';
import '../presentation/views/student_import_preview_view.dart';
import '../../../shared/widgets/custom_app_bar.dart';
import '../widgets/bagli_veli_uyarisi.dart';
import '../../../data/repositories/silinen_sinif_deposu.dart';
import '../../../data/repositories/student_repository.dart';
import '../../auth_profile/providers/teacher_profile_provider.dart';
import '../../parent_portal/data/services/student_lifecycle_coordinator.dart';
import '../data/kadro_gozden_gecir.dart';
import '../data/mezuniyet.dart';
import '../providers/class_provider.dart';
import 'silinen_siniflar_ekrani.dart';
import 'student_list_screen.dart';
import '../../../core/support/hata_metni.dart';
import '../../../core/widgets/pencere_denetleyicileri.dart';

/// SınıfCepte - Sınıf Listesi ve Otomatik Kategori/Sıralama Yönetimi Ekranı
///
/// Özet'teki "Sınıflar" düğmesinden sayfa olarak açılır; rehberlik sınıfı
/// olmayan öğretmende "Sınıfım" sekmesi de bunu gösterir (26 Ekim 2026).
/// Bu yüzden kendi üst çubuğu var: sayfada geri düğmesi çıkar, sekmede
/// çıkmaz.
class ClassListScreen extends ConsumerWidget {
  const ClassListScreen({super.key});

  static Future<void> ac(BuildContext context) => Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const ClassListScreen()),
      );

  static const List<Color> _cardAccentColors = [
    Color(0xFF7B61FF), // Mor
    Color(0xFFFF8B66), // Turuncu
    Color(0xFFD96FF8), // Pembe/Mor
    Color(0xFFF25A7F), // Kırmızı/Koyu Pembe
    Color(0xFF63C6FF), // Cyan/Açık Mavi
    Color(0xFF38BDF8), // Mavi
    Color(0xFF10B981), // Yeşil
  ];

  /// Yeni Sınıf Ekle Modal Sheet
  void _showAddClassSheet(BuildContext context, WidgetRef ref) {
    final nameController = TextEditingController();
    // Ders alanı öğretmenin branşıyla açılır: boş geçilince her ekranda
    // "Genel Ders" görünüyordu. Öğretmen değiştirebilir (ikinci branş).
    final subjectController =
        TextEditingController(text: ref.read(teacherProfileProvider).branch.trim());
    final formKey = GlobalKey<FormState>();
    bool isHomeroom = false;

    ResponsiveBottomSheet.show(
      context: context,
      title: 'Yeni Sınıf Ekle',
      child: PencereDenetleyicileri(denetleyiciler: [nameController, subjectController], child: StatefulBuilder(
        builder: (context, setStateModal) {
          return Form(
            key: formKey,
            child: Column(
              children: [
                TextFormField(
                  controller: nameController,
                  autofocus: true,
                  maxLength: 50,
                  decoration: const InputDecoration(
                    labelText: 'Sınıf Adı',
                    hintText: 'Örn: 5-A',
                    prefixIcon: Icon(Icons.class_rounded),
                  ),
                  onChanged: (val) {
                    nameController.text = InputSanitizer.cleanClassName(val);
                    nameController.selection = TextSelection.fromPosition(
                      TextPosition(offset: nameController.text.length),
                    );
                  },
                  validator: (val) {
                    if (val == null || val.trim().isEmpty) {
                      return 'Sınıf adı zorunludur';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 14),
                TextFormField(
                  controller: subjectController,
                  maxLength: 60,
                  decoration: const InputDecoration(
                    labelText: 'Ders / Branş',
                    hintText: 'Örn: Matematik',
                    prefixIcon: Icon(Icons.book_rounded),
                  ),
                ),
                const SizedBox(height: 14),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    'Rehberlik / Şube Sınıfım',
                    style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                  ),
                  subtitle: const Text(
                    'Bu sınıfı resmî şube rehberlik sınıfınız olarak atar.',
                    style: TextStyle(fontSize: 12),
                  ),
                  value: isHomeroom,
                  activeTrackColor: AppColors.primary,
                  onChanged: (val) => setStateModal(() => isHomeroom = val),
                ),
                const SizedBox(height: 20),
                ElevatedButton(
                  onPressed: () async {
                    if (formKey.currentState!.validate()) {
                      final success = await ref.read(classListProvider.notifier).addClass(
                            name: nameController.text.trim(),
                            subject: subjectController.text.trim(),
                            academicYear: AppDateFormatter.academicYearLabel(),
                            isHomeroom: isHomeroom,
                          );

                      if (context.mounted) {
                        Navigator.pop(context);
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              success ? 'Sınıf başarıyla eklendi! 🚀' : 'Sınıf eklenirken bir hata oluştu.',
                            ),
                            backgroundColor: success ? Colors.green : Colors.red,
                          ),
                        );
                      }
                    }
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    foregroundColor: Colors.white,
                    minimumSize: const Size(double.infinity, 42),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  child: const Text('Sınıfı Kaydet', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                ),
              ],
            ),
          );
        },
      )),
    );
  }

  /// Sınıf Düzenle Modal Sheet
  void _showEditClassSheet(BuildContext context, WidgetRef ref, ClassModel classModel) {
    final nameController = TextEditingController(text: classModel.name);
    final subjectController = TextEditingController(text: classModel.subject);
    final formKey = GlobalKey<FormState>();
    bool isHomeroom = classModel.isHomeroom;

    ResponsiveBottomSheet.show(
      context: context,
      title: '${classModel.name} Sınıfını Düzenle',
      child: PencereDenetleyicileri(denetleyiciler: [nameController, subjectController], child: StatefulBuilder(
        builder: (context, setStateModal) {
          return Form(
            key: formKey,
            child: Column(
              children: [
                TextFormField(
                  controller: nameController,
                  autofocus: true,
                  maxLength: 50,
                  decoration: const InputDecoration(
                    labelText: 'Sınıf Adı',
                    prefixIcon: Icon(Icons.class_rounded),
                  ),
                  onChanged: (val) {
                    nameController.text = InputSanitizer.cleanClassName(val);
                    nameController.selection = TextSelection.fromPosition(
                      TextPosition(offset: nameController.text.length),
                    );
                  },
                  validator: (val) {
                    if (val == null || val.trim().isEmpty) {
                      return 'Sınıf adı zorunludur';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 14),
                TextFormField(
                  controller: subjectController,
                  maxLength: 60,
                  decoration: const InputDecoration(
                    labelText: 'Ders / Branş',
                    hintText: 'Örn: Matematik',
                    prefixIcon: Icon(Icons.book_rounded),
                  ),
                ),
                const SizedBox(height: 14),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    'Rehberlik / Şube Sınıfım',
                    style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                  ),
                  subtitle: const Text(
                    'Bu sınıfı resmî şube rehberlik sınıfınız olarak atar.',
                    style: TextStyle(fontSize: 12),
                  ),
                  value: isHomeroom,
                  activeTrackColor: AppColors.primary,
                  onChanged: (val) => setStateModal(() => isHomeroom = val),
                ),
                const SizedBox(height: 20),
                ElevatedButton(
                  onPressed: () async {
                    if (formKey.currentState!.validate()) {
                      final success = await ref.read(classListProvider.notifier).updateClass(
                            id: classModel.id!,
                            name: nameController.text.trim(),
                            subject: subjectController.text.trim(),
                            academicYear: classModel.academicYear,
                            description: classModel.description,
                            isHomeroom: isHomeroom,
                          );

                      if (context.mounted) {
                        Navigator.pop(context);
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              success ? 'Sınıf bilgileri güncellendi! ✏️' : 'Güncelleme hatası oluştu.',
                            ),
                            backgroundColor: success ? Colors.green : Colors.red,
                          ),
                        );
                      }
                    }
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    foregroundColor: Colors.white,
                    minimumSize: const Size(double.infinity, 42),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  child: const Text('Bilgileri Güncelle', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                ),
              ],
            ),
          );
        },
      )),
    );
  }

  /// Rehberlik Sınıfı Seçme / Belirleme Modal Sheet'i
  void _showSelectHomeroomSheet(BuildContext context, WidgetRef ref, List<ClassModel> classes) {
    if (classes.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Lütfen önce bir sınıf ekleyin!')),
      );
      return;
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final currentHomeroom = classes.where((c) => c.isHomeroom).firstOrNull;
    int? selectedId = currentHomeroom?.id ?? classes.first.id;

    ResponsiveBottomSheet.show(
      context: context,
      title: 'Rehberlik Sınıfınızı Seçin',
      builder: (ctx, setStateModal) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.amber.withValues(alpha: isDark ? 0.15 : 0.1),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.amber.withValues(alpha: 0.3)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.stars_rounded, color: Colors.amber, size: 22),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Şube rehber öğretmenliğini yürüttüğünüz sınıfı seçin. Resmî evraklar, oturma planı ve veli portalı bu sınıfınız üzerinden yönetilir.',
                      style: TextStyle(
                        fontSize: 12,
                        color: isDark ? Colors.amber.shade200 : Colors.amber.shade900,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            Text(
              'Sınıflarınız:',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: isDark ? Colors.white70 : Colors.black87,
              ),
            ),
            const SizedBox(height: 8),

            // Sınıf Listesi
            ...classes.map((c) {
              final isSelected = selectedId == c.id;
              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                decoration: BoxDecoration(
                  color: isSelected
                      ? AppColors.primary.withValues(alpha: 0.12)
                      : (isDark ? Colors.white.withValues(alpha: 0.04) : Colors.black.withValues(alpha: 0.03)),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: isSelected ? AppColors.primary : (isDark ? Colors.white12 : Colors.black12),
                    width: isSelected ? 1.5 : 1,
                  ),
                ),
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => setStateModal(() => selectedId = c.id),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    child: Row(
                      children: [
                        Icon(
                          isSelected ? Icons.radio_button_checked : Icons.radio_button_off,
                          color: isSelected ? AppColors.primary : (isDark ? Colors.white38 : Colors.black38),
                          size: 20,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            c.name,
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 15,
                              color: isDark ? Colors.white : Colors.black87,
                            ),
                          ),
                        ),
                        if (c.isHomeroom)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: Colors.amber.withValues(alpha: 0.2),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: const Text(
                              'Mevcut Şube',
                              style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.amber),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              );
            }),
          ],
        );
      },
      bottomActionBuilder: (ctx, setStateModal) {
        return ElevatedButton.icon(
          onPressed: selectedId == null
              ? null
              : () async {
                  // denetim: orelse-yok — selectedId bu listeden seçildi
                  final targetClass = classes.firstWhere((c) => c.id == selectedId);
                  Navigator.pop(ctx);

                  await ref.read(classListProvider.notifier).setHomeroomClass(selectedId!);

                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text('${targetClass.name} Rehberlik Sınıfınız olarak belirlendi! 🌟'),
                        backgroundColor: AppColors.primary,
                        behavior: SnackBarBehavior.floating,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                    );

                    // Doğrudan sınıfın sayfasına
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => StudentListScreen(classModel: targetClass),
                      ),
                    );
                  }
                },
          icon: const Icon(Icons.check_rounded, size: 20),
          label: const Text('Kaydet ve Aç', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.primary,
            foregroundColor: Colors.white,
            minimumSize: const Size(double.infinity, 46),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            elevation: 0,
          ),
        );
      },
    );
  }

  /// Yıl sonu sınıf atlatma (22 Aralık 2026: mezun sınıflar).
  ///
  /// Eskiden bütün sınıfların numarası bir artıyordu; 8-A 9-A oluyor,
  /// mezunların veli bağları sonsuza kadar sürüyordu. Kullanıcı kararı:
  /// mezun sınıflar (okul türüne göre 4/8/12 işaretli gelir, öğretmen
  /// değiştirebilir) atlatılmaz; velilerin bağları ve kodları kapanır,
  /// velilere "mezun oldu" söylenir; sınıf olduğu gibi kalır.
  void _showUpgradeConfirmation(BuildContext context, WidgetRef ref) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    // Eski okul sınıfları atlatılmaz.
    final siniflar = [
      for (final c in ref.read(classListProvider).valueOrNull ?? const <ClassModel>[])
        if (c.id != null && !c.eskiOkulda) c,
    ]..sort((a, b) => a.name.compareTo(b.name));
    final mezunlar = varsayilanMezunlar(siniflar, ref.read(teacherProfileProvider).schoolType);
    final yazi = isDark ? Colors.white : AppColors.textPrimaryLight;
    final soluk = isDark ? Colors.white70 : AppColors.textSecondaryLight;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialog) => AlertDialog(
          backgroundColor: isDark ? AppColors.darkCardBackground : AppColors.lightCardBackground,
          title: Text('Sınıfları Atlat (Yıl Sonu)', style: TextStyle(color: yazi, fontWeight: FontWeight.bold)),
          content: SizedBox(
            width: double.maxFinite,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Sınıfların adındaki sayı bir artar (5-A → 6-A). Mezun olan sınıfları işaretleyin: '
                  'onlar atlatılmaz, velilerinin bağlantısı ve kodları kapanır, velilere "mezun oldu" '
                  'bilgisi gider. Mezun sınıf telefonda olduğu gibi kalır; sonra silebilirsiniz.',
                  style: TextStyle(color: soluk, fontSize: 13, height: 1.4),
                ),
                const SizedBox(height: 10),
                Text('MEZUN OLANLAR',
                    style: TextStyle(color: soluk, fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 0.6)),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final c in siniflar)
                        CheckboxListTile(
                          key: ValueKey('mezun_${c.id}'),
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          controlAffinity: ListTileControlAffinity.leading,
                          value: mezunlar.contains(c.id),
                          onChanged: (v) => setDialog(() => v == true ? mezunlar.add(c.id!) : mezunlar.remove(c.id)),
                          title: Text(c.name, style: TextStyle(color: yazi, fontSize: 14, fontWeight: FontWeight.w600)),
                          subtitle: Text(
                            mezunlar.contains(c.id) ? 'Mezun: atlatılmaz, veli bağları kapanır' : 'Atlatılır',
                            style: TextStyle(color: soluk, fontSize: 11.5),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                Text('Bu işlem geri alınamaz.', style: TextStyle(color: soluk, fontSize: 12, fontWeight: FontWeight.w600)),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text('İptal', style: TextStyle(color: soluk)),
            ),
            ElevatedButton(
              key: const ValueKey('atlat_onay'),
              onPressed: () {
                Navigator.of(ctx).pop();
                _siniflariAtlat(context, ref, Set.of(mezunlar));
              },
              style: ElevatedButton.styleFrom(backgroundColor: AppColors.primary, foregroundColor: Colors.white),
              child: const Text('Sınıfları Atlat'),
            ),
          ],
        ),
      ),
    );
  }

  /// Mezun sınıfların veli bağlarını kapatır, ötekileri atlatır.
  Future<void> _siniflariAtlat(BuildContext context, WidgetRef ref, Set<int> mezunlar) async {
    final messenger = ScaffoldMessenger.of(context);
    final teacher = ref.read(teacherProfileProvider);
    final coordinator = ref.read(studentLifecycleCoordinatorProvider);
    var veli = 0;
    var bulutTamam = true;
    for (final id in mezunlar) {
      final ogrenciler = await StudentRepository().getStudentsByClassId(id);
      final sonuc = await coordinator.handleClassGraduation(
        studentIds: [for (final o in ogrenciler) if (o.id != null) o.id!],
        teacherUid: teacher.id,
      );
      veli += sonuc.affectedParents;
      if (!sonuc.cloudSynced) bulutTamam = false;
    }
    final atlatilan = [
      for (final c in ref.read(classListProvider).valueOrNull ?? const <ClassModel>[])
        if (c.id != null && !mezunlar.contains(c.id) && !c.eskiOkulda) c.id!,
    ];
    final ok = await ref.read(classListProvider.notifier).upgradeAllClasses(mezunlar: mezunlar);
    // Kadro geçen yıldan kalır; Veliler sayfası gözden geçirmeyi hatırlatır (Ö8).
    if (ok) await KadroGozdenGecir.isaretle(atlatilan);
    messenger.showSnackBar(SnackBar(
      content: Text(!ok
          ? 'Sınıflar atlatılamadı. Lütfen tekrar deneyin.'
          : !bulutTamam
              ? 'Sınıflar atlatıldı. İnternet yok; mezunların veli bağlantıları internet gelince '
                  'kendiliğinden kapanacak.'
              : mezunlar.isEmpty
                  ? 'Sınıflar bir üst sınıfa taşındı.'
                  : 'Sınıflar taşındı; ${mezunlar.length} mezun sınıfta $veli veli bağlantısı kapatıldı.'),
      backgroundColor: ok && bulutTamam ? const Color(0xFF10B981) : Colors.orange,
      duration: const Duration(seconds: 6),
    ));
  }

  void _showMoreActionsSheet(BuildContext context, WidgetRef ref) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: isDark ? AppColors.darkCardBackground : Colors.white,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 20),
                decoration: BoxDecoration(
                  color: Colors.grey.shade300,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              ListTile(
                leading: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFF512F).withValues(alpha: 0.1),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.picture_as_pdf_rounded, color: Color(0xFFFF512F)),
                ),
                title: const Text('PDF / Excel İle Sınıf Yükle', style: TextStyle(fontWeight: FontWeight.bold)),
                subtitle: const Text('WhatsApp\'tan paylaşın veya e-Okul PDF / Excel seçin'),
                onTap: () {
                  Navigator.pop(ctx);
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const StudentImportPreviewView(autoPickPdf: true),
                    ),
                  );
                },
              ),
              const SizedBox(height: 8),
              ListTile(
                leading: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppColors.primary.withValues(alpha: 0.1),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(Icons.upgrade_rounded, color: AppColors.primary),
                ),
                title: const Text('Yıl Sonu: Sınıfları Atlat', style: TextStyle(fontWeight: FontWeight.bold)),
                subtitle: const Text('Tüm sınıfları bir üst kademeye taşı'),
                onTap: () {
                  Navigator.pop(ctx);
                  _showUpgradeConfirmation(context, ref);
                },
              ),
              // Ö2: yalnız saklanan silinmiş sınıf varken.
              if ((ref.read(silinenSiniflarProvider).valueOrNull ?? const []).isNotEmpty) ...[
                const SizedBox(height: 8),
                ListTile(
                  key: const ValueKey('silinen_siniflar_satiri'),
                  leading: Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.grey.withValues(alpha: 0.15),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(Icons.restore_from_trash_rounded, color: isDark ? Colors.white70 : Colors.black54),
                  ),
                  title: const Text('Silinen sınıflar', style: TextStyle(fontWeight: FontWeight.bold)),
                  subtitle: Text(
                    '${ref.read(silinenSiniflarProvider).valueOrNull!.length} sınıf · 30 gün içinde geri alınabilir',
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    SilinenSiniflarEkrani.ac(context);
                  },
                ),
              ],
              const SizedBox(height: 10),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final classListAsync = ref.watch(classListProvider);
    // ⋮ menüsündeki "Silinen sınıflar" satırı açılınca hazır olsun.
    ref.watch(silinenSiniflarProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final siniflar = classListAsync.valueOrNull ?? const <ClassModel>[];
    final rehberlikSecilmemis = siniflar.isNotEmpty && !siniflar.any((c) => c.isHomeroom);

    return Scaffold(
      backgroundColor: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
      appBar: const CustomAppBar(
        title: 'Sınıflarım',
        subtitle: 'Derse girdiğiniz sınıflar ve öğrenciler',
      ),
      body: SafeArea(
        child: Column(
          children: [
            // ÜST AKSİYON BUTONLARI (Sınıf Ekle & PDF İçe Aktar & Diğer)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                children: [
                  // + Sınıf Ekle Butonu
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: () => _showAddClassSheet(context, ref),
                      icon: const Icon(Icons.add_rounded, size: 18, color: Colors.white),
                      label: const Text(
                        'Yeni Sınıf Ekle',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.primary,
                        foregroundColor: Colors.white,
                        elevation: 2,
                        shadowColor: AppColors.primary.withValues(alpha: 0.3),
                        minimumSize: const Size(0, 44),
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),

                  // 📄 PDF / Excel Liste Yükle Butonu
                  Container(
                    decoration: BoxDecoration(
                      color: isDark ? const Color(0xFF1E293B) : Colors.white,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: const Color(0xFFFF512F).withValues(alpha: isDark ? 0.5 : 0.35),
                        width: 1.2,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: const Color(0xFFFF512F).withValues(alpha: isDark ? 0.2 : 0.08),
                          blurRadius: 6,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                    child: IconButton(
                      icon: const Icon(Icons.picture_as_pdf_rounded, color: Color(0xFFFF512F), size: 19),
                      tooltip: 'WhatsApp, PDF veya Excel ile sınıf yükle',
                      onPressed: () {
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => const StudentImportPreviewView(autoPickPdf: true),
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(width: 8),

                  // Daha fazla seçenek (Alt Menü)
                  Container(
                    decoration: BoxDecoration(
                      color: isDark ? const Color(0xFF1E293B) : Colors.white,
                      shape: BoxShape.circle,
                      border: Border.all(color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: isDark ? 0.2 : 0.05),
                          blurRadius: 6,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                    child: IconButton(
                      icon: Icon(Icons.more_vert_rounded, color: isDark ? Colors.white70 : const Color(0xFF1E293B), size: 20),
                      tooltip: 'Diğer İşlemler',
                      onPressed: () => _showMoreActionsSheet(context, ref),
                    ),
                  ),
                ],
              ),
            ),

            // Ders programı buradan kalktı (26 Ekim 2026): alt çubukta kendi
            // sekmesi var. Rehberlik sınıfı seçilmemişse "Sınıfım" sekmesinin
            // neyi açacağı söylenir.
            if (rehberlikSecilmemis)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                child: Container(
                  key: const ValueKey('rehberlik_sec_notu'),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: AppColors.primary.withValues(alpha: isDark ? 0.18 : 0.08),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.star_rounded, size: 18, color: AppColors.primary),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Rehberlik sınıfınızı seçin: sınıf kartındaki ⋮ › Rehberlik Sınıfı Yap. '
                          'Alt çubuktaki "Sınıfım" o sınıfı açar.',
                          style: TextStyle(
                            fontSize: 12,
                            height: 1.4,
                            color: isDark ? Colors.white70 : const Color(0xFF334155),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),

            // Sınıflar İçerik Alanı
            Expanded(
              child: Container(
                width: double.infinity,
                decoration: BoxDecoration(
                  color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
                ),
                child: RefreshIndicator(
                  onRefresh: () async {
                    try {
                      await ref.read(classListProvider.notifier).loadClasses();
                    } catch (e, stackTrace) {
                      debugPrint('Sınıf listesi yenileme hatası: $e\n$stackTrace');
                    }
                  },
                  child: classListAsync.when(
                    loading: () => const Center(
                      child: CircularProgressIndicator(color: AppColors.primary),
                    ),
                    error: (err, stack) => Center(
                      child: Text(
                        hataMetni('Sınıflar yüklenemedi', err),
                        style: TextStyle(color: isDark ? Colors.white70 : Colors.black87),
                      ),
                    ),
                    data: (classes) {
                      if (classes.isEmpty) {
                        return _buildEmptyState(context, ref);
                      }

                      // Gruplanmış ve Sıralanmış Sınıf Liste Widget'larını Oluştur
                      final groupedWidgets = _buildGroupedClassList(context, ref, classes, isDark);

                      return ListView(
                        padding: const EdgeInsets.fromLTRB(20, 20, 20, 90),
                        children: groupedWidgets,
                      );
                    },
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Sınıfları Derecelerine Göre (5, 6, 7...) Gruplayan ve Sıralayan Fonksiyon
  List<Widget> _buildGroupedClassList(
    BuildContext context,
    WidgetRef ref,
    List<ClassModel> allClasses,
    bool isDark,
  ) {
    final Map<String, List<ClassModel>> groups = {};

    // Rehberlik sınıfı gruplara girmez: en üstte kendi kartında durur
    // (aynı sınıf iki yerde görünmesin).
    // Eski okul sınıfları (tayin, A4) en altta kendi grubunda.
    for (var item in allClasses.where((c) => !c.isHomeroom && !c.eskiOkulda)) {
      // Sınıf adından seviye önekini al (Örn: "5-A" -> "5", "Hazırlık" -> "Hazırlık")
      final parts = item.name.split('-');
      final gradeLevel = parts.isNotEmpty ? parts.first.trim() : 'Diğer';

      if (!groups.containsKey(gradeLevel)) {
        groups[gradeLevel] = [];
      }
      groups[gradeLevel]!.add(item);
    }

    // Grupları Sayısal Olarak Sırala (5, 6, 7, 8...)
    final sortedGroupKeys = groups.keys.toList();
    sortedGroupKeys.sort((a, b) {
      final intA = int.tryParse(a);
      final intB = int.tryParse(b);
      if (intA != null && intB != null) {
        return intA.compareTo(intB);
      }
      return a.compareTo(b);
    });

    final homeroomClass = allClasses.where((c) => c.isHomeroom && !c.eskiOkulda).firstOrNull;
    List<Widget> widgets = [];

    // ⭐ Rehberlik sınıfı en üstte
    if (homeroomClass != null) {
      widgets.add(_buildHomeroomCard(context, ref, homeroomClass, isDark));
    } else {
      widgets.add(_buildNoHomeroomBanner(context, ref, allClasses, isDark));
    }

    int colorIndex = 0;

    for (var grade in sortedGroupKeys) {
      // denetim: zorla-harita — sortedGroupKeys = groups.keys.
      final classList = groups[grade]!;

      // Şubeleri kendi içinde alfabetik sırala (A, B, C...)
      classList.sort((a, b) => a.name.compareTo(b.name));

      // Grup Başlık Widget'ı (Örn: "5. Sınıflar" | "5 Sınıf")
      widgets.add(
        Padding(
          padding: const EdgeInsets.only(top: 14.0, bottom: 10.0, left: 4.0, right: 4.0),
          child: Row(
            children: [
              Text(
                RegExp(r'^\d+$').hasMatch(grade) ? '$grade. Sınıflar' : '$grade Sınıfları',
                style: const TextStyle(
                  fontWeight: FontWeight.w900,
                  fontSize: 15,
                  color: Color(0xFF64748B),
                ),
              ),
              const Spacer(),
              Text(
                '${classList.length} Sınıf',
                style: TextStyle(
                  color: isDark ? Colors.white38 : Colors.grey.shade400,
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
        ),
      );

      // Sınıf Kartları (2 Sütunlu Grid Görünümü İçin Wrap)
      widgets.add(
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: classList.map((classItem) {
            final cardColor = _cardAccentColors[colorIndex % _cardAccentColors.length];
            colorIndex++;
            return SizedBox(
              width: (MediaQuery.sizeOf(context).width - 40 - 12) / 2,
              child: _buildClassCard(context, ref, classItem, cardColor, isDark),
            );
          }).toList(),
        ),
      );
      widgets.add(const SizedBox(height: 16));
    }

    // Tayinde eski okulda kalan sınıflar (A4, 22 Aralık 2026): veriler
    // açılır, veli bölümü kapalı.
    final eskiOkullar = <String, List<ClassModel>>{};
    for (final c in allClasses.where((c) => c.eskiOkulda)) {
      (eskiOkullar[c.eskiOkul!] ??= []).add(c);
    }
    for (final okul in eskiOkullar.keys.toList()..sort()) {
      final liste = eskiOkullar[okul]!..sort((a, b) => a.name.compareTo(b.name));
      widgets.add(
        Padding(
          key: ValueKey('eski_okul_grubu_$okul'),
          padding: const EdgeInsets.only(top: 14.0, bottom: 10.0, left: 4.0, right: 4.0),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Eski okul: $okul',
                  style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15, color: Color(0xFF94A3B8)),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Text(
                '${liste.length} Sınıf',
                style: TextStyle(
                  color: isDark ? Colors.white38 : Colors.grey.shade400,
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
        ),
      );
      widgets.add(
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            for (final c in liste)
              SizedBox(
                width: (MediaQuery.sizeOf(context).width - 40 - 12) / 2,
                child: Opacity(
                  opacity: 0.7,
                  child: _buildClassCard(context, ref, c, const Color(0xFF94A3B8), isDark),
                ),
              ),
          ],
        ),
      );
      widgets.add(const SizedBox(height: 16));
    }

    return widgets;
  }

  /// ⭐ Rehberlik sınıfı kartı: listenin en üstünde, sınıf sayfasını açar.
  ///
  /// Eskiden burada "REHBERLİK & ŞUBE MERKEZİ" bandı vardı ve ayrı bir
  /// "Sınıfım" merkezini açıyordu; aynı sınıf aşağıdaki gruplarda bir kez
  /// daha duruyordu. Artık tek kart ve her sınıfla aynı sınıf sayfası
  /// (kullanıcı kararı, 18 Ekim 2026).
  Widget _buildHomeroomCard(
    BuildContext context,
    WidgetRef ref,
    ClassModel homeroomClass,
    bool isDark,
  ) {
    final ders = homeroomClass.subject.trim();
    final ad = ders.isNotEmpty && ders != 'Genel Ders'
        ? '${homeroomClass.name} · $ders'
        : homeroomClass.name;

    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Material(
        color: isDark ? const Color(0xFF1E1B4B) : const Color(0xFFEEF2FF),
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          key: const ValueKey('rehberlik_sinifi_karti'),
          borderRadius: BorderRadius.circular(16),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => StudentListScreen(classModel: homeroomClass)),
          ),
          child: Container(
            padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: isDark ? const Color(0xFF4338CA) : const Color(0xFFC7D2FE),
              ),
            ),
            child: Row(
              children: [
                const Icon(Icons.stars_rounded, color: Colors.amber, size: 28),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Rehberlik sınıfım',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: isDark ? const Color(0xFFA5B4FC) : const Color(0xFF4338CA),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        ad,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w900,
                          color: isDark ? Colors.white : const Color(0xFF1E1B4B),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Öğrenciler, veliler, devamsızlık ve şube evrakları',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: isDark ? Colors.white60 : const Color(0xFF475569),
                        ),
                      ),
                    ],
                  ),
                ),
                _sinifMenusu(context, ref, homeroomClass, isDark),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 📌 Rehberlik Sınıfı Belirlenmemişse Gösterilen Rehber Kartı
  Widget _buildNoHomeroomBanner(
    BuildContext context,
    WidgetRef ref,
    List<ClassModel> classes,
    bool isDark,
  ) {
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: isDark
              ? [const Color(0xFF271A0C), const Color(0xFF451A03)]
              : [const Color(0xFFFFFBEB), const Color(0xFFFEF3C7)],
        ),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: isDark ? const Color(0xFF92400E) : const Color(0xFFFDE68A),
          width: 1.5,
        ),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () => _showSelectHomeroomSheet(context, ref, classes),
          borderRadius: BorderRadius.circular(18),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.amber.withValues(alpha: isDark ? 0.25 : 0.35),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.stars_rounded, color: Colors.amber, size: 22),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Rehberlik Sınıfınızı Belirleyin',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: isDark ? Colors.amber.shade100 : Colors.amber.shade900,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Şube evrakları ve veli portalı için sınıf atayın.',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          color: isDark ? Colors.amber.shade200.withValues(alpha: 0.8) : Colors.amber.shade800,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                ElevatedButton(
                  onPressed: () => _showSelectHomeroomSheet(context, ref, classes),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    minimumSize: const Size(0, 34),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  child: const Text('Belirle', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildClassCard(
    BuildContext context,
    WidgetRef ref,
    ClassModel classModel,
    Color accentColor,
    bool isDark,
  ) {
    return Container(
      height: 64,
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0),
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.2 : 0.03),
            blurRadius: 8,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: InkWell(
        onTap: () {
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => StudentListScreen(classModel: classModel),
            ),
          );
        },
        borderRadius: BorderRadius.circular(16),
        child: Row(
          children: [
            // Sol Renkli Şerit
            Container(
              width: 5,
              decoration: BoxDecoration(
                color: accentColor,
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(16),
                  bottomLeft: Radius.circular(16),
                ),
              ),
            ),
            const SizedBox(width: 12),

            // Sınıf Adı ve Ders / Rehberlik Bilgisi
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // 1. Sınıf Adı (5-A, 5-B) & Rehberlik Yıldızı
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          classModel.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 16.5,
                            fontWeight: FontWeight.w800,
                            color: isDark ? Colors.white : const Color(0xFF0F172A),
                          ),
                        ),
                      ),
                      if (classModel.isHomeroom) ...[
                        const SizedBox(width: 4),
                        const Icon(
                          Icons.stars_rounded,
                          size: 15,
                          color: AppColors.primary,
                        ),
                      ],
                    ],
                  ),

                  // 2. Alt Bilgi: Rehberlik Rozeti veya Ders Adı
                  if (classModel.isHomeroom)
                    Text(
                      classModel.subject.isNotEmpty && classModel.subject != 'Genel Ders'
                          ? 'Rehberlik • ${classModel.subject}'
                          : 'Rehberlik Sınıfı',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.primary,
                      ),
                    )
                  else if (classModel.subject.isNotEmpty && classModel.subject != 'Genel Ders')
                    Text(
                      classModel.subject,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                      ),
                    ),
                ],
              ),
            ),

            // Seçenekler Menüsü
            _sinifMenusu(context, ref, classModel, isDark),
            const SizedBox(width: 6),
          ],
        ),
      ),
    );
  }

  /// Sınıf kartı ⋮ menüsü: rehberlik sınıfı yap / çıkar, düzenle, sil.
  Widget _sinifMenusu(
    BuildContext context,
    WidgetRef ref,
    ClassModel classModel,
    bool isDark,
  ) {
    return PopupMenuButton<String>(
      icon: Icon(Icons.more_vert_rounded, color: isDark ? Colors.white54 : Colors.black45, size: 19),
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(),
      color: isDark ? const Color(0xFF1E293B) : Colors.white,
      onSelected: (value) async {
        if (value == 'edit') {
          _showEditClassSheet(context, ref, classModel);
        } else if (value == 'delete') {
          _confirmDelete(context, ref, classModel.id!, classModel.name);
        } else if (value == 'set_homeroom') {
          await ref.read(classListProvider.notifier).setHomeroomClass(classModel.id!);
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text('${classModel.name} Rehberlik Sınıfınız olarak belirlendi! 🌟'),
                backgroundColor: AppColors.primary,
              ),
            );
          }
        } else if (value == 'clear_homeroom') {
          await ref.read(classListProvider.notifier).clearHomeroomClass(classModel.id!);
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text('${classModel.name} rehberlik sınıfı unvanı kaldırıldı.'),
              ),
            );
          }
        }
      },
      itemBuilder: (context) => [
        if (!classModel.isHomeroom)
          const PopupMenuItem(
            value: 'set_homeroom',
            child: Row(
              children: [
                Icon(Icons.stars_rounded, color: AppColors.primary, size: 17),
                SizedBox(width: 8),
                Text('Rehberlik Sınıfı Yap'),
              ],
            ),
          )
        else
          const PopupMenuItem(
            value: 'clear_homeroom',
            child: Row(
              children: [
                Icon(Icons.star_border_rounded, size: 17),
                SizedBox(width: 8),
                Text('Rehberlikten Çıkar'),
              ],
            ),
          ),
        const PopupMenuItem(
          value: 'edit', 
          child: Row(children: [Icon(Icons.edit_rounded, size: 17), SizedBox(width: 8), Text('Düzenle')]),
        ),
        const PopupMenuItem(
          value: 'delete', 
          child: Row(children: [Icon(Icons.delete_rounded, color: Colors.redAccent, size: 17), SizedBox(width: 8), Text('Sil', style: TextStyle(color: Colors.redAccent))]),
        ),
      ],
    );
  }

  Widget _buildEmptyState(BuildContext context, WidgetRef ref) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: AppColors.primary.withValues(alpha: 0.15),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.school_outlined,
                size: 54,
                color: AppColors.primary,
              ),
            ),
            const SizedBox(height: 20),
            Text(
              'Henüz Sınıf Bulunmuyor',
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.bold,
                color: isDark ? Colors.white : AppColors.textPrimaryLight,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              'Manuel sınıf ekleyebilir, WhatsApp\'taki PDF\'yi paylaşabilir veya e-Okul dosyasından yükleyebilirsiniz.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: isDark ? AppColors.textSecondaryDark : AppColors.textSecondaryLight,
                fontSize: 14,
              ),
            ),
            const SizedBox(height: 24),
            Row(
              children: [
                Expanded(
                  child: ElevatedButton(
                    onPressed: () => _showAddClassSheet(context, ref),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
                      visualDensity: VisualDensity.compact,
                    ),
                    child: const Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.add_rounded, size: 18),
                        SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            'Manuel Sınıf Ekle',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => const StudentImportPreviewView(autoPickPdf: true),
                        ),
                      );
                    },
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
                      visualDensity: VisualDensity.compact,
                    ),
                    child: const Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.picture_as_pdf_rounded,
                          size: 18,
                          color: Color(0xFFFF512F),
                        ),
                        SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            'PDF İle Sınıf Aktar',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// Sınıfı siler; ÖNCE öğrencilerin veli erişimini kapatır.
  ///
  /// 1 Aralık 2026: silme yalnız telefondaki satırı siliyordu. Kodlar açık,
  /// buluttaki veli bağları ayakta kalıyordu; veli silinmiş sınıfın
  /// kutusuna yazıyor, mesajlar öğretmene hiç ulaşmıyordu.
  Future<void> _sinifiSil(BuildContext context, WidgetRef ref, int classId, String className) async {
    final messenger = ScaffoldMessenger.of(context);
    final teacher = ref.read(teacherProfileProvider);
    final coordinator = ref.read(studentLifecycleCoordinatorProvider);
    final ogrenciler = await StudentRepository().getStudentsByClassId(classId);
    final sonuc = await coordinator.handleClassDeletion(
      studentIds: [for (final o in ogrenciler) if (o.id != null) o.id!],
      teacherUid: teacher.id,
    );
    await ref.read(classListProvider.notifier).deleteClass(classId);
    ref.invalidate(silinenSiniflarProvider);
    // Ö2: 30 gün geri alınabilir; bildirimdeki düğme hemen geri alır.
    final depo = ref.read(silinenSinifDeposuProvider);
    final kayit = (await depo.liste()).where((s) => s.sinifId == classId).firstOrNull;
    final veli = !sonuc.cloudSynced
        ? ' İnternet yok; velilerin bağlantısı internet gelince kendiliğinden kapanacak.'
        : sonuc.affectedParents > 0
            ? ' ${sonuc.affectedParents} veli bağlantısı kapatıldı.'
            : '';
    messenger.showSnackBar(
      SnackBar(
        content: Text('$className silindi.$veli 30 gün içinde geri alabilirsiniz.'),
        backgroundColor: sonuc.cloudSynced ? const Color(0xFF10B981) : Colors.orange,
        duration: const Duration(seconds: 7),
        action: kayit == null
            ? null
            : SnackBarAction(
                label: 'GERİ AL',
                textColor: Colors.white,
                onPressed: () async {
                  final hata = await depo.geriAl(kayit.kimlik);
                  ref.invalidate(silinenSiniflarProvider);
                  if (hata == null) await ref.read(classListProvider.notifier).loadClasses();
                  messenger.showSnackBar(SnackBar(
                    content: Text(hata ?? '$className geri alındı. Velileri yeniden bağlamak için yeni kod verin.'),
                    duration: const Duration(seconds: 5),
                  ));
                },
              ),
      ),
    );
  }

  void _confirmDelete(BuildContext context, WidgetRef ref, int classId, String className) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final veliSayisi = () async {
      final ogrenciler = await StudentRepository().getStudentsByClassId(classId);
      return ref.read(studentLifecycleCoordinatorProvider).bagliVeliSayisi(
            studentIds: [for (final o in ogrenciler) if (o.id != null) o.id!],
            teacherUid: ref.read(teacherProfileProvider).id,
          );
    }();

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: isDark ? AppColors.darkCardBackground : AppColors.lightCardBackground,
        title: Text(
          '$className Sınıfını Sil',
          style: TextStyle(color: isDark ? Colors.white : AppColors.textPrimaryLight),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Sınıf ve öğrencilerinin bütün kayıtları silinir; velilerin bağlantısı kapanır. '
              '30 gün içinde Sınıflar ⋮ → Silinen sınıflar\'dan geri alabilirsiniz.',
              style: TextStyle(color: isDark ? Colors.white70 : AppColors.textSecondaryLight),
            ),
            BagliVeliUyarisi(sayi: veliSayisi, metin: sinifSilmeVeliMetni),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text('İPTAL', style: TextStyle(color: isDark ? Colors.white60 : Colors.black54)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () {
              Navigator.of(ctx).pop();
              _sinifiSil(context, ref, classId, className);
            },
            child: const Text('SİL', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }
}
