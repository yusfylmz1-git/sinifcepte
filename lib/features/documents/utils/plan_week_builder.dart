import 'package:flutter/foundation.dart';
import 'dart:convert';

import '../../outcomes/data/models/curriculum_outcome_model.dart';
import '../../../core/utils/name_formatter.dart';

/// Yıllık ve günlük plan ekranlarının ORTAK hafta üretimi.
///
/// ## Neden ayrı dosya
/// Bu mantık iki ekrana (yillik/gunluk) kopyalanmıştı: ~1400 satırın
/// her biri kendi `_donustur` kopyasını taşıyordu ve kopyalar zaten
/// birbirinden sapmıştı — günlük plan tarihi satırdaki `dateRangeStr`
/// alanından, yıllık plan ise yeniden numaralanmış hafta sırasından
/// hesaplıyordu. Aynı ders iki ekranda iki farklı tarih gösteriyordu.
/// Bir hatayı birinde düzeltip diğerinde unutmak kaçınılmazdı.
///
/// Üretim kuralları tek yerde toplandı; iki ekran da buradan okur.
class PlanWeekBuilder {
  PlanWeekBuilder._();

  /// Ders haftalarını süzer.
  ///
  /// ## Neden `teaching_week_number`
  /// Önceki süzgeç `is_holiday_week` yanında ünite/konu metninde
  /// "tatil" kelimesi arıyordu. Veri incelendiğinde bu metin aramasının
  /// 77 GERÇEK ders satırını sildiği görüldü:
  ///
  ///   - 10. sınıf Arapça "ÜNİTE 4: Tatile Hazırlanıyorum" → 7 hafta
  ///   - Beden Eğitimi, Almanca, seçmeliler → "Yarıyıl Tatili" başlıklı
  ///     ama `teaching_week_number` dolu, yani işlenen ders haftası
  ///
  /// Paket verisinde `teaching_week_number` ile `is_holiday_week`
  /// TAM ÖRTÜŞÜYOR: 1036 tatil satırının hepsinde alan null, 9065 ders
  /// satırının hepsinde dolu. Tek ölçüt bu alan; metin araması yok.
  static List<Map<String, dynamic>> dersHaftalari(
    List<Map<String, dynamic>> satirlar,
  ) {
    // Eski tohumlamada sutun bos olabilir.
    //
    // `teaching_week_number` tabloya ALTER TABLE ile sonradan eklendi;
    // ALTER ile eklenen sutun mevcut satirlarda NULL kalir. Paket surumu
    // artmadan guncelleme alan cihazda tum satirlarda bos olur ve tek
    // olcut bu sutun olursa HER SATIR elenir — ekran "plan bulunamadi"
    // der. Cihazda bire bir gozlendi.
    //
    // Paket surumu 6'ya cikarilarak sutun dolduruluyor, ama yine de
    // hicbir satirda deger yoksa eski olcute (`is_holiday_week`)
    // duselim: bos ekran gostermektense tatil haftasi biraz sapsin.
    final sutunDolu = satirlar.any((s) => s['teaching_week_number'] != null);

    final dersler = sutunDolu
        ? satirlar.where((s) => s['teaching_week_number'] != null).toList()
        : satirlar
            .where((s) => (s['is_holiday_week'] as int? ?? 0) != 1)
            .toList();

    if (!sutunDolu) {
      // Sutun yoksa kaynak sira korunur; hafta no `week_number`den okunur.
      dersler.sort((a, b) {
        final ha = (a['week_number'] as num?)?.toInt() ?? 0;
        final hb = (b['week_number'] as num?)?.toInt() ?? 0;
        return ha.compareTo(hb);
      });
      return dersler;
    }

    // Aynı ders haftasına birden çok kazanım satırı düşebilir; plan
    // haftası tekil olmalı. Sıralama ders haftasına göre yapılır.
    dersler.sort((a, b) {
      final ha = (a['teaching_week_number'] as num).toInt();
      final hb = (b['teaching_week_number'] as num).toInt();
      if (ha != hb) return ha.compareTo(hb);
      final ia = (a['id'] as num?)?.toInt() ?? 0;
      final ib = (b['id'] as num?)?.toInt() ?? 0;
      return ia.compareTo(ib);
    });

    return dersler;
  }

  /// Satırın kendi ders haftası numarası.
  ///
  /// Sıra indeksi (`i + 1`) KULLANILMAZ. Tatil haftaları atıldıktan
  /// sonra yeniden numaralamak, takvim haftasıyla ders haftasını
  /// birbirine karıştırıyordu: 10. ders haftası, takvimdeki 10. haftanın
  /// (ara tatil) tarihini alıyordu. İlk tatilden sonra PDF'teki her
  /// tarih bir hafta kayıyordu.
  /// Sutun bos olan eski tohumlamada `week_number`e duser.
  static int dersHaftaNo(Map<String, dynamic> satir) =>
      (satir['teaching_week_number'] as num?)?.toInt() ??
      (satir['week_number'] as num?)?.toInt() ??
      1;

  /// Satırın takvim haftası — tarih aralığı bundan hesaplanır.
  static int takvimHaftaNo(Map<String, dynamic> satir) =>
      (satir['week_number'] as num?)?.toInt() ?? dersHaftaNo(satir);

  /// Haftanın tarih aralığı.
  ///
  /// Öncelik satırdaki hazır `date_range_str` alanındadır; MEB
  /// takvimiyle üretilmiş olduğu için en güvenilir kaynak odur.
  /// Yoksa TAKVİM haftasından hesaplanır (ders haftasından değil).
  static String tarihAraligi(
    Map<String, dynamic> satir,
    String Function(int) takvimdenHesapla,
  ) {
    final ham = (satir['date_range_str'] ?? '').toString().trim();
    final temiz = ham.replaceAll(RegExp(r'\s*\([^)]*\)'), '').trim();
    if (temiz.isNotEmpty) return temiz;
    return takvimdenHesapla(takvimHaftaNo(satir));
  }

  /// Dersin MEB haftalık ders saati.
  ///
  /// ## Neden elle harita
  /// Müfredat paketinde (10.101 kayıt, 39 alan) haftalık ders saati
  /// alanı HİÇ YOK. Kod `m['lesson_hours'] ?? '2'` yazdığı için her
  /// ders PDF'te "2 saat" görünüyordu: Türkçe 6, Matematik 5, Beden 5
  /// saatken. Teftişte ilk bakılan kolon budur.
  ///
  /// Kaynak: MEB Talim ve Terbiye Kurulu haftalık ders çizelgeleri.
  /// Bilinmeyen ders için null döner; çağıran taraf kolonu boş bırakıp
  /// öğretmenin doldurmasını ister — yanlış sayı basmaktan iyidir.
  static int? haftalikDersSaati(int sinif, String dersKodu) {
    // denetim: turkce-buyuk — MEB ders kodu, ASCII
    final kod = dersKodu.toUpperCase();

    // İlkokul (1-4)
    if (sinif >= 1 && sinif <= 4) {
      const ilkokul = <String, List<int>>{
        // kod: [1.sınıf, 2, 3, 4]
        'TURKCE': [10, 10, 8, 8],
        'MAT': [5, 5, 5, 5],
        'HAYAT': [4, 4, 3, 0],
        'FEN': [0, 0, 3, 3],
        'SOSYAL': [0, 0, 0, 3],
        'DIN': [0, 0, 0, 2],
        'INGILIZCE': [0, 2, 2, 2],
        'GORSEL': [1, 1, 1, 1],
        'MUZIK': [1, 1, 1, 1],
        'BEDEN_OYUN': [5, 5, 5, 2],
        'BEDEN': [5, 5, 5, 2],
        // 4. sınıfta zorunlu, 1-3'te uygulanmıyor.
        'INSAN_HAKLARI_YURTTASLIK': [0, 0, 0, 2],
        'TRAFIK': [0, 0, 0, 1],
        'SAGLIK': [0, 0, 0, 1],
        'TEMEL_DINI': [2, 2, 0, 0],
        'KURAN_ANLAM': [2, 2, 0, 0],
      };
      final satir = ilkokul[kod];
      if (satir == null) return null;
      final saat = satir[sinif - 1];
      return saat > 0 ? saat : null;
    }

    // Ortaokul (5-8)
    if (sinif >= 5 && sinif <= 8) {
      const ortaokul = <String, List<int>>{
        // kod: [5.sınıf, 6, 7, 8]
        'TURKCE': [6, 6, 5, 5],
        'MAT': [5, 5, 5, 5],
        'FEN': [4, 4, 4, 4],
        'SOSYAL': [3, 3, 3, 0],
        'INKILAP': [0, 0, 0, 2],
        'DIN': [2, 2, 2, 2],
        'INGILIZCE': [3, 4, 4, 4],
        'GORSEL': [1, 1, 1, 1],
        'MUZIK': [1, 1, 1, 1],
        'BEDEN': [2, 2, 2, 2],
        'BILISIM': [2, 2, 0, 0],
        'ARAPCA': [2, 2, 2, 2],
        'ALMANCA': [2, 2, 2, 2],
        'ALMANCA_CYDEM': [2, 2, 2, 2],
        // Kaynak: MEB ÇYDEM İngilizce 2026-27 çerçeve yıllık planı, her
        // haftanın ders saati (ÇYDEM 5: 14, 6: 8, 7: 7, 8: 5). Önce genel
        // seçmeli yabancı dil gibi 2 yazılıydı.
        'INGILIZCE_CYDEM': [14, 8, 7, 5],
        'KURAN': [2, 2, 2, 2],
        'PEYGAMBER': [2, 2, 2, 2],
        'TEMEL_DINI': [2, 2, 2, 2],
        'BILIM_UYG': [2, 2, 2, 2],
        'MAT_BILIM_UYG': [2, 2, 2, 2],
        'MASAL_VE_DESTANLARIMIZ': [2, 2, 0, 0],
        'GORGU_KURALLARI_VE_NEZAK': [2, 2, 2, 2],
        'RITIM_EGITIMI_VE_HALK_OY': [2, 2, 2, 2],
        'YAZARLIK_VE_YAZMA_BECERI': [0, 2, 2, 2],
        'TEKNO_TASARIM': [0, 0, 2, 2],
        'INSAN_HAKLARI_YURTTASLIK': [0, 0, 0, 0],
      };
      final satir = ortaokul[kod];
      if (satir == null) return null;
      final saat = satir[sinif - 5];
      return saat > 0 ? saat : null;
    }

    // Lise (9-12)
    if (sinif >= 9 && sinif <= 12) {
      const lise = <String, List<int>>{
        // kod: [9.sınıf, 10, 11, 12]
        'EDEBIYAT': [5, 5, 5, 5],
        'TURKCE': [5, 5, 5, 5],
        'MAT': [6, 6, 6, 6],
        'FIZIK': [2, 2, 4, 4],
        'KIMYA': [2, 2, 4, 4],
        'BIYOLOJI': [2, 2, 4, 4],
        'TARIH': [2, 2, 2, 0],
        'INKILAP': [0, 0, 0, 2],
        'COGRAFYA': [2, 2, 2, 2],
        'DIN': [2, 2, 2, 2],
        'INGILIZCE': [4, 4, 4, 4],
        'FELSEFE': [0, 2, 2, 0],
        'SAGLIK': [2, 0, 0, 0],
        'GORSEL': [2, 2, 2, 2],
        'MUZIK': [2, 2, 2, 2],
        'BEDEN': [2, 2, 2, 2],
        'BEDEN_TEMEL': [2, 2, 2, 2],
        'ATLETIK_PERF': [2, 2, 2, 2],
        'ARAPCA': [2, 2, 2, 2],
        'ALMANCA': [2, 2, 2, 2],
        'MATEMATIK': [6, 6, 6, 6],
        'PSIKOLOJI': [0, 0, 2, 0],
        'SOSYOLOJI': [0, 0, 2, 0],
        'MANTIK': [0, 0, 2, 0],
        'SOSYAL_BILIM': [0, 0, 2, 2],
        // İmam Hatip meslek dersleri
        'KURAN': [4, 4, 4, 4],
        'PEYGAMBER': [2, 2, 2, 2],
        'TEMEL_DINI': [2, 2, 2, 2],
        'FIKIH': [0, 2, 2, 2],
        'HADIS': [0, 2, 2, 2],
        'SIYER': [0, 2, 2, 2],
        'AKAID': [0, 0, 2, 2],
        'TEFSIR': [0, 0, 2, 2],
        'KELAM': [0, 0, 0, 2],
        'HITABET': [0, 0, 2, 2],
        'ISLAM_KULTUR': [0, 0, 0, 2],
      };
      final satir = lise[kod];
      if (satir == null) return null;
      final saat = satir[sinif - 9];
      return saat > 0 ? saat : null;
    }

    return null;
  }

  /// PDF'te ders saati kolonuna yazılacak metin.
  ///
  /// Öncelik MEB yıllık planının o haftaya yazdığı saattir ("3+(2)*":
  /// 3 saat ders, 2 saat okul temelli planlama). Yoksa haftalık ders
  /// çizelgesi; o da yoksa sayı UYDURULMAZ, öğretmenin doldurması için
  /// çizgi basılır.
  static String dersSaatiMetni(int sinif, String dersKodu, {String? planSaati}) {
    final plan = planSaati?.trim() ?? '';
    if (plan.isNotEmpty) return plan;
    final saat = haftalikDersSaati(sinif, dersKodu);
    return saat?.toString() ?? '—';
  }

  /// Plan üretilebilir mi?
  ///
  /// Veri yokken 36 haftalık UYDURMA plan üretiliyordu (`_varsayilanHaftaPlani`),
  /// hem de sessizce: öğretmen boş bir dersin planını "hazır" sanıp
  /// teftişe götürebiliyordu. Artık üretilmiyor; ekran nedenini yazıyor.
  static bool planUretilebilir(List<Map<String, dynamic>> dersHaftalari) =>
      dersHaftalari.isNotEmpty;

  /// Pasif kartta gösterilecek gerekçe.
  static String planYokGerekcesi(String dersAdi, int sinif) =>
      '$dersAdi ($sinif. sınıf) dersinin haftalık plan verisi bu müfredat '
      'paketinde bulunmuyor. Plan üretilebilmesi için kazanım verisinin '
      'pakete eklenmesi gerekir.';

  /// Satırın `plan_meta` sütunu (MEB yıllık planının hafta sütunları).
  static Map<String, dynamic> planMeta(Map<String, dynamic> satir) {
    final ham = satir['plan_meta'];
    if (ham is Map) return Map<String, dynamic>.from(ham);
    if (ham is String && ham.trim().isNotEmpty) {
      try {
        final v = jsonDecode(ham);
        if (v is Map) return Map<String, dynamic>.from(v);
      } catch (e) {
        debugPrint('plan_meta okunamadı: $e');
      }
    }
    return const {};
  }

  static String _metin(Object? v) => (v ?? '').toString().trim();

  /// Bir ders haftasının plan haritasını kurar.
  ///
  /// ## 7 Kasım 2026: kaynakta olmayan satır basılmaz
  /// Önceki sürüm boş kalan her alanı sabit cümleyle dolduruyordu: SDB,
  /// okuryazarlık ve değer listeleri, "Kavramsal Çözümleme ve Bilgi
  /// Toplama", disiplinler arası ilişki cümlesi, dikkat çekme sorusu
  /// ("Bilişim teknolojileri deyince aklınıza neler geliyor?"), güdüleme,
  /// beş genel etkinlik adımı, farklılaştırma paragrafları, boş haftaya
  /// "… Hafta Öğrenme Çıktısı". Hiçbirinin MEB kaynağı yoktu ve planı
  /// imzalayan öğretmen bunu bilmiyordu.
  ///
  /// Artık iki bölüm var (Ders Planı Yönergesi m.6/2, 7/2, 12/1-ç):
  ///   - MEB bölümü: kazanım, süreç bileşeni, açıklama, ders saati,
  ///     programlar arası bileşenler, ölçme-değerlendirme, farklılaştırma,
  ///     belirli gün — yalnızca MEB yıllık planından / öğretim programından.
  ///   - Öğretmen bölümü: öğrenme-öğretme uygulamaları, araç-gereç,
  ///     sınıfa özel uyarlama, yansıtma — boş; öğretmen doldurur.
  /// Kaynağı olmayan MEB alanı BOŞ döner; PDF onu boş satır olarak basar.
  ///
  /// [ayrintili] günlük plan içindir; yıllık PDF `ogretim_sureci`ni okumaz.
  static Map<String, dynamic> haftaPlani({
    required Map<String, dynamic> satir,
    required int haftaNo,
    required int sinif,
    required String dersKodu,
    required String Function(int) takvimdenTarih,
    String? dersAdi,
    bool ayrintili = false,
  }) {
    final ad = dersAdi ?? _metin(satir['subject_name']);
    final unite = _metin(satir['unit_title']);
    final konuHam = _metin(satir['topic_title']);
    final konu = konuHam.toLowerTr() == unite.toLowerTr() ? '' : konuHam;
    final aciklamaHam = _metin(satir['outcome_description']);
    final parcalar =
        OutcomePart.listFromDbText(satir['outcome_parts'] as String?);
    final meta = planMeta(satir);

    final otpHaftasi = (satir['is_otp_week'] as int? ?? 0) == 1;
    final otpNotu = meta['hasOtpNote'] == true;
    final bosHafta = !otpHaftasi &&
        (meta['isPlaceholder'] == true ||
            (parcalar.isEmpty &&
                aciklamaHam.isEmpty &&
                _metin(satir['outcome_code']).isEmpty));

    // Kazanım blokları: MEB'in yazdığı yapı aynen.
    final bloklar = <Map<String, dynamic>>[];
    final ciktilar = <String>[];
    final surec = <String>[];
    for (final p in parcalar) {
      final kod = p.code?.trim() ?? '';
      final metin = p.text.trim();
      bloklar.add({
        'grup': p.groupTitle ?? '',
        'kod': kod,
        'resmi_ad': p.programTitle ?? '',
        'beceri': p.skill ?? '',
        'metin': metin,
        'adimlar': p.steps,
        'aciklama': p.explanation ?? '',
        'kaynak_notu': p.programRef != null
            ? 'Öğretim programından (${p.programRef})'
            : (p.explanationRef != null
                ? 'Açıklama öğretim programından (${p.explanationRef})'
                : ''),
      });
      if (metin.isNotEmpty || kod.isNotEmpty) {
        ciktilar.add(kod.isNotEmpty && !metin.startsWith(kod)
            ? '$kod. $metin'.trim()
            : metin);
      }
      for (final adim in p.steps) {
        final t = adim.trim();
        if (t.isNotEmpty && !surec.contains(t)) surec.add(t);
      }
    }
    // Yapılandırılmamış eski seçmeli kaydı: açıklama tek kazanım metnidir;
    // metin yoksa yalnız MEB kodu basılır (kod da kaynaktır).
    final kodHam = _metin(satir['outcome_code']);
    if (parcalar.isEmpty && !otpHaftasi &&
        (aciklamaHam.isNotEmpty || (kodHam.isNotEmpty && kodHam != 'TATIL'))) {
      ciktilar.add(aciklamaHam.isNotEmpty ? aciklamaHam : '$kodHam.');
      bloklar.add({
        'grup': '',
        'kod': kodHam,
        'resmi_ad': '',
        'beceri': '',
        'metin': aciklamaHam,
        'adimlar': const <String>[],
        'aciklama': '',
        'kaynak_notu': '',
      });
    }

    // Programlar arası bileşenler: MEB planının kendi sütunları.
    final sdb = <String>[], ob = <String>[], diger = <String>[];
    for (final t in _metin(satir['maarif_skills'])
        .split(RegExp(r',\s*|\s+(?=(?:SDB|OB|AB|KB|FBAB)\d)'))) {
      final token = t.trim();
      if (token.isEmpty) continue;
      if (token.startsWith('SDB')) {
        sdb.add(token);
      } else if (token.startsWith('OB')) {
        ob.add(token);
      } else {
        diger.add(token);
      }
    }

    final kaynakSayfa = _metin(meta['sourceSheet']);
    final portal = _metin(satir['source_portal']);
    // Seçmelilerin yıllık planı yok; plan öğretim programından kurulur
    // (secmeli_programdan.py, sourceSheet "öğretim programı").
    final kaynak = _metin(meta['sourceFile']).isEmpty
        ? ''
        : kaynakSayfa == 'öğretim programı'
            ? 'MEB öğretim programı'
            : 'MEB ${portal == 'dogm' ? 'DÖGM' : 'TTKB'} taslak çerçeve yıllık planı'
                '${kaynakSayfa.isNotEmpty ? ' ($kaynakSayfa)' : ''}';

    final plan = <String, dynamic>{
      'meta': {
        'ders': ad,
        'sinif': '$sinif. Sınıf',
        'hafta': '$haftaNo. Hafta',
        'tarih_araligi': tarihAraligi(satir, takvimdenTarih),
        'ders_saati': dersSaatiMetni(sinif, dersKodu,
            planSaati: _metin(meta['lessonHours'])),
        'tema_unite': unite,
        'konu': konu,
        'durum': otpHaftasi ? 'otp' : (bosHafta ? 'bos' : 'ders'),
        'otp_notu': otpNotu,
        'kaynak': kaynak,
        'tahmini_dagilim': (satir['is_estimated_schedule'] as int? ?? 0) == 1,
        // Eski programlı ders (4, 8, 12): PDF başlığı "Maarif Modeli" demez.
        'maarif': _metin(satir['source_program']) != 'legacy',
      },
      'kazanimlar_ve_surec': {
        'ogrenme_ciktilari': ciktilar,
        'surec_bilesenleri': surec,
        'bloklar': bloklar,
      },
      'ozel_alanlar': {
        'belirli_gun_ve_haftalar': _metin(meta['specialDays']),
        'alan_becerileri': diger.join(', '),
        'kavramsal_beceriler': '',
        'sosyal_duygusal_ogrenme_becerileri': sdb.join(', '),
        'okuryazarlik_becerileri': ob.join(', '),
        'degerler': _metin(satir['maarif_values']),
        'disiplinler_arasi_iliskiler': '',
        'olcme_degerlendirme': _metin(meta['assessment']),
      },
    };

    // Öğretim programının öğrenme-öğretme uygulaması (resmî metin); yoksa
    // öğretmen bölümü boş kalır.
    final resmiEtkinlik = _metin(satir['official_activity']);
    final etkinlikler = resmiEtkinlik.isEmpty
        ? <String>[]
        : resmiEtkinlik
            .split(RegExp(r'(?<=[.!?])\s+'))
            .map((s) => s.trim())
            .where((s) => s.isNotEmpty)
            .toList();

    if (!ayrintili) {
      plan['ogretim_sureci'] = {'etkinlikler': etkinlikler};
      return plan;
    }

    plan['ogretim_sureci'] = {
      'dikkat_cekme': '',
      'guduleme': '',
      'derse_gecis': '',
      'etkinlikler': etkinlikler,
      'bireysel_etkinlikler': '',
      'grupla_etkinlikler': '',
      'ozet': '',
      'ogrenme_ogretme_uygulamalari': etkinlikler.join('\n'),
      'farklilastirma': {
        'genel_aciklama': _metin(satir['differentiation']),
        'zenginlestirme': '',
        'destekleme': '',
      },
    };
    return plan;
  }

  /// Kazanım metinlerini ve süreç bileşenlerini ayrıştırır. Kaynakta
  /// kazanım yoksa liste BOŞ döner ("… Hafta Öğrenme Çıktısı" uydurulmaz).
  static ({List<String> ciktilar, List<String> surec}) kazanimlar(
    Map<String, dynamic> satir,
    String dersAdi,
    int haftaNo,
  ) {
    final k = haftaPlani(
      satir: satir,
      haftaNo: haftaNo,
      sinif: (satir['grade_level'] as int?) ?? 0,
      dersKodu: _metin(satir['subject_code']),
      takvimdenTarih: (_) => '',
      dersAdi: dersAdi,
    )['kazanimlar_ve_surec'] as Map<String, dynamic>;
    return (
      ciktilar: List<String>.from(k['ogrenme_ciktilari'] as List),
      surec: List<String>.from(k['surec_bilesenleri'] as List),
    );
  }
}
