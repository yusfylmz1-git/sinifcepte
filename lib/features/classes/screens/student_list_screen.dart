import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/theme/app_colors.dart';
import '../../../data/models/class_model.dart';
import '../../../shared/widgets/custom_app_bar.dart';
import '../../../shared/widgets/glass_card.dart';
import '../../../data/models/absence_followup_model.dart';
import '../providers/absence_followup_provider.dart';
import '../providers/student_provider.dart';
import '../providers/class_provider.dart';
import '../../../data/models/student_model.dart';
import '../widgets/add_student_dialog.dart';
import '../widgets/bagli_veli_uyarisi.dart';
import '../presentation/views/student_import_preview_view.dart';
import '../../../core/utils/input_sanitizer.dart';
import '../../../core/widgets/responsive_bottom_sheet.dart';
import 'parent_contacts_screen.dart';
import '../../auth_profile/providers/teacher_profile_provider.dart';
import '../../parent_portal/data/services/student_lifecycle_coordinator.dart';
import '../../parent_portal/data/services/student_lifecycle_policy.dart';
import '../../../core/utils/search_debouncer.dart';
import '../../../core/utils/turkish_text.dart';
import '../../student_photos/presentation/sinif_foto_ekrani.dart';
import '../../student_photos/presentation/widgets/ogrenci_foto_kucuk.dart';
import '../presentation/widgets/sinif_seridi.dart';
import '../utils/classroom_documents_pdf_generator.dart';
import '../../../core/utils/name_formatter.dart';
import '../../../core/support/hata_metni.dart';
import '../../../core/theme/cercevesiz_girdi.dart';

/// Sınıf sayfası: öğrenci listesi ve üstte sınıfın işleri.
///
/// Kullanıcı kararı (18 Ekim 2026): sınıfa dokununca önce öğrenciler
/// açılır; Katılım · Devamsızlık · Oturma · Veliler · Evrak şeridi üstte
/// durur ([SinifSeridi]). Rehberlik sınıfının ayrı "Sınıfım" merkezi
/// kalktı; her sınıfın sayfası aynı iskelette, rehberlik sınıfında
/// Devamsızlık ve Veliler açılır.
class StudentListScreen extends ConsumerStatefulWidget {
  final ClassModel classModel;

  const StudentListScreen({
    super.key,
    required this.classModel,
  });

  @override
  ConsumerState<StudentListScreen> createState() => _StudentListScreenState();
}

class _StudentListScreenState extends ConsumerState<StudentListScreen> {
  String _searchQuery = '';

  /// Arama her tusta setState cagiriyordu; 1114 satirlik ekran
  /// saniyede onlarca kez bastan ciziliyor ve klavye takiliyordu.
  final SearchDebouncer _searchDebouncer = SearchDebouncer();
  String _sortOption = 'no_asc'; // 'no_asc', 'no_desc', 'name_asc', 'name_desc'
  final TextEditingController _searchController = TextEditingController();

  final Set<int> _selectedStudentIds = {};
  bool get _isSelectionMode => _selectedStudentIds.isNotEmpty;

  @override
  void dispose() {
    _searchDebouncer.dispose();
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final studentListAsync = ref.watch(studentListProvider(widget.classModel.id!));
    // Devamsiz isaretli kimlikler: kart rozeti bunu kullanir.
    final absentIds = ref.watch(absentStudentIdsProvider(widget.classModel.id!));
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    final allStudents = studentListAsync.valueOrNull ?? [];

    return Scaffold(
      backgroundColor: isDark ? AppColors.darkBackground : Colors.white,
      appBar: _isSelectionMode
          ? AppBar(
              backgroundColor: AppColors.primary,
              foregroundColor: Colors.white,
              leading: IconButton(
                icon: const Icon(Icons.close_rounded),
                onPressed: () => setState(() => _selectedStudentIds.clear()),
              ),
              title: Text('${_selectedStudentIds.length} Seçildi', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
              actions: [
                IconButton(
                  icon: Icon(_selectedStudentIds.length == allStudents.length ? Icons.deselect_rounded : Icons.select_all_rounded),
                  tooltip: 'Tümünü Seç / Kaldır',
                  onPressed: () {
                    setState(() {
                      if (_selectedStudentIds.length == allStudents.length) {
                        _selectedStudentIds.clear();
                      } else {
                        _selectedStudentIds.addAll(allStudents.map((e) => e.id!));
                      }
                    });
                  },
                ),
                if (widget.classModel.isHomeroom)
                  IconButton(
                    icon: const Icon(Icons.event_busy_rounded),
                    tooltip: 'Devamsız Olarak İşaretle',
                    onPressed: () =>
                        _markSelectedAbsent(_selectedStudentIds.toList()),
                  ),
                IconButton(
                  icon: const Icon(Icons.drive_file_move_outline),
                  tooltip: 'Başka Sınıfa Taşı',
                  onPressed: () => _showMoveDialog(context, _selectedStudentIds.toList()),
                ),
                IconButton(
                  icon: const Icon(Icons.delete_outline_rounded),
                  tooltip: 'Sil',
                  onPressed: () => _confirmDeleteSelected(context, _selectedStudentIds.toList()),
                ),
              ],
            )
          : CustomAppBar(
              title: widget.classModel.name,
              subtitle: _altBaslik(studentListAsync.valueOrNull?.length),
              actions: [
                IconButton(
                  icon: const Icon(Icons.person_add_rounded, color: Colors.white),
                  tooltip: 'Yeni Öğrenci Ekle',
                  onPressed: () => _openAddStudentDialog(context),
                ),
                PopupMenuButton<String>(
                  icon: const Icon(Icons.more_vert_rounded, color: Colors.white),
                  color: isDark ? AppColors.darkCardBackground : Colors.white,
                  onSelected: (value) {
                    if (value == 'import') {
                      _topluYukle(context);
                    } else if (value == 'veli_rehberi') {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => ParentContactsScreen(classModel: widget.classModel),
                        ),
                      );
                    } else if (value == 'eokul_foto') {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => SinifFotoEkrani(sinif: widget.classModel),
                        ),
                      );
                    } else if (value == 'sinif_listesi_pdf') {
                      if (allStudents.isEmpty) {
                        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Sınıfta öğrenci yok.')));
                        return;
                      }
                      ClassroomDocumentsPdfGenerator.generateStudentListPdf(
                        context: context,
                        classModel: widget.classModel,
                        students: allStudents,
                        teacherProfile: ref.read(teacherProfileProvider),
                      );
                    } else if (value == 'delete_all') {
                      if (allStudents.isEmpty) {
                        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Sınıfta silinecek öğrenci yok.')));
                        return;
                      }
                      _confirmDeleteSelected(context, allStudents.map((e) => e.id!).toList());
                    }
                  },
                  // "Sınıf Atlat" burada yok (26 Ekim 2026, kullanıcı): yıl
                  // sonu atlatma yalnız Sınıflar sayfasının ⋮ menüsünde.
                  itemBuilder: (context) => [
                    _menuSatiri('sinif_listesi_pdf', Icons.format_list_numbered_rounded, 'Sınıf listesi (PDF)', isDark),
                    _menuSatiri('import', Icons.picture_as_pdf_rounded, 'PDF / Excel ile öğrenci yükle', isDark),
                    _menuSatiri('veli_rehberi', Icons.contact_phone_rounded, 'Veli rehberi (telefonlar)', isDark),
                    _menuSatiri('eokul_foto', Icons.photo_camera_front_outlined, 'e-Okul fotoğrafları', isDark),
                    const PopupMenuDivider(),
                    const PopupMenuItem(
                      value: 'delete_all',
                      child: Row(
                        children: [
                          Icon(Icons.group_remove_outlined, size: 20, color: Colors.redAccent),
                          SizedBox(width: 12),
                          Text('Tüm Öğrencileri Sil', style: TextStyle(color: Colors.redAccent)),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ) as PreferredSizeWidget,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 12.0),
          child: Column(
            children: [
              // Sınıfın işleri (18 Ekim 2026). Öğrenci ekleme üst çubukta,
              // toplu yükleme ⋮ menüsünde ve boş sınıfın ekranında.
              SinifSeridi(classModel: widget.classModel),
              const SizedBox(height: 12),

              // Sayılar tek satırda; eskiden üç büyük kart (Kız, Erkek,
              // Toplam) listeyi ekranın yarısına itiyordu.
              if (allStudents.isNotEmpty) ...[
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    _sayilar(allStudents),
                    key: const ValueKey('sinif_sayilari'),
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: isDark ? Colors.white60 : const Color(0xFF64748B),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
              ],

              // Arama ve Sıralama Çubuğu
              if (studentListAsync.valueOrNull != null && studentListAsync.valueOrNull!.isNotEmpty)
                Row(
                  children: [
                    Expanded(
                      child: Container(
                        height: 42,
                        decoration: BoxDecoration(
                          color: isDark ? Colors.white.withValues(alpha: 0.05) : Colors.grey.shade100,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: (isDark ? Colors.white : Colors.black).withValues(alpha: 0.1)),
                        ),
                        child: TextField(
                          controller: _searchController,
                          onChanged: (v) => _searchDebouncer.run(
                            () {
                              if (!mounted) return;
                              setState(() => _searchQuery = v);
                            },
                          ),
                          style: TextStyle(fontSize: 14, color: isDark ? Colors.white : Colors.black87),
                          decoration: InputDecoration(
                            hintText: 'İsim veya Okul No...',
                            hintStyle: TextStyle(fontSize: 13, color: isDark ? Colors.white54 : Colors.black54),
                            prefixIcon: Icon(Icons.search_rounded, size: 20, color: isDark ? Colors.white54 : Colors.black54),
                            border: InputBorder.none,
                            contentPadding: const EdgeInsets.symmetric(vertical: 11),
                          ).cercevesiz(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      height: 42,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(
                        color: isDark ? Colors.white.withValues(alpha: 0.05) : Colors.grey.shade100,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: (isDark ? Colors.white : Colors.black).withValues(alpha: 0.1)),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          value: _sortOption,
                          icon: Icon(Icons.sort_rounded, size: 20, color: isDark ? Colors.white54 : Colors.black54),
                          style: TextStyle(fontSize: 13, color: isDark ? Colors.white : Colors.black87),
                          dropdownColor: isDark ? AppColors.darkCardBackground : Colors.white,
                          onChanged: (v) {
                            if (v != null) setState(() => _sortOption = v);
                          },
                          items: const [
                            DropdownMenuItem(value: 'no_asc', child: Text('No (1-9)')),
                            DropdownMenuItem(value: 'name_asc', child: Text('Ad Soyad (A-Z)')),
                            DropdownMenuItem(value: 'gender', child: Text('Erkek/Kız')),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),

              // Devamsız öğrenciler ayrı şerit değil (26 Ekim 2026,
              // kullanıcı): üstteki Devamsızlık düğmesi aynı listeyi
              // açıyor; kartlardaki "Devamsız" rozeti yeterli.

              if (studentListAsync.valueOrNull != null && studentListAsync.valueOrNull!.isNotEmpty)
                const SizedBox(height: 16),

              // Öğrenci Listesi Katmanı
              Expanded(
                child: studentListAsync.when(
                  loading: () => const Center(
                    child: CircularProgressIndicator(color: AppColors.primary),
                  ),
                  error: (err, stack) => Center(
                    child: Text(
                      hataMetni('Öğrenciler yüklenemedi', err),
                      style: TextStyle(color: isDark ? Colors.white70 : Colors.black87),
                    ),
                  ),
                  data: (students) {
                    if (students.isEmpty) {
                      return _buildEmptyState(context);
                    }

                    var filtered = students.where((s) {
                      if (_searchQuery.isEmpty) return true;
                      // `toLowerCase` Turkce'de yaniltiyordu: ogretmen
                      // "Isil" yazinca "Isil" ogrencisi bulunamiyordu.
                      return trContains(s.fullName, _searchQuery) ||
                          s.schoolNumber.toString().contains(
                            _searchQuery.trim(),
                          );
                    }).toList();

                    filtered.sort((a, b) {
                      switch (_sortOption) {
                        case 'no_asc':
                          return a.schoolNumber.compareTo(b.schoolNumber);
                        case 'name_asc':
                          return a.fullName.compareTo(b.fullName);
                        case 'gender':
                          final genderCompare = a.gender.compareTo(b.gender);
                          if (genderCompare != 0) return genderCompare;
                          return a.schoolNumber.compareTo(b.schoolNumber);
                        default:
                          return a.schoolNumber.compareTo(b.schoolNumber);
                      }
                    });

                    if (filtered.isEmpty) {
                      return Center(
                        child: Text(
                          'Arama sonucunda öğrenci bulunamadı.',
                          style: TextStyle(color: isDark ? Colors.white54 : Colors.black54),
                        ),
                      );
                    }

                    return ListView.builder(
                      padding: const EdgeInsets.only(bottom: 80),
                      itemCount: filtered.length,
                      itemBuilder: (context, index) {
                        final student = filtered[index];

                        final isSelected = _selectedStudentIds.contains(student.id);
                        final isAbsent = absentIds.contains(student.id);

                        return Padding(
                          padding: const EdgeInsets.only(bottom: 10.0),
                          child: GestureDetector(
                            onLongPress: () {
                              if (!_isSelectionMode) {
                                setState(() => _selectedStudentIds.add(student.id!));
                              }
                            },
                            onTap: () {
                              if (_isSelectionMode) {
                                setState(() {
                                  if (isSelected) {
                                    _selectedStudentIds.remove(student.id!);
                                  } else {
                                    _selectedStudentIds.add(student.id!);
                                  }
                                });
                              } else {
                                _openAddStudentDialog(context, student: student);
                              }
                            },
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 200),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(
                                  color: isSelected ? AppColors.primary.withValues(alpha: 0.5) : Colors.transparent,
                                  width: 2,
                                ),
                              ),
                              child: GlassCard(
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                child: Row(
                                  children: [
                                    // Çoklu Seçim Checkbox
                                    if (_isSelectionMode) ...[
                                      Icon(
                                        isSelected ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                                        color: isSelected ? AppColors.primary : (isDark ? Colors.white30 : Colors.black26),
                                        size: 20,
                                      ),
                                      const SizedBox(width: 8),
                                    ],
                                    // Profil: e-Okul fotoğrafı varsa o, yoksa cinsiyet simgesi.
                                    OgrenciAvatari(
                                      ogrenciId: student.id!,
                                      sinifId: widget.classModel.id!,
                                      boyut: 38,
                                      yedek: Container(
                                      width: 38,
                                      height: 38,
                                      decoration: BoxDecoration(
                                        color: isSelected 
                                          ? AppColors.primary.withValues(alpha: 0.15)
                                          : student.gender.toLowerTr().contains('kız') 
                                            ? Colors.pink.withValues(alpha: 0.15) 
                                            : Colors.blue.withValues(alpha: 0.15),
                                        shape: BoxShape.circle,
                                        border: Border.all(
                                          color: isSelected 
                                            ? AppColors.primary.withValues(alpha: 0.5)
                                            : student.gender.toLowerTr().contains('kız') 
                                              ? Colors.pink.withValues(alpha: 0.3) 
                                              : Colors.blue.withValues(alpha: 0.3),
                                          width: 1.5,
                                        ),
                                      ),
                                      child: Icon(
                                        student.gender.toLowerTr().contains('kız') ? Icons.face_3_rounded : Icons.face_6_rounded,
                                        color: isSelected 
                                          ? AppColors.primary 
                                          : student.gender.toLowerTr().contains('kız') ? Colors.pinkAccent : Colors.blueAccent,
                                        size: 20,
                                      ),
                                    ),
                                    ),
                                const SizedBox(width: 12),

                                // Okul No Badge
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: AppColors.primary.withValues(alpha: 0.10),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    '#${student.schoolNumber}',
                                    style: TextStyle(
                                      color: isDark ? AppColors.primary.withValues(alpha: 0.8) : AppColors.primary,
                                      fontWeight: FontWeight.bold,
                                      fontSize: 12,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),

                                // İsim
                                Expanded(
                                  child: Text(
                                    student.fullName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.titleMedium?.copyWith(
                                      fontWeight: FontWeight.w600,
                                      color: isDark ? Colors.white : AppColors.textPrimaryLight,
                                    ),
                                  ),
                                ),

                                // Devamsızlık rozeti.
                                //
                                // Ayrı ekrana bakmadan da görünmesi
                                // gerekiyor: öğretmen listede gezerken
                                // kimin takipte olduğunu bilmeli.
                                if (isAbsent) ...[
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFEF4444)
                                          .withValues(alpha: 0.12),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: const Text(
                                      'Devamsız',
                                      style: TextStyle(
                                        color: Color(0xFFEF4444),
                                        fontWeight: FontWeight.bold,
                                        fontSize: 10.5,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                ],

                                // 3 Nokta İşlem Menüsü (Düzenle, Sınıfı Değiştir, Sil)
                                PopupMenuButton<String>(
                                  icon: Icon(
                                    Icons.more_vert_rounded,
                                    color: isDark ? Colors.white70 : Colors.black54,
                                    size: 20,
                                  ),
                                  tooltip: 'Öğrenci İşlemleri',
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                                  color: isDark ? const Color(0xFF1E293B) : Colors.white,
                                  onSelected: (value) {
                                    if (value == 'edit') {
                                      _openAddStudentDialog(context, student: student);
                                    } else if (value == 'absent') {
                                      _toggleAbsent(student, isAbsent);
                                    } else if (value == 'move') {
                                      _showMoveStudentSheet(context, ref, student);
                                    } else if (value == 'transfer') {
                                      _confirmTransferStudent(context, student.id!, student.fullName);
                                    } else if (value == 'delete') {
                                      _confirmDeleteStudent(context, ref, student.id!, student.fullName);
                                    }
                                  },
                                  itemBuilder: (context) => [
                                    PopupMenuItem(
                                      value: 'edit',
                                      child: Row(
                                        children: [
                                          const Icon(Icons.edit_rounded, size: 18, color: AppColors.primary),
                                          const SizedBox(width: 10),
                                          Text(
                                            'Düzenle',
                                            style: TextStyle(
                                              color: isDark ? Colors.white : AppColors.textPrimaryLight,
                                              fontSize: 13,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    // Devamsızlık işareti yalnızca
                                    // rehberlik sınıfında: çalışmayı
                                    // sınıf rehber öğretmeni yürütüyor.
                                    if (widget.classModel.isHomeroom)
                                      PopupMenuItem(
                                        value: 'absent',
                                        child: Row(
                                          children: [
                                            Icon(
                                              isAbsent
                                                  ? Icons.person_remove_rounded
                                                  : Icons.event_busy_rounded,
                                              size: 18,
                                              color: const Color(0xFFEF4444),
                                            ),
                                            const SizedBox(width: 10),
                                            Text(
                                              isAbsent
                                                  ? 'Devamsız İşaretini Kaldır'
                                                  : 'Devamsız Olarak İşaretle',
                                              style: TextStyle(
                                                color: isDark
                                                    ? Colors.white
                                                    : AppColors.textPrimaryLight,
                                                fontSize: 13,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    PopupMenuItem(
                                      value: 'move',
                                      child: Row(
                                        children: [
                                          const Icon(Icons.swap_horiz_rounded, size: 18, color: Color(0xFF38BDF8)),
                                          const SizedBox(width: 10),
                                          Text(
                                            'Sınıfını Değiştir',
                                            style: TextStyle(
                                              color: isDark ? Colors.white : AppColors.textPrimaryLight,
                                              fontSize: 13,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    // Başka okula nakil (22 Aralık 2026): veliye
                                    // "okuldan ayrıldı" söylenir; kayıt silinir.
                                    PopupMenuItem(
                                      key: const ValueKey('ogrenci_nakil'),
                                      value: 'transfer',
                                      child: Row(
                                        children: [
                                          const Icon(Icons.directions_walk_rounded, size: 18, color: Color(0xFFF59E0B)),
                                          const SizedBox(width: 10),
                                          Text(
                                            'Başka Okula Nakil Gitti',
                                            style: TextStyle(
                                              color: isDark ? Colors.white : AppColors.textPrimaryLight,
                                              fontSize: 13,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const PopupMenuDivider(),
                                    PopupMenuItem(
                                      value: 'delete',
                                      child: const Row(
                                        children: [
                                          Icon(Icons.delete_outline_rounded, size: 18, color: Colors.redAccent),
                                          SizedBox(width: 10),
                                          Text(
                                            'Öğrenciyi Sil',
                                            style: TextStyle(
                                              color: Colors.redAccent,
                                              fontSize: 13,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),

      // FAB
      floatingActionButton: FloatingActionButton(
        onPressed: () => _openAddStudentDialog(context),
        backgroundColor: AppColors.primary,
        child: const Icon(Icons.person_add_rounded, color: Colors.white),
      ),
    );
  }

  /// Tek öğrenciyi devamsız işaretler veya işareti kaldırır.
  ///
  /// İşareti kaldırmak yazılmış notu da siler; bu yüzden not varken
  /// onay soruluyor. Sessizce silinseydi öğretmenin veli görüşme
  /// kaydı kaybolurdu.
  Future<void> _toggleAbsent(StudentModel student, bool isAbsent) async {
    final notifier =
        ref.read(absenceFollowupProvider(widget.classModel.id!).notifier);

    if (!isAbsent) {
      final ok = await notifier.mark(student.id!);
      if (!mounted) return;
      _showSnack(ok
          ? '${student.fullName} devamsızlık takibine eklendi.'
          : 'İşlem başarısız.');
      return;
    }

    final entries =
        ref.read(absenceFollowupProvider(widget.classModel.id!)).valueOrNull ??
            const <AbsenceFollowupEntry>[];
    final kayit = entries
        .where((e) => e.followup.studentId == student.id)
        .firstOrNull;

    if (kayit != null && kayit.followup.hasNote) {
      final onay = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('İşareti Kaldır'),
          content: Text(
            '${student.fullName} için yazdığınız devamsızlık notu da '
            'silinecek.\n\nDevam edilsin mi?',
            style: const TextStyle(fontSize: 13, height: 1.4),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Vazgeç'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Kaldır'),
            ),
          ],
        ),
      );
      if (onay != true) return;
    }

    final ok = await notifier.unmark(student.id!);
    if (!mounted) return;
    _showSnack(ok ? 'Devamsızlık işareti kaldırıldı.' : 'İşlem başarısız.');
  }

  /// Toplu seçimdeki öğrencileri devamsız işaretler.
  Future<void> _markSelectedAbsent(List<int> ids) async {
    if (ids.isEmpty) return;
    final ok = await ref
        .read(absenceFollowupProvider(widget.classModel.id!).notifier)
        .markBatch(ids);
    if (!mounted) return;
    if (ok) setState(() => _selectedStudentIds.clear());
    _showSnack(ok
        ? '${ids.length} öğrenci devamsızlık takibine eklendi.'
        : 'İşlem başarısız.');
  }

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
    );
  }

  Widget _buildEmptyState(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Center(
      child: GlassCard(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: AppColors.primary.withValues(alpha: 0.1),
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.group_add_rounded, size: 56, color: AppColors.primary),
            ),
            const SizedBox(height: 24),
            Text(
              'Sınıfta Öğrenci Yok',
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w900,
                color: isDark ? Colors.white : AppColors.textPrimaryLight,
                letterSpacing: -0.5,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Tek tek öğrenci ekleyebilir, WhatsApp\'taki PDF\'yi paylaşabilir veya Excel / PDF yükleyebilirsiniz.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: isDark ? AppColors.textSecondaryDark : AppColors.textSecondaryLight,
                fontSize: 14,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 32),
            ElevatedButton.icon(
              onPressed: () => _openAddStudentDialog(context),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 16),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
                elevation: 0,
              ),
              icon: const Icon(Icons.person_add_rounded, size: 20),
              label: const Text('Öğrenci Ekle', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: () => _topluYukle(context),
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              ),
              icon: const Icon(Icons.picture_as_pdf_rounded, size: 20, color: Color(0xFFFF512F)),
              label: const Text('PDF / Excel ile yükle', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      ),
    );
  }

  /// Üst çubuk alt başlığı: rehberlik rozeti ya da ders, öğrenci sayısı.
  String _altBaslik(int? ogrenciSayisi) {
    final c = widget.classModel;
    final ders = c.subject.trim();
    final ilk = c.isHomeroom
        ? '⭐ Rehberlik sınıfım'
        : (ders.isNotEmpty && ders != 'Genel Ders' ? ders : 'Ders sınıfı');
    return ogrenciSayisi == null ? ilk : '$ilk · $ogrenciSayisi öğrenci';
  }

  /// "28 öğrenci · 15 kız · 13 erkek"
  String _sayilar(List<StudentModel> ogrenciler) {
    final kiz = ogrenciler.where((o) => o.gender.toLowerTr().contains('kız')).length;
    final erkek = ogrenciler.where((o) => o.gender.toLowerTr().contains('erkek')).length;
    return '${ogrenciler.length} öğrenci · $kiz kız · $erkek erkek';
  }

  PopupMenuItem<String> _menuSatiri(String deger, IconData ikon, String ad, bool isDark) {
    return PopupMenuItem(
      value: deger,
      child: Row(
        children: [
          Icon(ikon, size: 20, color: isDark ? Colors.white70 : Colors.black87),
          const SizedBox(width: 12),
          Flexible(child: Text(ad)),
        ],
      ),
    );
  }

  void _topluYukle(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => StudentImportPreviewView(
          initialClassId: widget.classModel.id,
          initialClassName: widget.classModel.name,
          autoPickPdf: true,
        ),
      ),
    );
  }

  void _openAddStudentDialog(BuildContext context, {student}) {
    showDialog(
      context: context,
      builder: (_) => AddStudentDialog(
        classId: widget.classModel.id!,
        student: student,
      ),
    );
  }

  /// Öğrenci ayrılmadan önce veli erişimlerini kapatır.
  ///
  /// Yalnızca cihazdaki kaydı silmek yetmiyordu: veli bağı ve sınıf
  /// erişimi bulutta ayakta kaldığı için okuldan ayrılmış öğrencinin
  /// velisi duyuruları görmeye ve öğretmene yazmaya devam edebiliyordu.
  Future<void> _closeParentAccess({
    required List<int> studentIds,
    required DepartureReason reason,
  }) async {
    final teacher = ref.read(teacherProfileProvider);
    final coordinator = ref.read(studentLifecycleCoordinatorProvider);

    var parents = 0;
    var cloudOk = true;
    for (final id in studentIds) {
      final outcome = await coordinator.handleDeparture(
        studentId: id,
        reason: reason,
        teacherUid: teacher.id,
      );
      parents += outcome.affectedParents;
      if (!outcome.cloudSynced) cloudOk = false;
    }

    // İnternetsizken kaç veli olduğu bilinmez (bağlar buluttan okunur);
    // iş telefonda saklandı, internet gelince tamamlanır (A5).
    if (!mounted || (cloudOk && parents == 0)) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          cloudOk
              ? '$parents veli erişimi kapatıldı.'
              : 'İnternet yok; velilerin bağlantısı internet gelince kendiliğinden kapanacak.',
        ),
        backgroundColor: cloudOk ? const Color(0xFF10B981) : Colors.orange,
        duration: const Duration(seconds: 5),
      ),
    );
  }

  /// Başka okula nakil (Ö7, 22 Aralık 2026).
  ///
  /// Eskiden yalnız "sil" vardı; veli genel "bağlantı kaldırılmış"
  /// uyarısını görüyordu. Kullanıcı kararı: kayıt silinir, veliye
  /// "okuldan ayrıldı" söylenir (bağ ve kod kapanır).
  void _confirmTransferStudent(BuildContext context, int studentId, String studentName) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: isDark ? AppColors.darkCardBackground : AppColors.lightCardBackground,
        title: Text(
          '$studentName başka okula nakil mi gitti?',
          style: TextStyle(color: isDark ? Colors.white : AppColors.textPrimaryLight),
        ),
        content: Text(
          'Velilerinin bağlantısı ve referans kodu kapanır; velilere "okuldan ayrıldı" '
          'bilgisi gider. Öğrenci ve bu uygulamadaki kayıtları (not, devamsızlık, katılım) '
          'telefondan silinir. Resmî kayıtlar e-Okul\'da kalır.',
          style: TextStyle(color: isDark ? Colors.white70 : AppColors.textSecondaryLight),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text('Vazgeç', style: TextStyle(color: isDark ? Colors.white70 : AppColors.textSecondaryLight)),
          ),
          ElevatedButton(
            key: const ValueKey('nakil_onay'),
            onPressed: () async {
              Navigator.of(ctx).pop();
              // Silmeden ÖNCE: bağ kayıtları öğrencinin kimliğine dayanır.
              await _closeParentAccess(
                studentIds: [studentId],
                reason: DepartureReason.transferredToAnotherSchool,
              );
              if (!mounted) return;
              await ref.read(studentListProvider(widget.classModel.id!).notifier).deleteStudent(studentId);
            },
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFF59E0B), foregroundColor: Colors.white),
            child: const Text('Nakil gitti'),
          ),
        ],
      ),
    );
  }

  /// Okulda başka öğretmenin şubesine geçti (Ö5, 22 Aralık 2026).
  ///
  /// Öğrenci yeni şubenin öğretmeninin telefonunda yaşar; bu telefondan
  /// silinir (nakil kararıyla aynı). Veliye "yeni sınıf öğretmeninden kod
  /// isteyin" söylenir.
  void _confirmBaskaSubeyeGecti(BuildContext context, int studentId, String studentName) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: isDark ? AppColors.darkCardBackground : AppColors.lightCardBackground,
        title: Text(
          '$studentName başka öğretmenin şubesine mi geçti?',
          style: TextStyle(color: isDark ? Colors.white : AppColors.textPrimaryLight),
        ),
        content: Text(
          'Velilerinin bağlantısı ve referans kodu kapanır; velilere "başka bir şubeye geçti, '
          'yeni sınıf öğretmeninden kod isteyin" bilgisi gider. Öğrenci ve bu uygulamadaki '
          'kayıtları telefonunuzdan silinir; yeni sınıf öğretmeni öğrenciyi kendi listesine ekler.',
          style: TextStyle(color: isDark ? Colors.white70 : AppColors.textSecondaryLight),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text('Vazgeç', style: TextStyle(color: isDark ? Colors.white70 : AppColors.textSecondaryLight)),
          ),
          ElevatedButton(
            key: const ValueKey('sube_onay'),
            onPressed: () async {
              Navigator.of(ctx).pop();
              await _closeParentAccess(
                studentIds: [studentId],
                reason: DepartureReason.movedToAnotherTeachersClass,
              );
              if (!mounted) return;
              await ref.read(studentListProvider(widget.classModel.id!).notifier).deleteStudent(studentId);
            },
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.primary, foregroundColor: Colors.white),
            child: const Text('Şubeye geçti'),
          ),
        ],
      ),
    );
  }

  void _confirmDeleteStudent(BuildContext context, WidgetRef ref, int studentId, String studentName) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final veliSayisi = ref.read(studentLifecycleCoordinatorProvider).bagliVeliSayisi(
          studentIds: [studentId],
          teacherUid: ref.read(teacherProfileProvider).id,
        );

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: isDark ? AppColors.darkCardBackground : AppColors.lightCardBackground,
        title: Text(
          '$studentName Silinsin mi?',
          style: TextStyle(color: isDark ? Colors.white : AppColors.textPrimaryLight),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Bu öğrenciyi sınıftan silmek istediğinize emin misiniz?',
              style: TextStyle(color: isDark ? Colors.white70 : AppColors.textSecondaryLight),
            ),
            BagliVeliUyarisi(
              sayi: veliSayisi,
              metin: (n) => ogrenciSilmeVeliMetni(n, tekOgrenci: true),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text('İptal', style: TextStyle(color: isDark ? Colors.white70 : AppColors.textSecondaryLight)),
          ),
          ElevatedButton(
            onPressed: () async {
              Navigator.of(ctx).pop();
              // Öğrenci silinmeden ÖNCE veli erişimleri kapatılır: bağ
              // kayıtları silinen öğrencinin kimliğine dayandığı için
              // sonra çalıştırmak onları erişilemez bırakırdı.
              await _closeParentAccess(
                studentIds: [studentId],
                reason: DepartureReason.deleted,
              );
              if (!mounted) return;
              await ref
                  .read(studentListProvider(widget.classModel.id!).notifier)
                  .deleteStudent(studentId);
            },
            style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent, foregroundColor: Colors.white),
            child: const Text('Sil'),
          ),
        ],
      ),
    );
  }

  void _confirmDeleteSelected(BuildContext context, List<int> selectedIds) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final veliSayisi = ref.read(studentLifecycleCoordinatorProvider).bagliVeliSayisi(
          studentIds: selectedIds,
          teacherUid: ref.read(teacherProfileProvider).id,
        );
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: isDark ? AppColors.darkCardBackground : AppColors.lightCardBackground,
        title: Text('${selectedIds.length} Öğrenci Silinsin mi?', style: TextStyle(color: isDark ? Colors.white : AppColors.textPrimaryLight)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Seçili öğrencileri sınıftan kalıcı olarak silmek istediğinize emin misiniz?', style: TextStyle(color: isDark ? Colors.white70 : AppColors.textSecondaryLight)),
            BagliVeliUyarisi(
              sayi: veliSayisi,
              metin: (n) => ogrenciSilmeVeliMetni(n, tekOgrenci: selectedIds.length == 1),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text('İptal', style: TextStyle(color: isDark ? Colors.white70 : AppColors.textSecondaryLight)),
          ),
          ElevatedButton(
            onPressed: () async {
              Navigator.of(ctx).pop();
              await _closeParentAccess(
                studentIds: selectedIds,
                reason: DepartureReason.deleted,
              );
              if (!mounted) return;
              await ref
                  .read(studentListProvider(widget.classModel.id!).notifier)
                  .deleteStudentsBatch(selectedIds);
              if (mounted) setState(() => _selectedStudentIds.clear());
            },
            style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent, foregroundColor: Colors.white),
            child: const Text('Toplu Sil'),
          ),
        ],
      ),
    );
  }

  /// Tek bir öğrencinin sınıfını değiştirme / şubeye aktarma modalı
  void _showMoveStudentSheet(BuildContext context, WidgetRef ref, StudentModel student) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final currentGrade = InputSanitizer.extractGradeLevel(widget.classModel.name);
    final classes = ref.read(classListProvider).valueOrNull ?? [];

    // Yalnızca aynı kademedeki (örn: 5-A ise sadece 5-B, 5-C gibi 5. sınıf) diğer şubeleri listele
    final otherClasses = classes.where((c) {
      if (c.id == widget.classModel.id) return false;
      if (currentGrade != null) {
        final targetGrade = InputSanitizer.extractGradeLevel(c.name);
        return targetGrade == currentGrade;
      }
      return true;
    }).toList();

    // Bu telefonda aktarılacak başka şube yoksa öğrenci başka öğretmenin
    // şubesine geçiyordur (Ö5, 22 Aralık 2026): eskiden "şube bulunamadı"
    // deyip kapanıyordu, veli bağı açık kalıyordu.
    if (otherClasses.isEmpty) {
      _confirmBaskaSubeyeGecti(context, student.id!, student.fullName);
      return;
    }

    int? selectedTargetClassId = otherClasses.first.id;

    ResponsiveBottomSheet.show(
      context: context,
      title: 'Öğrenci Sınıfını Değiştir',
      child: StatefulBuilder(
        builder: (ctx, setStateModal) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Öğrenci Bilgi Kartı
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.primary.withValues(alpha: 0.2)),
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: AppColors.primary.withValues(alpha: 0.15),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Icons.person_rounded, color: AppColors.primary, size: 20),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            student.fullName,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.bold,
                              color: isDark ? Colors.white : Colors.black87,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Okul No: #${student.schoolNumber} • Mevcut: ${widget.classModel.name}',
                            style: TextStyle(
                              fontSize: 12,
                              color: isDark ? Colors.white60 : Colors.black54,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              Text(
                currentGrade != null
                    ? '$currentGrade. Sınıf Şubeleri:'
                    : 'Hedef Sınıf / Şube Seçin:',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: isDark ? Colors.white70 : Colors.black87,
                ),
              ),
              const SizedBox(height: 8),

              // Sınıf Seçenekleri
              ...otherClasses.map((c) {
                final isSelected = selectedTargetClassId == c.id;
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
                    onTap: () => setStateModal(() => selectedTargetClassId = c.id),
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
                            child: Row(
                              children: [
                                Text(
                                  c.name,
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 14,
                                    color: isDark ? Colors.white : Colors.black87,
                                  ),
                                ),
                                if (c.isHomeroom) ...[
                                  const SizedBox(width: 8),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: Colors.amber.withValues(alpha: 0.2),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: const Text(
                                      'Rehberlik Sınıfım',
                                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.amber),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              }),

              // Ö5: şube başka öğretmenin (bu telefonda yok).
              TextButton.icon(
                key: const ValueKey('baska_ogretmen_subesi'),
                onPressed: () {
                  Navigator.pop(ctx);
                  _confirmBaskaSubeyeGecti(context, student.id!, student.fullName);
                },
                icon: const Icon(Icons.person_search_rounded, size: 18),
                label: const Text('Başka öğretmenin şubesine geçti'),
              ),

              const SizedBox(height: 8),

              // Aktar ve Onayla Butonu
              ElevatedButton.icon(
                onPressed: selectedTargetClassId == null
                    ? null
                    : () async {
                        // denetim: orelse-yok — kimlik bu listeden seçildi
                        final targetClass = otherClasses.firstWhere((c) => c.id == selectedTargetClassId);
                        Navigator.pop(ctx);

                        final result = await ref
                            .read(studentListProvider(widget.classModel.id!).notifier)
                            .moveStudent(
                              studentId: student.id!,
                              targetClassId: selectedTargetClassId!,
                            );

                        if (context.mounted) {
                          if (result.success) {
                            ref.invalidate(studentListProvider(selectedTargetClassId!));
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  '${student.fullName} başarıyla ${targetClass.name} sınıfına aktarıldı! 🚀',
                                ),
                                backgroundColor: AppColors.success,
                                behavior: SnackBarBehavior.floating,
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                              ),
                            );
                          } else {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(result.error ?? 'Aktarım sırasında bir hata oluştu.'),
                                backgroundColor: AppColors.danger,
                                behavior: SnackBarBehavior.floating,
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                              ),
                            );
                          }
                        }
                      },
                icon: const Icon(Icons.swap_horiz_rounded, size: 18),
                label: const Text('Sınıfı Değiştir & Aktar', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  foregroundColor: Colors.white,
                  minimumSize: const Size(double.infinity, 44),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  /// Şube değişikliğinde velinin sınıf erişimini yeni şubeye taşır.
  ///
  /// Bağ koparılmaz: çocuk aynı çocuktur. Yalnızca eski şubenin duyuru
  /// erişimi kapanır, yenisi açılır.
  Future<void> _moveParentAccess({
    required List<int> studentIds,
    required int newClassId,
    required String newClassName,
  }) async {
    final teacher = ref.read(teacherProfileProvider);
    final coordinator = ref.read(studentLifecycleCoordinatorProvider);

    final outcome = await coordinator.handleClassChange(
      studentIds: studentIds,
      oldClassId: widget.classModel.id!,
      newClassId: newClassId,
      newClassName: newClassName,
      teacherUid: teacher.id,
      teacherName: teacher.fullName,
      schoolId: teacher.schoolId ?? '',
      schoolName: teacher.schoolName,
    );
    final parents = outcome.affectedParents;
    final cloudOk = outcome.cloudSynced;

    if (!mounted || (cloudOk && parents == 0)) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          cloudOk
              ? '$parents velinin erişimi $newClassName sınıfına taşındı. '
                  'Yeniden kod göndermenize gerek yok.'
              : outcome.bekliyor
                  ? 'İnternet yok; veliler internet gelince $newClassName sınıfına geçecek.'
                  : 'Veliler $newClassName sınıfına taşınamadı. Biraz sonra yeniden deneyin.',
        ),
        backgroundColor: cloudOk ? const Color(0xFF10B981) : Colors.orange,
        duration: const Duration(seconds: 5),
      ),
    );
  }

  void _showMoveDialog(BuildContext context, List<int> selectedIds) {
    final classListAsync = ref.read(classListProvider);
    final classes = classListAsync.valueOrNull ?? [];
    final availableClasses = classes.where((c) => c.id != widget.classModel.id).toList();

    if (availableClasses.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Taşınacak başka bir sınıf bulunamadı.')));
      return;
    }

    int selectedClassId = availableClasses.first.id!;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final isDark = Theme.of(context).brightness == Brightness.dark;
          return AlertDialog(
            backgroundColor: isDark ? AppColors.darkCardBackground : AppColors.lightCardBackground,
            title: Text('Öğrencileri Taşı', style: TextStyle(color: isDark ? Colors.white : AppColors.textPrimaryLight)),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('${selectedIds.length} öğrenciyi hangi sınıfa taşımak istiyorsunuz?', style: TextStyle(color: isDark ? Colors.white70 : AppColors.textSecondaryLight)),
                const SizedBox(height: 16),
                DropdownButtonFormField<int>(
                  initialValue: selectedClassId,
                  items: availableClasses.map((c) => DropdownMenuItem(value: c.id, child: Text(c.name))).toList(),
                  onChanged: (val) {
                    if (val != null) setDialogState(() => selectedClassId = val);
                  },
                  dropdownColor: isDark ? AppColors.darkCardBackground : Colors.white,
                  style: TextStyle(color: isDark ? Colors.white : Colors.black87),
                  decoration: InputDecoration(
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: Text('İptal', style: TextStyle(color: isDark ? Colors.white70 : AppColors.textSecondaryLight)),
              ),
              ElevatedButton(
                onPressed: () async {
                  Navigator.of(ctx).pop();
                  // denetim: orelse-yok — kimlik bu listeden seçildi
                  final target = availableClasses.firstWhere((c) => c.id == selectedClassId);
                  await ref
                      .read(studentListProvider(widget.classModel.id!).notifier)
                      .moveStudentsBatch(selectedIds, selectedClassId);
                  // Şube değişikliğinde veli bağı KORUNUR; yalnızca sınıf
                  // erişimi taşınır. Aksi hâlde her şube değişikliğinde
                  // velilere yeniden kod dağıtmak gerekirdi.
                  await _moveParentAccess(
                    studentIds: selectedIds,
                    newClassId: selectedClassId,
                    newClassName: target.name,
                  );
                  if (mounted) setState(() => _selectedStudentIds.clear());
                },
                style: ElevatedButton.styleFrom(backgroundColor: AppColors.primary, foregroundColor: Colors.white),
                child: const Text('Taşı'),
              ),
            ],
          );
        }
      ),
    );
  }
}
