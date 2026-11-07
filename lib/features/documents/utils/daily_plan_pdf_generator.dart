import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../../core/pdf/pdf_tr_fonts.dart';
import '../../auth_profile/data/models/teacher_profile_model.dart';
import '../../../core/utils/name_formatter.dart';

/// SınıfCepte - MEB Türkiye Yüzyılı Maarif Modeli (TYMM) Günlük Ders Planı PDF Üreticisi
class DailyPlanPdfGenerator {
  DailyPlanPdfGenerator._();

  /// Tek bir haftaya ait TYMM Günlük Ders Planı PDF belgesini üretir.
  static Future<Uint8List> generate({
    required Map<String, dynamic> planData,
    required TeacherProfileModel teacher,
    String? academicYear,
    PdfPageFormat format = PdfPageFormat.a4,
  }) async {
    final pdf = await PdfTrFonts.document();

    _haftaSayfasiniEkle(
      pdf: pdf,
      planData: planData,
      teacher: teacher,
      academicYear: academicYear,
      format: format,
    );

    return PdfTrFonts.kaydet(pdf);
  }

  /// 1'den 36'ya kadar tüm haftaları içeren toplu yıllık ders işleniş planı kitapçığı üretir.
  static Future<Uint8List> generateFullYearPdf({
    required List<Map<String, dynamic>> allWeeksPlanData,
    required TeacherProfileModel teacher,
    required String ders,
    required String sinif,
    String? academicYear,
    PdfPageFormat format = PdfPageFormat.a4,
  }) async {
    final pdf = await PdfTrFonts.document();

    final okulAdi = teacher.schoolName.trim().isNotEmpty
        ? teacher.schoolName.trim().toUpperTr()
        : 'T.C. MİLLÎ EĞİTİM BAKANLIĞI';
    final ogretmenAdi = teacher.fullName.trim().isNotEmpty
        ? teacher.fullName.trim()
        : 'Ders Öğretmeni';
    final mudurAdi = teacher.schoolPrincipalName.trim().isNotEmpty
        ? teacher.schoolPrincipalName.trim()
        : 'Okul Müdürü';
    final yil = (academicYear != null && academicYear.trim().isNotEmpty)
        ? academicYear.trim()
        : '';

    // 1. Resmî Kapak Sayfası
    pdf.addPage(
      pw.Page(
        pageFormat: format,
        margin: const pw.EdgeInsets.all(32),
        build: (context) => _resmiKapakSayfasi(
          okulAdi: okulAdi,
          ders: ders,
          sinif: sinif,
          ogretmenAdi: ogretmenAdi,
          mudurAdi: mudurAdi,
          academicYear: yil,
        ),
      ),
    );

    // 2. Her bir hafta için ders planı sayfalarını ekle
    for (final planData in allWeeksPlanData) {
      _haftaSayfasiniEkle(
        pdf: pdf,
        planData: planData,
        teacher: teacher,
        academicYear: yil,
        format: format,
      );
    }

    return PdfTrFonts.kaydet(pdf);
  }

  static void _haftaSayfasiniEkle({
    required pw.Document pdf,
    required Map<String, dynamic> planData,
    required TeacherProfileModel teacher,
    String? academicYear,
    PdfPageFormat format = PdfPageFormat.a4,
  }) {
    final meta = planData['meta'] as Map<String, dynamic>? ?? {};
    final kazanimlarVeSurec = planData['kazanimlar_ve_surec'] as Map<String, dynamic>? ?? {};
    final ozelAlanlar = planData['ozel_alanlar'] as Map<String, dynamic>? ?? {};
    final ogretimSureci = planData['ogretim_sureci'] as Map<String, dynamic>? ?? {};
    final farklilastirma = ogretimSureci['farklilastirma'] as Map<String, dynamic>? ?? {};

    final ders = meta['ders']?.toString() ?? 'Ders';
    final sinif = meta['sinif']?.toString() ?? '';
    final hafta = meta['hafta']?.toString() ?? '1. Hafta';
    final tarihAraligi = meta['tarih_araligi']?.toString() ?? '';
    final dersSaati = meta['ders_saati']?.toString() ?? '—';
    final temaUnite = meta['tema_unite']?.toString() ?? '';

    final ciktilar = (kazanimlarVeSurec['ogrenme_ciktilari'] as List<dynamic>?)
            ?.map((e) => e.toString())
            .toList() ??
        [];
    final surecAdimlari = (kazanimlarVeSurec['surec_bilesenleri'] as List<dynamic>?)
            ?.map((e) => e.toString())
            .toList() ??
        [];

    final bloklar = (kazanimlarVeSurec['bloklar'] as List<dynamic>?)
            ?.whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList() ??
        [];
    final durum = meta['durum']?.toString() ?? 'ders';
    final otpNotu = meta['otp_notu'] == true;
    final konu = meta['konu']?.toString() ?? '';
    final kaynak = meta['kaynak']?.toString() ?? '';
    final olcme = ozelAlanlar['olcme_degerlendirme']?.toString() ?? '';
    final belirliGun = ozelAlanlar['belirli_gun_ve_haftalar']?.toString() ?? '';
    final alanBecerileri = ozelAlanlar['alan_becerileri']?.toString() ?? '';
    final kavramsalBeceriler = ozelAlanlar['kavramsal_beceriler']?.toString() ?? '';
    final sdb = ozelAlanlar['sosyal_duygusal_ogrenme_becerileri']?.toString() ?? '';
    final ob = ozelAlanlar['okuryazarlik_becerileri']?.toString() ?? '';
    final degerler = ozelAlanlar['degerler']?.toString() ?? '';
    final disiplinlerArasi = ozelAlanlar['disiplinler_arasi_iliskiler']?.toString() ?? '';

    final uygulamalar = ogretimSureci['ogrenme_ogretme_uygulamalari']?.toString() ?? '';

    final dikkatCekme = ogretimSureci['dikkat_cekme']?.toString() ?? '';
    final guduleme = ogretimSureci['guduleme']?.toString() ?? '';
    final derseGecis = ogretimSureci['derse_gecis']?.toString() ?? '';
    final List<String> etkinlikler = (ogretimSureci['etkinlikler'] as List<dynamic>?)
            ?.map((e) => e.toString())
            .toList() ??
        [];
    if (etkinlikler.isEmpty && uygulamalar.isNotEmpty) {
      etkinlikler.addAll(uygulamalar.split('\n').where((s) => s.trim().isNotEmpty));
    }

    final bireyselEtkinlikler = ogretimSureci['bireysel_etkinlikler']?.toString() ?? '';
    final gruplaEtkinlikler = ogretimSureci['grupla_etkinlikler']?.toString() ?? '';
    final ozet = ogretimSureci['ozet']?.toString() ?? '';

    final zenginlestirme = farklilastirma['zenginlestirme']?.toString() ?? '';
    final destekleme = farklilastirma['destekleme']?.toString() ?? '';
    final genelFarklilastirma = farklilastirma['genel_aciklama']?.toString() ?? '';

    final okulAdi = teacher.schoolName.trim().isNotEmpty
        ? teacher.schoolName.trim().toUpperTr()
        : 'T.C. MİLLÎ EĞİTİM BAKANLIĞI';
    final ogretmenAdi = teacher.fullName.trim().isNotEmpty
        ? teacher.fullName.trim()
        : 'Ders Öğretmeni';
    final mudurAdi = teacher.schoolPrincipalName.trim().isNotEmpty
        ? teacher.schoolPrincipalName.trim()
        : 'Okul Müdürü';
    final yil = (academicYear != null && academicYear.trim().isNotEmpty)
        ? academicYear.trim()
        : '';

    pdf.addPage(
      pw.MultiPage(
        // Varsayılan 20 sayfa sınırı aşılıyordu (TooManyPagesException):
        // bir haftanın 24 kazanımı (Türkçe 5) birkaç sayfa tutabilir.
        maxPages: 200,
        pageFormat: format,
        margin: const pw.EdgeInsets.symmetric(horizontal: 24, vertical: 20),
        header: (context) => _ustBilgi(
          okulAdi: okulAdi,
          ders: ders,
          sinif: sinif,
          hafta: hafta,
          academicYear: yil,
          maarif: meta['maarif'] != false,
        ),
        footer: (context) => _altBilgi(context),
        build: (context) => [
          pw.SizedBox(height: 8),

          // A. MEB BÖLÜMÜ — her satırın kaynağı MEB yıllık planı / öğretim
          // programıdır. Kaynakta olmayan alan BOŞ basılır, uydurulmaz.
          _bilgiTablosu(
            ders: ders,
            sinif: sinif,
            hafta: hafta,
            tarih: tarihAraligi,
            sure: dersSaati == '—' ? '' : dersSaati,
            tema: temaUnite,
            konu: konu,
            belirliGun: belirliGun,
            academicYear: yil,
          ),
          pw.SizedBox(height: 10),

          _bolumBasligi('1. ÖĞRENME ÇIKTILARI VE SÜREÇ BİLEŞENLERİ'),
          pw.SizedBox(height: 4),
          if (durum == 'otp')
            _notKutusu('Okul Temelli Planlama haftası (MEB yıllık planı). '
                'İçeriği zümre öğretmenler kurulu belirler.')
          else if (durum == 'bos' && bloklar.isEmpty)
            _notKutusu('MEB yıllık planında bu hafta için öğrenme çıktısı '
                'yazılmamıştır.')
          else ...[
            for (var i = 0; i < bloklar.length; i++)
              _kazanimBlogu(
                bloklar[i],
                grupGoster: i == 0 || bloklar[i]['grup'] != bloklar[i - 1]['grup'],
              ),
            if (bloklar.isEmpty && ciktilar.isNotEmpty)
              _maddeKutusu(baslik: 'Öğrenme Çıktıları:', maddeler: ciktilar),
            if (bloklar.isEmpty && surecAdimlari.isNotEmpty)
              _maddeKutusu(baslik: 'Süreç Bileşenleri:', maddeler: surecAdimlari),
          ],
          if (otpNotu) ...[
            pw.SizedBox(height: 3),
            _notKutusu('Bu haftanın bir bölümü okul temelli planlamaya '
                'ayrılmıştır (MEB yıllık planı).'),
          ],
          pw.SizedBox(height: 10),

          _bolumBasligi('2. PROGRAMLAR ARASI BİLEŞENLER VE BECERİLER'),
          pw.SizedBox(height: 4),
          _becerilerTablosu(
            alanBecerileri: alanBecerileri,
            kavramsalBeceriler: kavramsalBeceriler,
            sdb: sdb,
            ob: ob,
            degerler: degerler,
            disiplinlerArasi: disiplinlerArasi,
          ),
          pw.SizedBox(height: 10),

          _bolumBasligi('3. ÖLÇME VE DEĞERLENDİRME / FARKLILAŞTIRMA'),
          pw.SizedBox(height: 4),
          _farklilastirmaTablosu(
            olcme: olcme,
            genel: genelFarklilastirma,
            zenginlestirme: zenginlestirme,
            destekleme: destekleme,
          ),
          pw.SizedBox(height: 10),

          // B. ÖĞRETMEN BÖLÜMÜ — MEB bu alanları vermez (Yönerge m.6/2:
          // plan ders öğretmenince hazırlanır). Boş satır basılır.
          _bolumBasligi('4. ÖĞRETMEN BÖLÜMÜ (ders öğretmenince doldurulur)'),
          pw.SizedBox(height: 4),
          _ogretmenBolumu(
            uygulamalar: etkinlikler.isNotEmpty
                ? etkinlikler
                : [
                    for (final x in [
                      dikkatCekme,
                      guduleme,
                      derseGecis,
                      bireyselEtkinlikler,
                      gruplaEtkinlikler,
                      ozet,
                    ])
                      if (x.trim().isNotEmpty) x,
                  ],
          ),
          if (kaynak.isNotEmpty) ...[
            pw.SizedBox(height: 6),
            pw.Text(
              'Kaynak: $kaynak. Taslaktır; zümre öğretmenler kurulunda gözden geçirilir.',
              style: const pw.TextStyle(fontSize: 6.5, color: PdfColors.grey700),
            ),
          ],
          pw.SizedBox(height: 18),

          // İMZA ALANI
          _imzaAlani(
            ogretmenAdi: ogretmenAdi,
            mudurAdi: mudurAdi,
          ),
        ],
      ),
    );
  }

  static pw.Widget _resmiKapakSayfasi({
    required String okulAdi,
    required String ders,
    required String sinif,
    required String ogretmenAdi,
    required String mudurAdi,
    required String academicYear,
  }) {
    return pw.Container(
      width: double.infinity,
      height: double.infinity,
      padding: const pw.EdgeInsets.all(24),
      decoration: pw.BoxDecoration(
        border: pw.Border.all(color: PdfColors.blueGrey800, width: 2),
      ),
      child: pw.Column(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        crossAxisAlignment: pw.CrossAxisAlignment.center,
        children: [
          pw.Column(
            children: [
              pw.SizedBox(height: 10),
              pw.Text(
                'T.C.',
                style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold),
                textAlign: pw.TextAlign.center,
              ),
              pw.Text(
                'MİLLÎ EĞİTİM BAKANLIĞI',
                style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold),
                textAlign: pw.TextAlign.center,
              ),
              pw.SizedBox(height: 12),
              pw.Text(
                okulAdi,
                style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold, color: PdfColors.blueGrey900),
                textAlign: pw.TextAlign.center,
              ),
              pw.SizedBox(height: 8),
              pw.Container(
                height: 1.5,
                width: 240,
                color: PdfColors.blueGrey800,
              ),
            ],
          ),
          pw.Column(
            children: [
              pw.Text(
                'TÜRKİYE YÜZYILI MAARİF MODELİ',
                style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold, color: PdfColors.blue800),
                textAlign: pw.TextAlign.center,
              ),
              pw.SizedBox(height: 10),
              pw.Text(
                'GÜNLÜK DERS İŞLENİŞ PLANLARI',
                style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold),
                textAlign: pw.TextAlign.center,
              ),
              pw.Text(
                '(HAFTALIK PLANLAR DOSYASI)',
                style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold, color: PdfColors.grey700),
                textAlign: pw.TextAlign.center,
              ),
              pw.SizedBox(height: 10),
              // Ders işlenişi alanlarının bir bölümü şablondur; belge
              // zümre onayından geçmeden resmî plan yerine geçmez.
              pw.Text(
                'TASLAK — Zümre öğretmenler kurulunca gözden geçirilmesi gerekir.',
                style: pw.TextStyle(
                  fontSize: 9,
                  fontWeight: pw.FontWeight.bold,
                  color: PdfColors.red700,
                ),
                textAlign: pw.TextAlign.center,
              ),
              pw.SizedBox(height: 24),
              pw.Container(
                padding: const pw.EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                decoration: pw.BoxDecoration(
                  color: PdfColors.grey100,
                  border: pw.Border.all(color: PdfColors.grey400, width: 0.8),
                  borderRadius: const pw.BorderRadius.all(pw.Radius.circular(4)),
                ),
                child: pw.Column(
                  children: [
                    pw.Text('DERS: ${ders.toUpperTr()}', style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold)),
                    pw.SizedBox(height: 4),
                    pw.Text('SINIF: $sinif', style: const pw.TextStyle(fontSize: 11)),
                    pw.SizedBox(height: 4),
                    pw.Text('ÖĞRETİM YILI: $academicYear', style: const pw.TextStyle(fontSize: 11)),
                  ],
                ),
              ),
            ],
          ),
          _imzaAlani(
            ogretmenAdi: ogretmenAdi,
            mudurAdi: mudurAdi,
          ),
        ],
      ),
    );
  }

  static pw.Widget _ustBilgi({
    required String okulAdi,
    required String ders,
    required String sinif,
    required String hafta,
    String? academicYear,
    bool maarif = true,
  }) {
    // 4, 8 ve 12. sınıflar 2026-27'de hâlâ eski programda; onlara "Maarif
    // Modeli" başlığı basılıyordu.
    final tur = maarif ? 'TÜRKİYE YÜZYILI MAARİF MODELİ (TYMM) DERS İŞLENİŞ PLANI' : 'DERS PLANI';
    return pw.Column(
      children: [
        pw.Center(
          child: pw.Text(
            'T.C.',
            style: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold),
            textAlign: pw.TextAlign.center,
          ),
        ),
        pw.Center(
          child: pw.Text(
            'MİLLÎ EĞİTİM BAKANLIĞI',
            style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold),
            textAlign: pw.TextAlign.center,
          ),
        ),
        pw.Center(
          child: pw.Text(
            okulAdi,
            style: pw.TextStyle(fontSize: 9.5, fontWeight: pw.FontWeight.bold),
            textAlign: pw.TextAlign.center,
          ),
        ),
        pw.SizedBox(height: 2),
        pw.Center(
          child: pw.Text(
            '${academicYear != null && academicYear.isNotEmpty ? '$academicYear ' : ''}$tur',
            style: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold),
            textAlign: pw.TextAlign.center,
          ),
        ),
        pw.Divider(thickness: 0.8, color: PdfColors.grey700),
      ],
    );
  }

  static pw.Widget _altBilgi(pw.Context context) {
    return pw.Container(
      alignment: pw.Alignment.centerRight,
      padding: const pw.EdgeInsets.only(top: 4),
      child: pw.Text(
        'Sayfa ${context.pageNumber} / ${context.pagesCount}',
        style: const pw.TextStyle(fontSize: 7, color: PdfColors.grey600),
      ),
    );
  }

  static pw.Widget _bolumBasligi(String baslik) {
    return pw.Container(
      width: double.infinity,
      padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: const pw.BoxDecoration(
        color: PdfColors.grey200,
        borderRadius: pw.BorderRadius.all(pw.Radius.circular(2)),
      ),
      child: pw.Text(
        baslik,
        style: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold, color: PdfColors.blueGrey900),
      ),
    );
  }

  static pw.Widget _bilgiTablosu({
    required String ders,
    required String sinif,
    required String hafta,
    required String tarih,
    required String sure,
    required String tema,
    required String belirliGun,
    String konu = '',
    String? academicYear,
  }) {
    final kenar = pw.TableBorder.all(color: PdfColors.grey400, width: 0.5);
    pw.TableRow tek(String baslik, String deger) => pw.TableRow(
          children: [_hucre(baslik, bold: true, gri: true), _hucre(deger)],
        );
    return pw.Column(
      children: [
        pw.Table(
          border: kenar,
          columnWidths: {
            0: const pw.FlexColumnWidth(1.2),
            1: const pw.FlexColumnWidth(2.0),
            2: const pw.FlexColumnWidth(1.2),
            3: const pw.FlexColumnWidth(2.0),
          },
          children: [
            pw.TableRow(
              children: [
                _hucre('Ders / Sınıf', bold: true, gri: true),
                _hucre('$ders - $sinif'),
                _hucre('Öğretim Yılı', bold: true, gri: true),
                _hucre(academicYear ?? ''),
              ],
            ),
            pw.TableRow(
              children: [
                _hucre('Hafta / Tarih', bold: true, gri: true),
                _hucre('$hafta (${tarih.isNotEmpty ? tarih : "-"})'),
                _hucre('Ders Saati', bold: true, gri: true),
                _hucre(sure),
              ],
            ),
          ],
        ),
        pw.Table(
          border: kenar,
          columnWidths: {
            0: const pw.FlexColumnWidth(1.2),
            1: const pw.FlexColumnWidth(5.2),
          },
          children: [
            tek('Tema / Ünite', tema),
            if (konu.isNotEmpty) tek('Konu / İçerik Çerçevesi', konu),
            if (belirliGun.isNotEmpty) tek('Belirli Gün/Hafta', belirliGun),
          ],
        ),
      ],
    );
  }

  static pw.Widget _maddeKutusu({
    required String baslik,
    required List<String> maddeler,
  }) {
    return pw.Container(
      padding: const pw.EdgeInsets.all(5),
      decoration: pw.BoxDecoration(
        border: pw.Border.all(color: PdfColors.grey300, width: 0.5),
        borderRadius: const pw.BorderRadius.all(pw.Radius.circular(2)),
      ),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(
            baslik,
            style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold, color: PdfColors.blueGrey800),
          ),
          pw.SizedBox(height: 2),
          for (final m in maddeler)
            pw.Padding(
              padding: const pw.EdgeInsets.only(left: 6, top: 1),
              child: pw.Row(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text('• ', style: const pw.TextStyle(fontSize: 8)),
                  pw.Expanded(
                    child: pw.Text(
                      m,
                      style: const pw.TextStyle(fontSize: 7.8, height: 1.15),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  static pw.Widget _becerilerTablosu({
    required String alanBecerileri,
    required String kavramsalBeceriler,
    required String sdb,
    required String ob,
    required String degerler,
    required String disiplinlerArasi,
  }) {
    // Kaynakta yoksa BOŞ: önce SDB/OB/değer listeleri ve disiplinler arası
    // ilişki cümlesi uyduruluyordu (7 Kasım 2026 denetimi).
    final effectiveAlan = alanBecerileri;
    final effectiveKavramsal = kavramsalBeceriler;
    final effectiveSdb = sdb;
    final effectiveOb = ob;
    final effectiveDegerler = degerler;
    final effectiveDisiplinler = disiplinlerArasi;

    return pw.Table(
      border: pw.TableBorder.all(color: PdfColors.grey400, width: 0.5),
      columnWidths: {
        0: const pw.FlexColumnWidth(1.4),
        1: const pw.FlexColumnWidth(3.2),
      },
      children: [
        pw.TableRow(
          children: [
            _hucre('Alan Becerileri (AB)', bold: true, gri: true),
            _hucre(effectiveAlan),
          ],
        ),
        pw.TableRow(
          children: [
            _hucre('Kavramsal Beceriler (KB)', bold: true, gri: true),
            _hucre(effectiveKavramsal),
          ],
        ),
        pw.TableRow(
          children: [
            _hucre('Sosyal-Duygusal (SDB)', bold: true, gri: true),
            _hucre(effectiveSdb),
          ],
        ),
        pw.TableRow(
          children: [
            _hucre('Okuryazarlık (OB)', bold: true, gri: true),
            _hucre(effectiveOb),
          ],
        ),
        pw.TableRow(
          children: [
            _hucre('Erdem-Değer-Eylem', bold: true, gri: true),
            _hucre(effectiveDegerler),
          ],
        ),
        pw.TableRow(
          children: [
            _hucre('Disiplinler Arası İlişki', bold: true, gri: true),
            _hucre(effectiveDisiplinler),
          ],
        ),
      ],
    );
  }

  /// Öğretmenin dolduracağı bölüm: MEB'in vermediği alanlar boş satırdır.
  ///
  /// Önce bu alanlar sabit cümlelerle doluydu ("Konuyla ilgili merak
  /// uyandırıcı soru…", dört genel etkinlik, "Öğrencilerin bireysel
  /// farklılıkları göz ardı edilmemelidir…"); kaynağı yoktu.
  static pw.Widget _ogretmenBolumu({required List<String> uygulamalar}) {
    pw.Widget bos(int satir) => pw.Column(
          children: [
            for (var i = 0; i < satir; i++)
              pw.Container(
                height: 13,
                decoration: const pw.BoxDecoration(
                  border: pw.Border(
                    bottom: pw.BorderSide(color: PdfColors.grey300, width: 0.5),
                  ),
                ),
              ),
          ],
        );
    return pw.Table(
      border: pw.TableBorder.all(color: PdfColors.grey400, width: 0.5),
      columnWidths: {
        0: const pw.FlexColumnWidth(1.4),
        1: const pw.FlexColumnWidth(3.2),
      },
      children: [
        _satirTablo('Öğrenme-Öğretme Uygulamaları',
            uygulamalar.isNotEmpty ? _maddelerHucresi(uygulamalar) : bos(5)),
        _satirTablo('Araç-Gereç ve Kaynaklar', bos(2)),
        _satirTablo('Sınıfa Özel Uyarlamalar / Bireysel Farklılıklar', bos(2)),
        _satirTablo('Uygulamaya İlişkin Açıklama / Öğretmen Yansıtması', bos(2)),
      ],
    );
  }

  static pw.TableRow _satirTablo(String baslik, pw.Widget icerik) => pw.TableRow(
        children: [
          _hucre(baslik, bold: true, gri: true),
          pw.Padding(
            padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 2),
            child: icerik,
          ),
        ],
      );

  /// Bilgi notu (OTP haftası, MEB'in içerik yazmadığı hafta).
  static pw.Widget _notKutusu(String metin) => pw.Container(
        width: double.infinity,
        padding: const pw.EdgeInsets.all(5),
        decoration: pw.BoxDecoration(
          color: PdfColors.grey100,
          border: pw.Border.all(color: PdfColors.grey400, width: 0.5),
        ),
        child: pw.Text(metin, style: const pw.TextStyle(fontSize: 7.8)),
      );

  /// Bir kazanımın MEB'in yazdığı yapısı: grup başlığı, kod + resmî ad,
  /// kazanım metni, süreç bileşenleri, açıklama, kaynak notu.
  static pw.Widget _kazanimBlogu(Map<String, dynamic> b, {bool grupGoster = true}) {
    String m(String k) => (b[k] ?? '').toString().trim();
    final adimlar =
        (b['adimlar'] as List?)?.map((e) => e.toString()).toList() ?? const <String>[];
    final kod = m('kod');
    final resmiAd = m('resmi_ad');
    final metin = m('metin');
    // Resmî ad varsa başlık "KOD. Resmî Ad", metin alt satırda; yoksa
    // "KOD. Metin" tek satır.
    final baslik = [
      if (kod.isNotEmpty) '$kod.',
      if (resmiAd.isNotEmpty) resmiAd else metin,
    ].where((x) => x.isNotEmpty).join(' ');
    return pw.Container(
      width: double.infinity,
      margin: const pw.EdgeInsets.only(bottom: 3),
      padding: const pw.EdgeInsets.all(5),
      decoration: pw.BoxDecoration(
        border: pw.Border.all(color: PdfColors.grey300, width: 0.5),
      ),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          for (final ust in [if (grupGoster) m('grup'), m('beceri')])
            if (ust.isNotEmpty)
              pw.Text(ust,
                  style: pw.TextStyle(
                      fontSize: 7.2, fontWeight: pw.FontWeight.bold, color: PdfColors.grey700)),
          pw.Text(baslik,
              style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold, height: 1.15)),
          if (resmiAd.isNotEmpty && metin.isNotEmpty)
            pw.Text(metin, style: const pw.TextStyle(fontSize: 7.8, height: 1.15)),
          for (final a in adimlar)
            pw.Padding(
              padding: const pw.EdgeInsets.only(left: 8, top: 1),
              child: pw.Text(a, style: const pw.TextStyle(fontSize: 7.6, height: 1.15)),
            ),
          if (m('aciklama').isNotEmpty)
            pw.Padding(
              padding: const pw.EdgeInsets.only(left: 8, top: 2),
              child: pw.Text(m('aciklama'),
                  style: pw.TextStyle(fontSize: 7.4, fontStyle: pw.FontStyle.italic, height: 1.15)),
            ),
          if (m('kaynak_notu').isNotEmpty)
            pw.Text(m('kaynak_notu'),
                style: const pw.TextStyle(fontSize: 6.5, color: PdfColors.grey600)),
        ],
      ),
    );
  }

  static pw.Widget _maddelerHucresi(List<String> maddeler) {
    return pw.Container(
      padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4),
      color: PdfColors.white,
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          for (final m in maddeler)
            pw.Padding(
              padding: const pw.EdgeInsets.only(bottom: 2.5),
              child: pw.Row(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text('• ', style: const pw.TextStyle(fontSize: 7.5)),
                  pw.Expanded(
                    child: pw.Text(
                      m,
                      style: const pw.TextStyle(fontSize: 7.5, height: 1.2),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  static pw.Widget _farklilastirmaTablosu({
    required String olcme,
    required String genel,
    required String zenginlestirme,
    required String destekleme,
  }) {
    // Kaynakta yoksa BOŞ (önce farklılaştırma paragrafları uyduruluyordu).
    final fark = [genel, zenginlestirme, destekleme]
        .where((x) => x.trim().isNotEmpty)
        .join('\n');
    return pw.Table(
      border: pw.TableBorder.all(color: PdfColors.grey400, width: 0.5),
      columnWidths: {
        0: const pw.FlexColumnWidth(1.4),
        1: const pw.FlexColumnWidth(3.2),
      },
      children: [
        pw.TableRow(
          children: [
            _hucre('Ölçme ve Değerlendirme', bold: true, gri: true),
            _hucre(olcme),
          ],
        ),
        pw.TableRow(
          children: [
            _hucre('Farklılaştırma (Zenginleştirme / Destekleme)', bold: true, gri: true),
            _hucre(fark),
          ],
        ),
      ],
    );
  }

  static pw.Widget _imzaAlani({
    required String ogretmenAdi,
    required String mudurAdi,
  }) {
    return pw.Row(
      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
      children: [
        pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.center,
          children: [
            pw.Text('Ders Öğretmeni', style: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold)),
            pw.SizedBox(height: 2),
            pw.Text(ogretmenAdi, style: const pw.TextStyle(fontSize: 8)),
            pw.SizedBox(height: 20),
            pw.Text('İmza', style: const pw.TextStyle(fontSize: 7, color: PdfColors.grey600)),
          ],
        ),
        pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.center,
          children: [
            pw.Text('UYGUNDUR', style: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold)),
            pw.SizedBox(height: 2),
            pw.Text(mudurAdi, style: const pw.TextStyle(fontSize: 8)),
            pw.Text('Okul Müdürü', style: const pw.TextStyle(fontSize: 7.5)),
            pw.SizedBox(height: 12),
            pw.Text('Mühür / İmza', style: const pw.TextStyle(fontSize: 7, color: PdfColors.grey600)),
          ],
        ),
      ],
    );
  }

  static pw.Widget _hucre(
    String metin, {
    bool bold = false,
    bool gri = false,
  }) {
    return pw.Container(
      padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 3),
      color: gri ? PdfColors.grey100 : PdfColors.white,
      child: pw.Text(
        metin,
        style: pw.TextStyle(
          fontSize: 7.8,
          fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
          height: 1.15,
        ),
      ),
    );
  }
}
