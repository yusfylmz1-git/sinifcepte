import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import '../../auth_profile/data/models/teacher_profile_model.dart';
import '../models/lesson_model.dart';
import '../models/schedule_settings.dart';
import '../../../core/pdf/pdf_tr_fonts.dart';
import '../../../core/utils/date_formatter.dart';
import '../../../core/utils/name_formatter.dart';
import '../../../shared/screens/pdf_preview_screen.dart';
import 'program_gunleri.dart';

/// SınıfCepte - MEB Standartlarında A4 Haftalık Ders Programı PDF Üreticisi
///
/// 27 Aralık 2026: belge hep A4 yatay kuruluyordu ama doğrudan Android
/// yazdırma penceresi açılıyor, pencere dikey A4 varsaydığı için sayfa dikey
/// kağıda küçültülüyordu. Artık öbür belgeler gibi uygulama içi önizleme
/// açılır ([onizle]); yazdırma penceresi yatay A4 ile gelir. "WhatsApp /
/// Paylaş" düğmesi önizlemesiz doğrudan paylaşır ([paylas]).
class SchedulePdfGenerator {
  SchedulePdfGenerator._();

  static String get dosyaAdi => 'Haftalik_Ders_Programi_${AppDateFormatter.academicYearLabel()}.pdf';

  /// Uygulama içi önizleme: Yazdır (yatay A4) ve Paylaş düğmeleriyle.
  static Future<void> onizle({
    required BuildContext context,
    required List<LessonModel> lessons,
    required ScheduleSettings settings,
    required TeacherProfileModel profile,
  }) => PdfPreviewScreen.open(
    context,
    title: 'Haftalık Ders Programı',
    subtitle: 'A4 yatay • ${AppDateFormatter.academicYearLabel()}',
    fileName: dosyaAdi,
    yazdirmaBicimi: PdfPageFormat.a4.landscape,
    documentBuilder: (_) => belgeUret(lessons: lessons, settings: settings, profile: profile),
  );

  /// Önizlemesiz doğrudan paylaşım (WhatsApp vb.).
  static Future<void> paylas({
    required BuildContext context,
    required List<LessonModel> lessons,
    required ScheduleSettings settings,
    required TeacherProfileModel profile,
  }) async {
    try {
      final b = await belgeUret(lessons: lessons, settings: settings, profile: profile);
      await Printing.sharePdf(bytes: b, filename: dosyaAdi);
    } catch (e, st) {
      debugPrint('Ders programı paylaşılamadı: $e\n$st');
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Ders programı paylaşılamadı. Tekrar deneyin.')));
      }
    }
  }

  /// A4 yatay tek sayfa belge.
  @visibleForTesting
  static Future<Uint8List> belgeUret({
    required List<LessonModel> lessons,
    required ScheduleSettings settings,
    required TeacherProfileModel profile,
  }) async {
    final doc = await PdfTrFonts.document();

    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4.landscape,
        margin: const pw.EdgeInsets.all(24),
        build: (pw.Context ctx) {
          return pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              // 1. ÜST BAŞLIK
              _buildHeader(profile),
              pw.SizedBox(height: 14),

              // 2. HAFTALIK DERS MATRİS TABLOSU
              pw.Expanded(child: _buildScheduleTable(lessons, settings)),
              pw.SizedBox(height: 12),

              // 3. İMZA VE ONAY ALANI
              _buildFooter(profile),
            ],
          );
        },
      ),
    );

    return PdfTrFonts.kaydet(doc);
  }

  static pw.Widget _buildHeader(TeacherProfileModel profile) {
    final school = profile.schoolName.isNotEmpty ? profile.schoolName.toUpperTr() : 'MİLLÎ EĞİTİM BAKANLIĞI';
    final teacher = profile.fullName.isNotEmpty ? profile.fullName : 'Öğretmen';
    final branch = profile.branch.isNotEmpty ? profile.branch : 'Branş Belirtilmedi';

    return pw.Container(
      padding: const pw.EdgeInsets.only(bottom: 8),
      decoration: const pw.BoxDecoration(
        border: pw.Border(bottom: pw.BorderSide(color: PdfColors.grey400, width: 1.5)),
      ),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Text(
                school,
                style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 13, color: PdfColors.blue900),
              ),
              pw.SizedBox(height: 2),
              pw.Text(
                'ÖĞRETMEN HAFTALIK DERS DAĞITIM ÇİZELGESİ',
                style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 11, color: PdfColors.black),
              ),
            ],
          ),
          pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.end,
            children: [
              pw.Text(
                'Öğretmen: $teacher ($branch)',
                style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 11, color: PdfColors.black),
              ),
              pw.SizedBox(height: 2),
              pw.Text(
                'Eğitim Öğretim Yılı: ${AppDateFormatter.academicYearLabel()}',
                style: pw.TextStyle(fontSize: 10, color: PdfColors.grey700),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// Tablonun başlığı ve satırları. Hafta sonu sütunu yalnız o güne ders
  /// varsa eklenir (27 Aralık 2026; eskiden hafta sonu dersi PDF'e hiç
  /// girmiyordu).
  @visibleForTesting
  static ({List<String> basliklar, List<List<String>> satirlar}) tabloVerisi(
    List<LessonModel> lessons,
    ScheduleSettings settings,
  ) {
    final gunler = programGunleri(lessons);
    final headers = ['Ders / Saat', ...gunler];

    // Satırları oluştur (Ders saatleri + Öğle arası)
    final rows = <List<String>>[];

    for (int i = 0; i < settings.dailyLessonCount; i++) {
      // Öğle arası satırı ekle
      if (settings.hasLunchBreak && i == settings.lunchBreakAfterLesson) {
        final lunchTime = settings.calculateLunchTimeRange();
        rows.add(['ÖĞLE ARASI\n$lunchTime', for (final _ in gunler) 'ÖĞLE ARASI']);
      }

      final timeRange = settings.calculateTimeRange(i);
      final row = <String>['${i + 1}. Ders\n$timeRange'];

      for (final day in gunler) {
        final lesson = lessons.where((l) => l.day == day && l.lessonHourIndex == i).firstOrNull;
        if (lesson != null) {
          row.add('${lesson.className}\n${lesson.lessonName}');
        } else {
          row.add('-');
        }
      }
      rows.add(row);
    }
    return (basliklar: headers, satirlar: rows);
  }

  static pw.Widget _buildScheduleTable(List<LessonModel> lessons, ScheduleSettings settings) {
    final (:basliklar, :satirlar) = tabloVerisi(lessons, settings);
    return pw.TableHelper.fromTextArray(
      headers: basliklar,
      data: satirlar,
      border: pw.TableBorder.all(color: PdfColors.grey400, width: 0.8),
      headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 10, color: PdfColors.white),
      headerDecoration: const pw.BoxDecoration(color: PdfColors.blue800),
      headerAlignment: pw.Alignment.center,
      cellAlignment: pw.Alignment.center,
      cellStyle: pw.TextStyle(fontSize: 9.5),
      cellPadding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      columnWidths: {
        0: const pw.FixedColumnWidth(85), // Saat sütunu
        for (var i = 1; i < basliklar.length; i++) i: const pw.FlexColumnWidth(1),
      },
    );
  }

  static pw.Widget _buildFooter(TeacherProfileModel profile) {
    return pw.Row(
      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
      crossAxisAlignment: pw.CrossAxisAlignment.end,
      children: [
        pw.Text(
          // Yıl boş bırakılır: sabit "2026" ertesi yıl yanlış basılıyordu.
          'Yukarıdaki ders programı ..../..../........ tarihinde yürürlüğe girmiştir.',
          style: pw.TextStyle(fontSize: 8.5, color: PdfColors.grey700),
        ),
        pw.Row(
          children: [
            pw.Column(
              children: [
                pw.Text(
                  profile.fullName.isNotEmpty ? profile.fullName : 'Öğretmen',
                  style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 9.5),
                ),
                pw.SizedBox(height: 2),
                pw.Text('Ders Öğretmeni', style: pw.TextStyle(fontSize: 8.5)),
                pw.SizedBox(height: 18),
                pw.Text('İmza: ...................', style: pw.TextStyle(fontSize: 8.5)),
              ],
            ),
            pw.SizedBox(width: 50),
            pw.Column(
              children: [
                pw.Text('Okul Müdürü', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 9.5)),
                pw.SizedBox(height: 2),
                pw.Text('Mühür / İmza', style: pw.TextStyle(fontSize: 8.5)),
                pw.SizedBox(height: 18),
                pw.Text('İmza: ...................', style: pw.TextStyle(fontSize: 8.5)),
              ],
            ),
          ],
        ),
      ],
    );
  }
}
