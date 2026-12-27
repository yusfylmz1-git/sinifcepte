import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../../core/pdf/pdf_tr_fonts.dart';
import '../../../core/utils/date_formatter.dart';
import '../../auth_profile/data/models/teacher_profile_model.dart';
import '../../../core/utils/turkish_text.dart';

/// SınıfCepte - MEB Türkiye Yüzyılı Maarif Modeli (TYMM)
/// Ünitelendirilmiş Resmî Yıllık Ders Planı PDF Üreticisi
class AnnualPlanPdfGenerator {
  AnnualPlanPdfGenerator._();

  /// Türkçe karakter duyarlı büyük harf dönüşümü
  static String trUpper(String text) {
    return text
        .replaceAll('i', 'İ')
        .replaceAll('ı', 'I')
        .replaceAll('ğ', 'Ğ')
        .replaceAll('ü', 'Ü')
        .replaceAll('ş', 'Ş')
        .replaceAll('ö', 'Ö')
        .replaceAll('ç', 'Ç')
        // denetim: turkce-buyuk — Türkçe harfler yukarıda elle çevrildi
        .toUpperCase();
  }

  /// Başlıktaki "Haftalık Ders Saati": haftaların EN SIK saati.
  ///
  /// Önce ilk haftanınki alınıyordu; ilk hafta uyum (ORIENTATION) ya da OTP
  /// haftası olabildiği için ÇYDEM 8'de MEB her hafta 5 saat yazmışken başlık
  /// "2 Saat" diyordu. Eşitlikte önce gelen saat seçilir.
  static String haftalikSaat(List<Map<String, dynamic>> haftalar) {
    final say = <String, int>{};
    for (final h in haftalar) {
      final s = h['meta']?['ders_saati']?.toString().trim() ?? '';
      if (s.isEmpty || s == '—') continue;
      say[s] = (say[s] ?? 0) + 1;
    }
    if (say.isEmpty) return '—';
    return say.entries.reduce((a, b) => b.value > a.value ? b : a).key;
  }

  /// Tüm yıla ait A4 Yatay (Landscape) formatında MEB resmî yıllık plan PDF belgesini üretir.
  static Future<Uint8List> generate({
    required List<Map<String, dynamic>> allWeeksPlanData,
    required TeacherProfileModel teacher,
    required String ders,
    required String sinif,
    String? academicYear,
    String? weeklyLessonHours,
    PdfPageFormat format = PdfPageFormat.a4,
  }) async {
    final pdf = await PdfTrFonts.document();

    final okulAdi = teacher.schoolName.trim().isNotEmpty
        ? trUpper(teacher.schoolName.trim())
        : 'T.C. MİLLÎ EĞİTİM BAKANLIĞI';
    final ogretmenAdi = teacher.fullName.trim().isNotEmpty
        ? teacher.fullName.trim()
        : 'Ders Öğretmeni';
    final brans = teacher.branch.trim().isNotEmpty
        ? teacher.branch.trim()
        : ders;
    final mudurAdi = teacher.schoolPrincipalName.trim().isNotEmpty
        ? teacher.schoolPrincipalName.trim()
        : 'Okul Müdürü';
    final yil = (academicYear != null && academicYear.trim().isNotEmpty)
        ? academicYear.trim()
        : AppDateFormatter.academicYearLabel();
    final saat = (weeklyLessonHours != null && weeklyLessonHours.trim().isNotEmpty)
        ? weeklyLessonHours.trim()
        : haftalikSaat(allWeeksPlanData);

    // A4 Yatay (Landscape) Sayfa Formatı
    final landscapeFormat = format.landscape;

    pdf.addPage(
      pw.MultiPage(
        // Varsayılan 20 sayfa sınırı aşılıyordu (TooManyPagesException):
        // yıllık plan 41 haftayı ve haftada 50'ye varan kazanımı (Türkçe,
        // TDE 12) KESİLMEDEN taşır (bkz. _haftaTabloSatirlari).
        maxPages: 400,
        pageFormat: landscapeFormat,
        margin: const pw.EdgeInsets.symmetric(horizontal: 20, vertical: 18),
        header: (context) => _tabloUstBasligi(
          context: context,
          okulAdi: okulAdi,
          ders: ders,
          sinif: sinif,
          ogretmenAdi: ogretmenAdi,
          brans: brans,
          yil: yil,
          saat: saat,
        ),
        footer: (context) => _sayfaAltBilgisi(context),
        build: (context) => [
          _yillikPlanTablosu(allWeeksPlanData, saat),
          pw.SizedBox(height: 16),
          _onayVeImzaBlogu(
            ogretmenAdi: ogretmenAdi,
            brans: brans,
            mudurAdi: mudurAdi,
            yil: yil,
          ),
        ],
      ),
    );

    return PdfTrFonts.kaydet(pdf);
  }

  /// Sayfa Üst Bilgisi (Her sayfada veya ilk sayfada şık MEB formatı)
  static pw.Widget _tabloUstBasligi({
    required pw.Context context,
    required String okulAdi,
    required String ders,
    required String sinif,
    required String ogretmenAdi,
    required String brans,
    required String yil,
    required String saat,
  }) {
    // Yalnızca 1. sayfada tam başlık, sonraki sayfalarda kompakt şerit
    if (context.pageNumber == 1) {
      return pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.center,
        children: [
          pw.Text(
            'T.C.',
            style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold),
          ),
          pw.Text(
            'MİLLÎ EĞİTİM BAKANLIĞI',
            style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 1),
          pw.Text(
            okulAdi,
            style: pw.TextStyle(fontSize: 9.5, fontWeight: pw.FontWeight.bold),
            textAlign: pw.TextAlign.center,
          ),
          pw.SizedBox(height: 3),
          pw.Container(
            padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: pw.BoxDecoration(
              color: PdfColors.grey100,
              borderRadius: const pw.BorderRadius.all(pw.Radius.circular(4)),
              border: pw.Border.all(color: PdfColors.grey400, width: 0.5),
            ),
            child: pw.Column(
              children: [
                pw.Text(
                  '$yil EĞİTİM-ÖĞRETİM YILI ${trUpper(ders)} DERSİ $sinif ÜNİTELENDİRİLMİŞ YILLIK DERS PLANI',
                  style: pw.TextStyle(
                    fontSize: 9.5,
                    fontWeight: pw.FontWeight.bold,
                    color: PdfColors.blueGrey900,
                  ),
                  textAlign: pw.TextAlign.center,
                ),
                // Yöntem, araç-gereç ve ölçme sütunlarının bir bölümü
                // şablondur; belge zümre onayından geçmeden resmî değildir.
                pw.Text(
                  'TASLAK — Zümre öğretmenler kurulunca gözden geçirilmesi gerekir.',
                  style: pw.TextStyle(
                    fontSize: 7,
                    fontWeight: pw.FontWeight.bold,
                    color: PdfColors.red700,
                  ),
                  textAlign: pw.TextAlign.center,
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 4),
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text(
                'Ders: $ders   •   Sınıf / Düzey: $sinif   •   Haftalık Ders Saati: $saat Saat',
                style: const pw.TextStyle(fontSize: 8),
              ),
              pw.Text(
                'Öğretmen: $ogretmenAdi ($brans)',
                style: const pw.TextStyle(fontSize: 8),
              ),
            ],
          ),
          pw.SizedBox(height: 6),
        ],
      );
    } else {
      return pw.Container(
        padding: const pw.EdgeInsets.only(bottom: 5),
        margin: const pw.EdgeInsets.only(bottom: 6),
        decoration: const pw.BoxDecoration(
          border: pw.Border(bottom: pw.BorderSide(color: PdfColors.grey400, width: 0.5)),
        ),
        child: pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text(
              '$okulAdi — $yil ${trUpper(ders)} ($sinif) Ünitelendirilmiş Yıllık Planı',
              style: pw.TextStyle(fontSize: 7.5, fontWeight: pw.FontWeight.bold, color: PdfColors.grey800),
            ),
            pw.Text(
              'Öğretmen: $ogretmenAdi',
              style: const pw.TextStyle(fontSize: 7.5, color: PdfColors.grey700),
            ),
          ],
        ),
      );
    }
  }

  /// 36 Haftalık MEB Resmî Tablosu
  static pw.Widget _yillikPlanTablosu(
    List<Map<String, dynamic>> haftalar,
    String varsayilanSaat,
  ) {
    return pw.Table(
      border: pw.TableBorder.all(color: PdfColors.grey400, width: 0.5),
      columnWidths: const {
        0: pw.FlexColumnWidth(0.95), // Ay / Hafta / Tarih
        1: pw.FlexColumnWidth(0.35), // Saat
        2: pw.FlexColumnWidth(1.25), // Tema / Öğrenme Alanı
        3: pw.FlexColumnWidth(2.30), // Öğrenme Çıktıları (Kazanımlar)
        4: pw.FlexColumnWidth(2.10), // Süreç Bileşenleri / Konular
        5: pw.FlexColumnWidth(0.95), // Yöntem ve Teknikler
        6: pw.FlexColumnWidth(0.90), // Araç ve Gereçler
        7: pw.FlexColumnWidth(1.05), // Ölçme ve Değerlendirme
        8: pw.FlexColumnWidth(1.15), // Açıklamalar / Gün ve Haftalar
      },
      children: [
        // Tablo Başlık Satırı
        pw.TableRow(
          decoration: const pw.BoxDecoration(color: PdfColors.grey200),
          repeat: true,
          children: [
            _tabloBaslikHucresi('AY / HAFTA\nTARİH'),
            _tabloBaslikHucresi('SAAT'),
            _tabloBaslikHucresi('TEMA / ALAN\nÜNİTE'),
            _tabloBaslikHucresi('ÖĞRENME ÇIKTILARI (KAZANIMLAR)'),
            _tabloBaslikHucresi('KONULAR VE ÖĞRENME SÜREÇLERİ'),
            _tabloBaslikHucresi('YÖNTEM VE\nTEKNİKLER'),
            _tabloBaslikHucresi('EĞİTİM TEK. VE\nMATERYALLER'),
            _tabloBaslikHucresi('ÖLÇME VE\nDEĞERLENDİRME'),
            _tabloBaslikHucresi('AÇIKLAMALAR VE\nBELİRLİ GÜN/HAFTA'),
          ],
        ),

        // Haftalık Plan Satırları
        for (int i = 0; i < haftalar.length; i++)
          // Hafta numarası PLANDAN okunur, sıra indeksinden değil
          // (bkz. PlanWeekBuilder.dersHaftaNo).
          ..._haftaTabloSatirlari(
            haftalar[i],
            int.tryParse(RegExp(r'\d+').firstMatch(
                        (haftalar[i]['meta'] as Map?)?['hafta']?.toString() ?? '')
                    ?.group(0) ??
                '') ??
                i + 1,
            varsayilanSaat,
          ),
      ],
    );
  }

  static pw.Widget _tabloBaslikHucresi(String text) {
    return pw.Container(
      alignment: pw.Alignment.center,
      padding: const pw.EdgeInsets.symmetric(horizontal: 3, vertical: 4),
      child: pw.Text(
        text,
        style: pw.TextStyle(
          fontSize: 6.8,
          fontWeight: pw.FontWeight.bold,
          color: PdfColors.blueGrey900,
        ),
        textAlign: pw.TextAlign.center,
      ),
    );
  }

  /// Bir haftanın tablo satırları: ilk satır haftanın bütün sütunlarını,
  /// devam satırları kalan kazanım ve süreç bileşenlerini taşır.
  ///
  /// Tablo satırı sayfalar arasında BÖLÜNEMEZ; bir hafta tek satıra
  /// basılınca Türkçe'de (haftada 40-50 kazanım, MEB tema kazanımlarının
  /// tamamını yazar) satır sayfadan uzun oluyor, PDF üretilemiyordu
  /// (TooManyPagesException; Çoklu Yabancı Dil İngilizce 5-8, Almanca 8).
  /// Önce ilk 8 madde basılıp "… ve N kazanım daha" yazılıyordu: resmî
  /// yıllık planda kazanım EKSİK kalıyordu. Artık hiçbir kazanım kesilmez.
  static List<pw.TableRow> _haftaTabloSatirlari(
    Map<String, dynamic> plan,
    int haftaNo,
    String varsayilanSaat,
  ) {
    final kazanimlarVeSurec = plan['kazanimlar_ve_surec'] as Map<String, dynamic>? ?? {};
    List<String> liste(String alan) => (kazanimlarVeSurec[alan] as List<dynamic>?)
            ?.map((e) => e.toString().trim())
            .where((s) => s.isNotEmpty)
            .toList() ??
        [];
    final ciktiParcalari = _parcala(liste('ogrenme_ciktilari'));
    final surecParcalari = _parcala(liste('surec_bilesenleri'));
    final satirSayisi = [1, ciktiParcalari.length, surecParcalari.length].reduce((a, b) => a > b ? a : b);
    final zemin = pw.BoxDecoration(
      color: haftaNo.isEven ? const PdfColor(0.98, 0.98, 0.99) : PdfColors.white,
    );
    return [
      _haftaTabloSatiri(plan, haftaNo, varsayilanSaat,
          ciktilar: ciktiParcalari.isEmpty ? const [] : ciktiParcalari.first,
          surecler: surecParcalari.isEmpty ? const [] : surecParcalari.first),
      for (var i = 1; i < satirSayisi; i++)
        pw.TableRow(
          decoration: zemin,
          children: [
            _devamHucresi('$haftaNo. Hafta\n(devam)'),
            pw.SizedBox(),
            pw.SizedBox(),
            _devamHucresi(i < ciktiParcalari.length ? _hucreListesi(ciktiParcalari[i]) : '', fontSize: 6.2),
            _devamHucresi(i < surecParcalari.length ? _hucreListesi(surecParcalari[i]) : '', fontSize: 6.0),
            pw.SizedBox(),
            pw.SizedBox(),
            pw.SizedBox(),
            pw.SizedBox(),
          ],
        ),
    ];
  }

  static pw.Widget _devamHucresi(String metin, {double fontSize = 6.2}) => pw.Container(
        padding: const pw.EdgeInsets.symmetric(horizontal: 3, vertical: 3),
        child: pw.Text(metin, style: pw.TextStyle(fontSize: fontSize)),
      );

  static pw.TableRow _haftaTabloSatiri(
    Map<String, dynamic> plan,
    int haftaNo,
    String varsayilanSaat, {
    required List<String> ciktilar,
    required List<String> surecler,
  }) {
    final meta = plan['meta'] as Map<String, dynamic>? ?? {};
    final ozelAlanlar = plan['ozel_alanlar'] as Map<String, dynamic>? ?? {};

    final temaUnite = meta['tema_unite']?.toString() ?? '';
    final durum = meta['durum']?.toString() ?? 'ders';
    final tarihAraligi = meta['tarih_araligi']?.toString() ?? '';
    final dersSaati = meta['ders_saati']?.toString() ?? varsayilanSaat;

    // Ay Tespiti
    final ayAdi = _tarihtenAyCikar(tarihAraligi, haftaNo);

    // Kazanımlar (bu satıra düşen parça; bkz. _haftaTabloSatirlari).
    // Kaynakta yoksa uydurulmaz ("Haftalık program kazanımları işlenir."
    // her boş haftaya basılıyordu).
    final ciktilarMetni = ciktilar.isNotEmpty
        ? _hucreListesi(ciktilar)
        : (durum == 'otp' ? 'Okul Temelli Planlama (MEB yıllık planı)' : '');

    // Konular / Süreç Bileşenleri
    final surecMetni = surecler.isNotEmpty ? _hucreListesi(surecler) : '';

    // Yöntem-teknik ve araç-gereç MEB planında yok: öğretmen doldurur
    // (Yönerge m.12/1-ç). Önce her haftaya aynı sabit liste basılıyordu.
    const yontemler = '';
    const aracGerec = '';

    // Ölçme ve değerlendirme: MEB yıllık planının kendi sütunu. Yıllık
    // tablo dar; MEB metni (TDE'de paragraflar) satırı sayfadan uzun
    // yapıyor ve tablo satırı bölünemediği için PDF üretilemiyordu
    // (TooManyPagesException). Kısaltılır, kısaltıldığı yazılır; tamamı
    // günlük plandadır.
    final olcme = _kisalt(ozelAlanlar['olcme_degerlendirme']?.toString().trim() ?? '');

    // Açıklamalar / Belirli Gün ve Haftalar / Maarif Değer ve Becerileri
    final belirliGun = ozelAlanlar['belirli_gun_ve_haftalar']?.toString().trim() ?? '';
    final degerler = ozelAlanlar['degerler']?.toString().trim() ?? '';
    final StringBuffer aciklamaBuf = StringBuffer();
    // Emoji KULLANILMAZ: PDF yazı tipinde 📅 ve ⭐ karşılığı yok.
    // Üretim sırasında "Unable to find a font to draw" uyarısı çıkıyor
    // ve karakter teftişe giden evrakta boş kare olarak basılıyordu.
    // Aynı tuzak pano tarafında da yaşanmıştı (bkz. pano_layout_builder).
    if (belirliGun.isNotEmpty) {
      aciklamaBuf.writeln('Belirli Gün/Hafta: $belirliGun');
    }
    if (degerler.isNotEmpty) {
      aciklamaBuf.write('Değerler: $degerler');
    }
    if (meta['otp_notu'] == true) {
      aciklamaBuf.writeln();
      aciklamaBuf.write('Haftanın bir bölümü okul temelli planlamaya ayrılmıştır.');
    }
    final aciklamaMetni = aciklamaBuf.toString().trim();

    final isTatil = trFold(temaUnite).contains('tatil') || trFold(ciktilarMetni).contains('tatil');

    return pw.TableRow(
      decoration: pw.BoxDecoration(
        color: isTatil ? PdfColors.grey100 : (haftaNo.isEven ? const PdfColor(0.98, 0.98, 0.99) : PdfColors.white),
      ),
      children: [
        // 1. Ay / Hafta / Tarih
        pw.Container(
          padding: const pw.EdgeInsets.symmetric(horizontal: 2, vertical: 3),
          alignment: pw.Alignment.center,
          child: pw.Column(
            mainAxisAlignment: pw.MainAxisAlignment.center,
            crossAxisAlignment: pw.CrossAxisAlignment.center,
            children: [
              pw.Text(
                ayAdi,
                style: pw.TextStyle(fontSize: 6.8, fontWeight: pw.FontWeight.bold, color: PdfColors.blueGrey800),
                textAlign: pw.TextAlign.center,
              ),
              pw.Text(
                '$haftaNo. Hafta',
                style: pw.TextStyle(fontSize: 6.2, fontWeight: pw.FontWeight.bold),
                textAlign: pw.TextAlign.center,
              ),
              if (tarihAraligi.isNotEmpty)
                pw.Text(
                  tarihAraligi,
                  style: const pw.TextStyle(fontSize: 5.2, color: PdfColors.grey700),
                  textAlign: pw.TextAlign.center,
                ),
            ],
          ),
        ),

        // 2. Saat
        pw.Container(
          padding: const pw.EdgeInsets.symmetric(horizontal: 1, vertical: 3),
          alignment: pw.Alignment.center,
          child: pw.Text(
            dersSaati,
            style: pw.TextStyle(fontSize: 7, fontWeight: pw.FontWeight.bold),
            textAlign: pw.TextAlign.center,
          ),
        ),

        // 3. Tema / Alan / Ünite
        pw.Container(
          padding: const pw.EdgeInsets.symmetric(horizontal: 3, vertical: 3),
          child: pw.Text(
            temaUnite,
            style: pw.TextStyle(fontSize: 6.5, fontWeight: pw.FontWeight.bold),
          ),
        ),

        // 4. Öğrenme Çıktıları
        pw.Container(
          padding: const pw.EdgeInsets.symmetric(horizontal: 3, vertical: 3),
          child: pw.Text(
            ciktilarMetni,
            style: const pw.TextStyle(fontSize: 6.2),
          ),
        ),

        // 5. Konular ve Öğrenme Süreçleri
        pw.Container(
          padding: const pw.EdgeInsets.symmetric(horizontal: 3, vertical: 3),
          child: pw.Text(
            surecMetni,
            style: const pw.TextStyle(fontSize: 6.0),
          ),
        ),

        // 6. Yöntem ve Teknikler
        pw.Container(
          padding: const pw.EdgeInsets.symmetric(horizontal: 2, vertical: 3),
          child: pw.Text(
            yontemler,
            style: const pw.TextStyle(fontSize: 5.8, color: PdfColors.blueGrey900),
          ),
        ),

        // 7. Araç ve Gereçler
        pw.Container(
          padding: const pw.EdgeInsets.symmetric(horizontal: 2, vertical: 3),
          child: pw.Text(
            aracGerec,
            style: const pw.TextStyle(fontSize: 5.8, color: PdfColors.blueGrey900),
          ),
        ),

        // 8. Ölçme ve Değerlendirme
        pw.Container(
          padding: const pw.EdgeInsets.symmetric(horizontal: 2, vertical: 3),
          child: pw.Text(
            olcme,
            style: const pw.TextStyle(fontSize: 5.8, color: PdfColors.blueGrey900),
          ),
        ),

        // 9. Açıklamalar
        pw.Container(
          padding: const pw.EdgeInsets.symmetric(horizontal: 2, vertical: 3),
          child: pw.Text(
            aciklamaMetni,
            style: const pw.TextStyle(fontSize: 5.6, color: PdfColors.blueGrey800),
          ),
        ),
      ],
    );
  }

  /// Maddeleri, her parçası BİR tablo satırına (ve sayfaya) sığacak
  /// gruplara böler; hiçbir madde atılmaz. Bütçe karakter cinsindendir
  /// (yatay A4, 6.2 punto, kazanım sütunu ≈ 50 karakter/satır: 1000
  /// karakter sayfanın üçte birinden kısadır). Bütçeden uzun TEK madde
  /// kelime sınırından bölünür, devamı "(devam) " önekiyle (madde imi
  /// olmadan) sonraki parçada sürer.
  ///
  /// Test erişimi: davranış PDF baytları üzerinden değil, doğrudan
  /// doğrulanabilsin. (`@visibleForTesting` kullanılmıyor: `meta` bu
  /// projede doğrudan bağımlılık değil.)
  static List<List<String>> parcalaForTest(List<String> maddeler, {int butce = 1000}) =>
      _parcala(maddeler, butce: butce);

  static List<List<String>> _parcala(List<String> maddeler, {int butce = 1000}) {
    final parcalar = <List<String>>[];
    var simdiki = <String>[];
    var uzunluk = 0;
    void ekle(String m) {
      if (simdiki.isNotEmpty && uzunluk + m.length + 2 > butce) {
        parcalar.add(simdiki);
        simdiki = [];
        uzunluk = 0;
      }
      simdiki.add(m);
      uzunluk += m.length + 2;
    }

    for (final m in maddeler) {
      var kalan = m;
      while (kalan.length > butce) {
        // "(devam) " önekinin kendi boşluğunda kesmek ilerlemez (sonsuz
        // döngü); kesim noktası bütçenin en az yarısı kadar ileride olmalı.
        final kes = kalan.lastIndexOf(' ', butce);
        final i = kes > butce ~/ 2 ? kes : butce;
        ekle(kalan.substring(0, i));
        kalan = '(devam) ${kalan.substring(i).trim()}';
      }
      ekle(kalan);
    }
    if (simdiki.isNotEmpty) parcalar.add(simdiki);
    return parcalar;
  }

  static String _kisalt(String metin, {int sinir = 260}) {
    if (metin.length <= sinir) return metin;
    final kes = metin.lastIndexOf(' ', sinir);
    return '${metin.substring(0, kes > 0 ? kes : sinir)} … (tamamı günlük planda)';
  }

  static String _hucreListesi(List<String> maddeler) =>
      maddeler.map((m) => m.startsWith('(devam) ') ? m : '• $m').join('\n');

  /// Belge Altı Resmî Onay ve İmza Bloğu
  static pw.Widget _onayVeImzaBlogu({
    required String ogretmenAdi,
    required String brans,
    required String mudurAdi,
    required String yil,
  }) {
    return pw.Container(
      padding: const pw.EdgeInsets.only(top: 8),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          // Zümre / Ders Öğretmeni
          pw.Container(
            width: 200,
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.center,
              children: [
                pw.Text(
                  ogretmenAdi,
                  style: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold),
                ),
                pw.Text(
                  '$brans Öğretmeni',
                  style: const pw.TextStyle(fontSize: 7.5),
                ),
                pw.SizedBox(height: 18),
                pw.Text('İmza', style: const pw.TextStyle(fontSize: 7, color: PdfColors.grey600)),
              ],
            ),
          ),

          // Zümre Başkanı
          pw.Container(
            width: 200,
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.center,
              children: [
                pw.Text(
                  'Zümre Başkanı',
                  style: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold),
                ),
                pw.Text(
                  '$brans Zümresi',
                  style: const pw.TextStyle(fontSize: 7.5),
                ),
                pw.SizedBox(height: 18),
                pw.Text('İmza', style: const pw.TextStyle(fontSize: 7, color: PdfColors.grey600)),
              ],
            ),
          ),

          // Okul Müdürü Onay Bloğu
          pw.Container(
            width: 220,
            padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            decoration: pw.BoxDecoration(
              border: pw.Border.all(color: PdfColors.grey500, width: 0.5),
              borderRadius: const pw.BorderRadius.all(pw.Radius.circular(4)),
            ),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.center,
              children: [
                pw.Text(
                  'UYGUNDUR',
                  style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold),
                ),
                pw.SizedBox(height: 1),
                pw.Text(
                  '... / 09 / ${yil.split('-').first}',
                  style: const pw.TextStyle(fontSize: 7.5),
                ),
                pw.SizedBox(height: 4),
                pw.Text(
                  mudurAdi,
                  style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold),
                ),
                pw.Text(
                  'Okul Müdürü',
                  style: const pw.TextStyle(fontSize: 7.5),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Sayfa Numarası Altlığı
  static pw.Widget _sayfaAltBilgisi(pw.Context context) {
    return pw.Container(
      alignment: pw.Alignment.centerRight,
      padding: const pw.EdgeInsets.only(top: 4),
      child: pw.Text(
        'Sayfa ${context.pageNumber} / ${context.pagesCount}  •  SınıfCepte Resmî Evrak Modülü',
        style: const pw.TextStyle(fontSize: 6.5, color: PdfColors.grey600),
      ),
    );
  }

  static String _tarihtenAyCikar(String tarihAraligi, int haftaNo) {
    final t = trFold(tarihAraligi);
    if (t.contains('eylul')) return 'EYLÜL';
    if (t.contains('ekim')) return 'EKİM';
    if (t.contains('kasim')) return 'KASIM';
    if (t.contains('aralik')) return 'ARALIK';
    if (t.contains('ocak')) return 'OCAK';
    if (t.contains('subat')) return 'ŞUBAT';
    if (t.contains('mart')) return 'MART';
    if (t.contains('nisan')) return 'NİSAN';
    if (t.contains('mayis')) return 'MAYIS';
    if (t.contains('haziran')) return 'HAZİRAN';

    // Hafta numarasına göre varsayılan takvim
    if (haftaNo <= 4) return 'EYLÜL';
    if (haftaNo <= 8) return 'EKİM';
    if (haftaNo <= 12) return 'KASIM';
    if (haftaNo <= 16) return 'ARALIK';
    if (haftaNo <= 19) return 'OCAK';
    if (haftaNo <= 23) return 'ŞUBAT';
    if (haftaNo <= 27) return 'MART';
    if (haftaNo <= 31) return 'NİSAN';
    if (haftaNo <= 35) return 'MAYIS';
    return 'HAZİRAN';
  }
}
