import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/database/database_helper.dart';
import '../../../core/utils/date_formatter.dart';
import '../data/models/academic_calendar_event_model.dart';

/// SınıfCepte - MEB Akademik Takvim Sağlayıcısı
final academicCalendarProvider = StateNotifierProvider<
    AcademicCalendarNotifier, List<AcademicCalendarEventModel>>((ref) {
  return AcademicCalendarNotifier();
});

/// Sıradaki En Yakın Tatil / Olay Sağlayıcısı
final nextUpcomingCalendarEventProvider =
    Provider<AcademicCalendarEventModel?>((ref) {
  final events = ref.watch(academicCalendarProvider);
  final upcoming = events.where((e) => e.daysRemaining >= 0).toList()
    ..sort((a, b) => a.startDate.compareTo(b.startDate));

  return upcoming.isNotEmpty ? upcoming.first : null;
});

/// Bugün bir resmî tatil / ara tatil / takvim olayı var mı?
final todayCalendarEventProvider = Provider<AcademicCalendarEventModel?>((ref) {
  final events = ref.watch(academicCalendarProvider);
  final todays = events.where((e) => e.isToday).toList();
  return todays.isNotEmpty ? todays.first : null;
});


class AcademicCalendarNotifier
    extends StateNotifier<List<AcademicCalendarEventModel>> {
  AcademicCalendarNotifier() : super([]) {
    loadEvents();
  }

  /// [academicYear] verilmezse bugünün öğretim yılı. Burada sabit
  /// '2025-2026' vardı: 2026-2027'de Özet hiçbir tatili tanımıyordu.
  Future<void> loadEvents({String? academicYear}) async {
    try {
      final rawList = await DatabaseHelper.instance.academicCalendarGetir(
          academicYear: academicYear ?? AppDateFormatter.academicYearLabel());
      // Okuma sürerken sağlayıcı kapanmış olabilir (hesap değişimi).
      if (!mounted) return;

      // Kayıt kayıt okunur: tek bozuk satır bütün takvimi boşaltıp
      // bütün tatilleri silmesin (25 Aralık 2026).
      final olaylar = <AcademicCalendarEventModel>[];
      for (final map in rawList) {
        try {
          olaylar.add(AcademicCalendarEventModel.fromMap(map));
        } catch (e) {
          debugPrint('Takvim kaydı okunamadı, atlandı (${map['id']}): $e');
        }
      }
      state = olaylar;
    } catch (e, stackTrace) {
      debugPrint('---------------- HATA DETAYI (AcademicCalendarNotifier.loadEvents) ----------------');
      debugPrint('Hata Mesajı : $e');
      debugPrint('Kod Satırı   : $stackTrace');
      debugPrint('----------------------------------------------------------------------------------');
      if (mounted) state = [];
    }
  }

  Future<bool> addEvent(AcademicCalendarEventModel event) async {
    try {
      final id = await DatabaseHelper.instance.academicCalendarEkle(event.toMap());
      if (id > 0) {
        if (mounted) state = [...state, event.copyWith(id: id)];
        return true;
      }
      return false;
    } catch (e, stackTrace) {
      debugPrint('---------------- HATA DETAYI (AcademicCalendarNotifier.addEvent) ----------------');
      debugPrint('Hata Mesajı : $e');
      debugPrint('Kod Satırı   : $stackTrace');
      debugPrint('--------------------------------------------------------------------------------');
      return false;
    }
  }

  Future<void> syncFromCloud(List<AcademicCalendarEventModel> cloudEvents) async {
    try {
      final maps = cloudEvents.map((e) => e.toMap()).toList();
      await DatabaseHelper.instance.academicCalendarTopluGuncelle(maps);
      if (mounted) state = cloudEvents;
    } catch (e, stackTrace) {
      debugPrint('---------------- HATA DETAYI (AcademicCalendarNotifier.syncFromCloud) ----------------');
      debugPrint('Hata Mesajı : $e');
      debugPrint('Kod Satırı   : $stackTrace');
      debugPrint('------------------------------------------------------------------------------------');
    }
  }
}
