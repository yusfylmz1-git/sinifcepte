import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/services/notification_service.dart';
import '../data/models/exam_model.dart';
import '../data/repositories/exam_operations_repository.dart';
import '../../sync/services/sync_service.dart';
import '../data/services/exam_sync_service.dart';
import 'quiz_tracking_provider.dart';
import '../../../core/support/hata_metni.dart';

/// 0: Tümü (MEB/ÖSYM), 1: Favorilerim, 2: Okulum (Kişisel)
final examFilterTabProvider = StateProvider<int>((ref) => 0);

class ExamTrackingState {
  final List<ExamModel> exams;
  final bool isLoading;
  final String? errorMessage;

  const ExamTrackingState({
    this.exams = const [],
    this.isLoading = false,
    this.errorMessage,
  });

  ExamTrackingState copyWith({
    List<ExamModel>? exams,
    bool? isLoading,
    String? errorMessage,
  }) {
    return ExamTrackingState(
      exams: exams ?? this.exams,
      isLoading: isLoading ?? this.isLoading,
      errorMessage: errorMessage,
    );
  }

  /// Resmî sınavlar — YAKLAŞANLAR ÖNCE.
  ///
  /// ## Neden özel sıralama
  /// Liste yalnızca tarihe göre sıralanınca geçmiş sınavlar en başta
  /// duruyordu: öğretmen ekranı açtığında önce aylar önce bitmiş
  /// sınavları görüyor, yaklaşanı bulmak için kaydırmak zorunda
  /// kalıyordu.
  ///
  /// Doğru sıra: önce yaklaşanlar (en yakın tarih başta), sonra
  /// geçmişler (en yeni biten başta — "geçen hafta neydi" sorusu
  /// "üç ay önce neydi"den daha sık sorulur).
  List<ExamModel> get officialExams => _yaklasanOnce(
        exams.where((e) => !e.isSchoolExam).toList(),
      );

  List<ExamModel> get favoriteExams => _yaklasanOnce(
        exams.where((e) => e.isFavorite).toList(),
      );

  List<ExamModel> get schoolExams => _yaklasanOnce(
        exams.where((e) => e.isSchoolExam).toList(),
      );

  /// Yaklaşanlar başta, YAKIN geçmiş sonda; eskiler gizli.
  ///
  /// ## Neden eski sınavlar gizleniyor
  /// Liste her sınavı sonsuza dek tutunca ekran "Tamamlandı" rozetiyle
  /// doluyordu. Aylar önce bitmiş bir sınavın öğretmen için bir değeri
  /// yok — takvim ileriye bakan bir araç.
  ///
  /// Yakın geçmiş görünür kalıyor: "geçen hafta hangi sınav vardı",
  /// "başvurusu ne zaman bitmişti" soruları gerçek. Bir ay bunun için
  /// yeterli, bir yıl fazlasıyla gereksiz.
  static const Duration _gecmisPenceresi = Duration(days: 30);

  static List<ExamModel> _yaklasanOnce(List<ExamModel> liste) {
    final simdi = DateTime.now();
    final sinir = simdi.subtract(_gecmisPenceresi);

    final yaklasan = liste.where((e) => !e.isPast).toList()
      ..sort((a, b) => a.examDate.compareTo(b.examDate));

    // Geçmişler tersten: en yeni biten önce. "Üç hafta önceki" sınav,
    // "dört hafta önceki"nden daha sık sorulur.
    final yakinGecmis = liste
        .where((e) => e.isPast && e.examDate.isAfter(sinir))
        .toList()
      ..sort((a, b) => b.examDate.compareTo(a.examDate));

    return [...yaklasan, ...yakinGecmis];
  }

  /// En yakın yaklaşan sınavlar
  List<ExamModel> get upcomingExams {
    final list = exams.where((e) => !e.isPast).toList();
    list.sort((a, b) => a.examDate.compareTo(b.examDate));
    return list;
  }
}

final examTrackingProvider = StateNotifierProvider<ExamTrackingNotifier, ExamTrackingState>((ref) {
  final repo = ref.watch(examOperationsRepositoryProvider);
  final syncService = ref.watch(examSyncServiceProvider);
  return ExamTrackingNotifier(repo, syncService);
});

class ExamTrackingNotifier extends StateNotifier<ExamTrackingState> {
  final ExamOperationsRepository _repository;
  final ExamSyncService _syncService;

  ExamTrackingNotifier(this._repository, this._syncService) : super(const ExamTrackingState()) {
    loadExams();
  }

  Future<void> loadExams() async {
    try {
      state = state.copyWith(isLoading: true, errorMessage: null);
      var exams = await _repository.getAllExams();

      // Veritabanı boşsa ilk defa asset'ten doldur
      if (exams.isEmpty) {
        await _syncService.syncFromLocalAsset();
        exams = await _repository.getAllExams();
      }

      if (mounted) state = state.copyWith(exams: exams, isLoading: false);

      // Favori sınavların bildirimlerini arka planda senkronize et
      final favExams = exams.where((ExamModel e) => e.isFavorite).toList();
      NotificationService.instance.syncAllFavoriteExamReminders(favExams);
    } catch (e, stackTrace) {
      debugPrint('ExamTrackingNotifier.loadExams error: $e\n$stackTrace');
      if (mounted) {
        state = state.copyWith(
          isLoading: false,
          errorMessage: hataMetni('Sınavlar yüklenemedi', e),
        );
      }
    }
  }

  /// Resmî sınav takvimini yeniler.
  ///
  /// ## Sıra: önce bulut, sonra varlık
  /// Sınav tarihleri yıl içinde değişiyor — ertelenen bir LGS, açıklanan
  /// yeni başvuru tarihi. Öğretmenin bunun için uygulama güncellemesi
  /// beklemesi kabul edilemez, o yüzden önce buluta bakılır.
  ///
  /// Bulutta yeni sürüm yoksa ya da ağ kapalıysa APK'daki varlık
  /// kullanılır: offline-first bozulmaz, ekran hiçbir zaman boş kalmaz.
  ///
  /// `true` dönerse buluttan GERÇEKTEN yeni veri indi.
  Future<bool> syncOfficialExams({String? customJson}) async {
    try {
      if (customJson != null && customJson.isNotEmpty) {
        await _syncService.syncFromJsonString(customJson);
        await loadExams();
        return true;
      }

      // Buluttan indirme denemesi. force: kullanıcı açıkça yeniledi,
      // Remote Config'in 6 saatlik önbelleğini atla.
      final sonuc = await SyncService.instance.checkAndSyncData(force: true);
      final bulutGuncelledi =
          sonuc.updatedModules.contains('Resmî Sınav Takvimi');

      // Veritabanı boşsa (ilk açılış, bulut da boş) varlığa düş.
      final mevcut = await _repository.getAllExams();
      if (mevcut.isEmpty) {
        await _syncService.syncFromLocalAsset();
      }

      await loadExams();
      return bulutGuncelledi;
    } catch (e, stackTrace) {
      debugPrint('ExamTrackingNotifier.syncOfficialExams error: $e\n$stackTrace');
      // Hata hâlinde bile ekran dolu kalsın.
      await loadExams();
      return false;
    }
  }

  Future<void> toggleFavorite(String docId) async {
    try {
      ExamModel? targetExam;
      final updatedList = state.exams.map((e) {
        if (e.id == docId) {
          final newFav = !e.isFavorite;
          targetExam = e.copyWith(isFavorite: newFav);
          return targetExam!;
        }
        return e;
      }).toList();

      state = state.copyWith(exams: updatedList);
      await _repository.toggleFavoriteExam(docId);

      // Bildirim Planlama / İptal (Son 24 saat kala)
      if (targetExam != null) {
        if (targetExam!.isFavorite) {
          await NotificationService.instance.scheduleExamReminder24h(targetExam!);
        } else {
          await NotificationService.instance.cancelExamReminder(targetExam!);
        }
      }
    } catch (e, stackTrace) {
      debugPrint('ExamTrackingNotifier.toggleFavorite error: $e\n$stackTrace');
    }
  }


  Future<bool> addSchoolExam({
    required String title,
    required DateTime examDate,
    DateTime? applicationDeadline,
    String? className,
  }) async {
    try {
      final exam = ExamModel(
        id: 'okul_${DateTime.now().millisecondsSinceEpoch}',
        title: title,
        institution: 'OKUL',
        examDate: examDate,
        applicationDeadline: applicationDeadline,
        category: 'OKUL',
        isSchoolExam: true,
        className: className,
      );

      final id = await _repository.addSchoolExam(exam);
      if (id > 0) {
        // Ekleme penceresi "bildirim kurulacak" diyor: okul sınavı
        // favori olarak başlar, loadExams hatırlatmayı kurar. Öğretmen
        // istemezse satırdaki ⭐ ile kapatır. 31 Ekim 2026'ya kadar
        // pencere söz veriyor ama hiçbir bildirim kurulmuyordu.
        await _repository.setFavorite(exam.id, true);
        await loadExams();
        return true;
      }
      return false;
    } catch (e, stackTrace) {
      debugPrint('ExamTrackingNotifier.addSchoolExam error: $e\n$stackTrace');
      return false;
    }
  }

  Future<bool> deleteSchoolExam(int id) async {
    try {
      // Silinen sınavın hatırlatması çalmasın, favori kaydı da artmasın.
      final sinav = state.exams.where((e) => e.isSchoolExam && e.intId == id).firstOrNull;
      if (sinav != null) {
        await NotificationService.instance.cancelExamReminder(sinav);
        await _repository.setFavorite(sinav.id, false);
      }
      await _repository.deleteSchoolExam(id);
      await loadExams();
      return true;
    } catch (e, stackTrace) {
      debugPrint('ExamTrackingNotifier.deleteSchoolExam error: $e\n$stackTrace');
      return false;
    }
  }
}

