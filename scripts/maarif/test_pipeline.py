"""
SınıfCepte müfredat boru hattı testleri.

    python scripts/maarif/test_pipeline.py
"""

from __future__ import annotations

import datetime
import json
import os
import re
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import academic_calendar  # noqa: E402
from academic_calendar import (  # noqa: E402
    CalendarError,
    build_calendar,
    default_start_monday,
    format_range,
    parse_academic_year,
    total_weeks,
)
from build_curriculum import rebuild, strip_stale_dates, validate  # noqa: E402
from turkish_text import detect_category, detect_subject_code, fold  # noqa: E402


class TurkishTextTests(unittest.TestCase):
    def test_dotted_capital_i_is_folded(self):
        """Python'un lower() metodu 'İ' için birleşen nokta bırakır."""
        self.assertEqual(fold("İNGİLİZCE"), "ingilizce")
        self.assertEqual(fold("İNGILIZCE"), "ingilizce")
        self.assertEqual(fold("T.C. İNKILAP TARİHİ"), "t.c. inkilap tarihi")

    def test_english_and_history_do_not_collapse(self):
        """Asıl hata: her ikisi de 'GENEL' koduna düşüp kimlik çakışması yaratıyordu."""
        english = detect_subject_code("İNGİLİZCE")
        history = detect_subject_code("T.C. İNKILAP TARİHİ VE ATATÜRKÇÜLÜK")
        self.assertEqual(english, "INGILIZCE")
        self.assertEqual(history, "INKILAP")
        self.assertNotEqual(english, history)

    def test_distinct_courses_get_distinct_codes(self):
        """Aynı koda düşen iki ders "aynı kod tek ad" kuralıyla birleşir:
        İHVD 4 "vatandaşlık" ile SOSYAL'e düşüp Sosyal Bilgiler 4'e
        karışıyordu; Mesleki Arapça, Dinler Tarihi, Temel Matematik de
        Arapça / Tarih / Matematik adını alıyordu (7 Kasım 2026)."""
        ciftler = [("İnsan Hakları, Vatandaşlık ve Demokrasi", "Sosyal Bilgiler"),
                   ("Mesleki Arapça", "Arapça"), ("Dinler Tarihi", "Tarih"),
                   ("Temel Matematik Dersi", "Matematik")]
        for a, b in ciftler:
            self.assertNotEqual(detect_subject_code(a), detect_subject_code(b), f"{a} / {b}")

    def test_no_subject_falls_into_genel_bucket(self):
        names = [
            "TÜRKÇE", "MATEMATİK", "FEN BİLİMLERİ", "SOSYAL BİLGİLER",
            "HAYAT BİLGİSİ", "BİLİŞİM TEKNOLOJİLERİ VE YAZILIM",
            "BEDEN EĞİTİMİ VE SPOR", "GÖRSEL SANATLAR", "MÜZİK",
            "Türk Dili ve Edebiyatı", "Coğrafya", "Felsefe", "Biyoloji",
        ]
        for name in names:
            with self.subTest(name=name):
                self.assertNotEqual(detect_subject_code(name), "GENEL")

    def test_unknown_subject_gets_own_code(self):
        """Bilinmeyen dersler ortak kovaya değil kendi koduna gitmeli."""
        a = detect_subject_code("Zeka Oyunları Atölyesi")
        b = detect_subject_code("Drama ve Yaratıcılık")
        self.assertNotEqual(a, b)

    def test_philosophy_group_subjects_are_separate(self):
        """Sosyoloji, Mantık ve Psikoloji ayrı derslerdir; FELSEFE'ye toplanmaz."""
        codes = {
            detect_subject_code("Felsefe"),
            detect_subject_code("Sosyoloji"),
            detect_subject_code("Mantık"),
            detect_subject_code("Psikoloji"),
        }
        self.assertEqual(len(codes), 4, f"kodlar cakisiyor: {codes}")
        self.assertEqual(detect_subject_code("Felsefe"), "FELSEFE")
        self.assertEqual(detect_subject_code("Sosyoloji"), "SOSYOLOJI")

    def test_category_detection(self):
        self.assertEqual(detect_category("Seçmeli Zekâ Oyunları"), "elective")
        self.assertEqual(detect_category("DYK Kursu"), "course")
        self.assertEqual(detect_category("Kur'an-ı Kerim"), "iho")
        self.assertEqual(detect_category("Matematik"), "core")


class CalendarTests(unittest.TestCase):
    def test_rejects_malformed_year(self):
        for bad in ["2026", "2026/2027", "2026-2028", "", "abc"]:
            with self.subTest(bad=bad):
                with self.assertRaises(CalendarError):
                    parse_academic_year(bad)

    def test_all_weeks_start_on_monday(self):
        for year in ["2026-2027", "2027-2028", "2030-2031"]:
            calendar = build_calendar(year)
            self.assertEqual(len(calendar), total_weeks(year))
            for week, info in calendar.items():
                start = datetime.date.fromisoformat(info["start"])
                with self.subTest(year=year, week=week):
                    self.assertEqual(start.weekday(), 0, "hafta pazartesi başlamalı")

    def test_weeks_are_consecutive(self):
        calendar = build_calendar("2026-2027")
        previous = None
        for week in range(1, len(calendar) + 1):
            start = datetime.date.fromisoformat(calendar[week]["start"])
            if previous is not None:
                self.assertEqual((start - previous).days, 7)
            previous = start

    def test_2026_matches_official_meb_dates(self):
        """MEB genelgesi (13 Haziran 2026) ile birebir uyum.

        Ders başı 14 Eylül, ara tatiller 16-20 Kasım ve 8-12 Mart, yarıyıl
        25 Ocak - 5 Şubat, karne 25 Haziran 2027. Eski test 39 haftalık
        varsayımı (11 Haziran) ve eski tatil haftalarını bekliyordu; takvim
        resmîye çekilince kırık kalmıştı.
        """
        calendar = build_calendar("2026-2027")
        self.assertEqual(len(calendar), 41)
        self.assertEqual(calendar[1]["start"], "2026-09-14")
        self.assertEqual(calendar[41]["end"], "2027-06-25")
        tatiller = {w for w, info in calendar.items() if info["is_holiday"]}
        self.assertEqual(tatiller, {10, 20, 21, 26})
        self.assertEqual(calendar[10]["start"], "2026-11-16")
        self.assertEqual(calendar[20]["start"], "2027-01-25")
        self.assertEqual(calendar[21]["end"], "2027-02-05")
        self.assertEqual(calendar[26]["start"], "2027-03-08")
        self.assertTrue(calendar[41]["is_social_event"])
        self.assertIn("Karne", calendar[41]["formatted"])
        self.assertNotIn("Karne", calendar[39]["formatted"])

    def test_holidays_do_not_consume_teaching_weeks(self):
        calendar = build_calendar("2026-2027")
        for info in calendar.values():
            if info["is_holiday"]:
                self.assertIsNone(info["teaching_week"])
        teaching = [i["teaching_week"] for i in calendar.values() if i["teaching_week"]]
        # 41 takvim haftası - 4 tatil haftası = 37 ders haftası. Resmî
        # planlar da son satıra "37. Hafta: 21-25 Haziran" yazar.
        self.assertEqual(max(teaching), 37)
        self.assertEqual(teaching, sorted(teaching))

    def test_second_monday_rule(self):
        self.assertEqual(default_start_monday(2026), datetime.date(2026, 9, 14))
        self.assertEqual(default_start_monday(2027), datetime.date(2027, 9, 13))

    def test_format_range_handles_month_and_year_rollover(self):
        self.assertEqual(
            format_range(datetime.date(2026, 9, 14), datetime.date(2026, 9, 18)),
            "14 - 18 Eylül 2026")
        self.assertEqual(
            format_range(datetime.date(2026, 9, 28), datetime.date(2026, 10, 2)),
            "28 Eylül - 2 Ekim 2026")
        self.assertEqual(
            format_range(datetime.date(2026, 12, 28), datetime.date(2027, 1, 1)),
            "28 Aralık 2026 - 1 Ocak 2027")

    def test_end_date_sets_week_count(self):
        """Hafta sayısı tebliğdeki karne gününden hesaplanır."""
        import tempfile
        eski = academic_calendar.OVERRIDE_DIR
        with tempfile.TemporaryDirectory() as dizin:
            academic_calendar.OVERRIDE_DIR = dizin
            try:
                def yaz(veri):
                    with open(os.path.join(dizin, "2030-2031.json"), "w", encoding="utf-8") as f:
                        json.dump(veri, f)

                yaz({"startDate": "2030-09-09", "endDate": "2031-06-27"})
                self.assertEqual(total_weeks("2030-2031"), 42)
                self.assertEqual(build_calendar("2030-2031")[42]["end"], "2031-06-27")

                yaz({"startDate": "2030-09-09"})
                self.assertEqual(total_weeks("2030-2031"), academic_calendar.DEFAULT_TOTAL_WEEKS)

                yaz({"startDate": "2030-09-09", "endDate": "2031-06-26"})  # perşembe
                with self.assertRaises(CalendarError):
                    total_weeks("2030-2031")
            finally:
                academic_calendar.OVERRIDE_DIR = eski


def _sample_records() -> list[dict]:
    """İki dersin bütün haftaları; ders adları eski hatayı tetikleyen biçimde."""
    records = []
    for name in ["İNGİLİZCE", "T.C. İNKILAP TARİHİ VE ATATÜRKÇÜLÜK"]:
        for week in range(1, total_weeks("2026-2027") + 1):
            records.append({
                "gradeLevel": 8,
                "subjectName": name,
                "publisher": "MEB Yayınları",
                "weekNumber": week,
                "unitTitle": f"{week}. Ünite",
                "topicTitle": f"{week}. Konu",
                "outcomeDescription": f"{name} {week}. hafta kazanımı",
            })
    return records


class RebuildTests(unittest.TestCase):
    def test_prefix_completed_only_for_maarif(self):
        """Kimya 9 "9.1.1" -> "KİM.9.1.1" (Maarif); Coğrafya 12 eski programın
        kodu öneksizdir, Maarif'in "COĞ." öneki yazılmaz."""
        from build_curriculum import onek_tamamla

        def kayit(ad, kod_, sinif, program, parca):
            return {"subjectCode": kod_, "subjectName": ad, "gradeLevel": sinif,
                    "sourceProgram": program, "outcomeParts": [{"code": parca, "text": "x"}],
                    "outcomeCode": parca, "outcomeDescription": f"{parca}. x"}
        kayitlar = [
            kayit("Kimya", "KIM", 11, "maarif", "KİM.11.1.1"),
            kayit("Kimya", "KIM", 9, "maarif", "9.1.1"),
            kayit("Coğrafya", "COG", 10, "maarif", "COĞ.10.1.1"),
            kayit("Coğrafya", "COG", 12, "legacy", "12.2.7"),
        ]
        onek_tamamla(kayitlar)
        self.assertEqual(kayitlar[1]["outcomeParts"][0]["code"], "KİM.9.1.1")
        self.assertEqual(kayitlar[3]["outcomeParts"][0]["code"], "12.2.7")
        self.assertNotIn("planCode", kayitlar[3]["outcomeParts"][0])

    def test_rebuild_produces_unique_ids(self):
        rebuilt = rebuild(_sample_records(), "2026-2027")
        ids = [r["id"] for r in rebuilt]
        self.assertEqual(len(ids), len(set(ids)), "doküman kimlikleri çakışmamalı")

    def test_rebuild_passes_validation(self):
        rebuilt = rebuild(_sample_records(), "2026-2027")
        self.assertEqual(validate(rebuilt), [])

    def test_validate_catches_duplicate_ids(self):
        rebuilt = rebuild(_sample_records(), "2026-2027")
        rebuilt[1]["id"] = rebuilt[0]["id"]
        problems = validate(rebuilt)
        self.assertTrue(any("çakışan doküman kimliği" in p for p in problems))

    def test_validate_catches_missing_weeks(self):
        rebuilt = rebuild(_sample_records(), "2026-2027")
        problems = validate(rebuilt[:-1])
        self.assertTrue(any("41 haftanın tamamı yok" in p for p in problems))

    def test_year_change_rewrites_dates_and_year(self):
        rebuilt = rebuild(_sample_records(), "2027-2028")
        self.assertTrue(all(r["academicYear"] == "2027-2028" for r in rebuilt))
        week1 = next(r for r in rebuilt if r["weekNumber"] == 1)
        self.assertEqual(week1["dateRange"]["startDate"], "2027-09-13")

    def test_holiday_weeks_get_holiday_content(self):
        rebuilt = rebuild(_sample_records(), "2026-2027")
        holiday = next(r for r in rebuilt if r["weekNumber"] == 10)
        self.assertTrue(holiday["isHolidayWeek"])
        self.assertEqual(holiday["outcomeCode"], "TATIL")
        self.assertIsNone(holiday["teachingWeekNumber"])
        # Tatil haftası takvimin tatil adını taşır; özet cümlesi uydurulmaz.
        self.assertEqual(holiday["outcomeDescription"], holiday["holidayNote"] or "Resmî Tatil")
        self.assertIsNone(holiday["maarifSummary"])

    def test_no_fabricated_pedagogical_fields(self):
        """7 Kasım 2026: kaynakta olmayan alan DOLDURULMAZ.

        Önce bu test her kaydın özet/değer/beceri/farklılaştırma taşımasını
        istiyordu; boru hattı da boşlukları branş tablosundan ve kalıp
        cümlelerden dolduruyordu ("Bu hafta … konusu"). Kaynak kaydında bu
        alanlar yok; çıktıda da olmamalı."""
        rebuilt = rebuild(_sample_records(), "2026-2027")
        for record in rebuilt:
            for field in ("maarifSummary", "maarifValues", "maarifSkills", "differentiation"):
                self.assertFalse(record.get(field), f"{record['id']} -> {field} kaynaksız dolu")
            self.assertEqual(record.get("suggestedActivities") or [], [])

    def test_rebuild_is_idempotent(self):
        """Boru hattını iki kez çalıştırmak çıktıyı değiştirmemeli."""
        once = rebuild(_sample_records(), "2026-2027")
        twice = rebuild(once, "2026-2027")
        self.assertEqual(once, twice)


class StaleDateTests(unittest.TestCase):
    def test_removes_previous_year_week_headers(self):
        cases = [
            ("Week 1: 8-12 September | School-based planning",
             "School-based planning"),
            ("3.Week: 22-26 September | ENG.2.1.R1. Pupils can read",
             "ENG.2.1.R1. Pupils can read"),
            ("1. Week: 8-12 September | Describing what people do",
             "Describing what people do"),
        ]
        for raw, expected in cases:
            with self.subTest(raw=raw):
                self.assertEqual(strip_stale_dates(raw), expected)

    def test_preserves_commemorative_weeks(self):
        """'Orman Haftası (21-26 Mart)' takvim değil müfredat içeriğidir."""
        for text in [
            "Orman Haftası (21-26 Mart) Dünya Su Günü (22 Mart)",
            "Temel Hareket | Atatürk Haftası (10-16 Kasım) Afet Eğitimi",
            "MAT.1.1.3. Nesnelerin sıra sayısını gösterebilme",
        ]:
            with self.subTest(text=text):
                self.assertEqual(strip_stale_dates(text), text)

    def test_never_empties_a_description(self):
        """Metnin tamamı tarihse orijinal korunur; boş kazanım üretilmez."""
        for text in ["Week 2 15-19 September", "27. Hafta: 6-10 Nisan"]:
            with self.subTest(text=text):
                self.assertTrue(strip_stale_dates(text).strip())


class ExcelImportTests(unittest.TestCase):
    """Excel içe aktarıcının ayrıştırma mantığı (dosya gerektirmez)."""

    def setUp(self):
        from import_excel import normalize_publisher, parse_sheet_name
        self.normalize_publisher = normalize_publisher
        self.parse_sheet_name = parse_sheet_name

    def test_sheet_name_parsing(self):
        self.assertEqual(self.parse_sheet_name("5-Matematik-TYMM"),
                         (5, "Matematik", "TYMM (Maarif Modeli)"))
        self.assertEqual(self.parse_sheet_name("8-İngilizce-MEB"),
                         (8, "İngilizce", "MEB Yayınları"))
        self.assertEqual(self.parse_sheet_name("3-Türkçe-İlke"),
                         (3, "Türkçe", "İlke Yayınları"))

    def test_variant_suffix_is_ignored(self):
        """'_2' eki aynı dersin kopyasıdır, ayrı ders sayılmamalı."""
        base = self.parse_sheet_name("5-İngilizce-ÇYDEM")
        variant = self.parse_sheet_name("5-İngilizce-ÇYDEM_2")
        self.assertEqual(base, variant)

    def test_publisher_aliases(self):
        self.assertEqual(self.normalize_publisher("TYMM"), "TYMM (Maarif Modeli)")
        self.assertEqual(self.normalize_publisher("ÇYDEM"), "ÇYDEM (Maarif Modeli)")
        self.assertEqual(self.normalize_publisher("MEB"), "MEB Yayınları")
        # Bilinmeyen yayınevi olduğu gibi korunur
        self.assertEqual(self.normalize_publisher("Yeni Yayınevi"), "Yeni Yayınevi")

    def test_imported_records_pass_pipeline(self):
        """İçe aktarıcı çıktısı doğrudan boru hattına verilebilmeli."""
        records = []
        for week in range(1, total_weeks("2026-2027") + 1):
            records.append({
                "gradeLevel": 8,
                "subjectName": "İNGILIZCE",
                "publisher": "MEB Yayınları",
                "weekNumber": week,
                "unitTitle": "1 Friendship",
                "topicTitle": "1 Friendship",
                "outcomeDescription": f"Week {week}: kazanım metni",
                "sourceSheet": "8-İngilizce-MEB",
            })
        rebuilt = rebuild(records, "2026-2027")
        self.assertEqual(validate(rebuilt), [])
        self.assertEqual(rebuilt[0]["subjectCode"], "INGILIZCE")


class TymmPlanImportTests(unittest.TestCase):
    """MEB resmî taslak yıllık plan içe aktarıcısı."""

    def setUp(self):
        from import_tymm_plans import (
            detect_grade, detect_school_type, detect_variant, extract_code, parse_week,
        )
        self.detect_grade = detect_grade
        self.detect_school_type = detect_school_type
        self.detect_variant = detect_variant
        self.extract_code = extract_code
        self.parse_week = parse_week

    def _sayfa(self, satirlar, kok=None):
        """Başlık + veri satırlarından okunabilir sahte sayfa."""
        from import_tymm_plans import _GridSheet
        baslik = ["AY", "HAFTA", "DERS SAATİ", "ÜNİTE", "KONU", "KAZANIM", "KAZANIM AÇIKLAMASI"]
        return _GridSheet([baslik] + [list(s) + [""] * (7 - len(s)) for s in satirlar], kok or {})

    def _oku(self, sayfa, ad="12. SINIF"):
        from import_tymm_plans import build_date_index, read_sheet
        kayitlar, _ = read_sheet(sayfa, ad, "matematik-dersi", "deneme.xlsx", build_date_index("2026-2027"))
        return {k["weekNumber"]: k for k in kayitlar}

    def test_unlabeled_row_after_holiday_banner_fills_skipped_week(self):
        """Bilişim 6: "22. Hafta 1-5 Mart" → ara tatil şeridi → etiketsiz satır →
        "24. Hafta 22-26 Mart". Etiketsiz satır 23. haftanındır (15-19 Mart)."""
        serit = ["2. DÖNEM ARA TATİLİ: 08 Mart - 12 Mart 2027"] * 7
        k = self._oku(self._sayfa([
            ["MART", "22. Hafta: 01-05 Mart", "2", "YAZILIM", "Blok", "BTY.6.6.1. Tasarlar."],
            serit,
            ["", "", "2", "YAZILIM", "Blok", "BTY.6.6.2. Geliştirir."],
            ["", "24. Hafta: 22-26 Mart", "2", "YAZILIM", "Blok", "BTY.6.6.3. Sınar."],
        ]), ad="BTY_6")
        self.assertEqual([p["code"] for p in k[27]["outcomeParts"]], ["BTY.6.6.2"])
        self.assertEqual([p["code"] for p in k[28]["outcomeParts"]], ["BTY.6.6.3"])

    def test_two_week_label_fills_both_weeks(self):
        """Türkçe 8: "8. Hafta 2-6 Kasım 9. Hafta 9-13 Kasım" tek etiket;
        içerik iki haftaya da aittir (ikinci hafta planda boş kalıyordu)."""
        k = self._oku(self._sayfa([
            ["KASIM", "8. Hafta\n\n2-6 Kasım\n\n9. Hafta\n\n9-13 Kasım", "5", "ÜNİTE", "Konu",
             "T.8.1.4. Dinlediklerine yönelik sorulara cevap verir."]]), ad="8. SINIF")
        self.assertEqual(sorted(k), [8, 9])
        self.assertEqual([p["code"] for p in k[9]["outcomeParts"]], ["T.8.1.4"])

    def test_month_followed_by_year_is_read(self):
        """Tatil şeridi "(16-20 Kasım2026)": yıl bitişik; tarih okunmalı."""
        from import_tymm_plans import parse_week_start
        self.assertEqual(parse_week_start("1. DÖNEM ARA TATİLİ (16-20 Kasım2026)"), (16, 11))

    def test_outcome_merged_into_process_column_is_not_process(self):
        """TDE 12: kazanım hücresi F:G birleşik; G'deki kopya süreç/açıklama
        sayılınca grup başlığı son kazanımın açıklamasına yazılıyordu."""
        hucre = ("OKUMA (METNİ ANLAMA VE ÇÖZÜMLEME) KAZANIMLARI\n"
                 "A.2.1. Metinde geçen kelimeleri tespit eder.\n"
                 "A.2.15. Metinlerden hareketle dil bilgisi çalışmaları yapar.")
        satir = ["EKİM", "4. Hafta: 5-9 Ekim", "5", "HİKÂYE", "Okuma", hucre, hucre]
        k = self._oku(self._sayfa([satir], kok={(1, 5): (1, 5), (1, 6): (1, 5)}))
        parcalar = {p["code"]: p for p in k[4]["outcomeParts"]}
        self.assertEqual(sorted(parcalar), ["A.2.1", "A.2.15"])
        self.assertFalse(parcalar["A.2.15"].get("explanation"))
        self.assertEqual(parcalar["A.2.1"].get("groupTitle"), "OKUMA (METNİ ANLAMA VE ÇÖZÜMLEME) KAZANIMLARI")

    def test_prefixless_explanation_is_kept(self):
        """Öneksiz kodlu açıklama hücresi ("12.1.2.2. … e sayısının …")
        "tekrar başlık" sanılıp satır sonuna kadar siliniyordu."""
        k = self._oku(self._sayfa([
            ["EKİM", "4. Hafta: 5-9 Ekim", "4", "SAYILAR", "Logaritma",
             "12.1.2.2. 10 ve e tabanında logaritma fonksiyonunu tanımlayarak problemler çözer.",
             "12.1.2.2. 10 ve e tabanında logaritma fonksiyonunu tanımlayarak problemler çözer.\n"
             "e sayısının irrasyonel olduğu vurgulanır."]]))
        p = k[4]["outcomeParts"][0]
        self.assertEqual(p["text"], "10 ve e tabanında logaritma fonksiyonunu tanımlayarak problemler çözer.")
        self.assertEqual(p["explanation"], "e sayısının irrasyonel olduğu vurgulanır.")

    def test_banner_row_is_not_content(self):
        """Bütün sütunlara birleşik bayram şeridi ünite / ders saati olmaz;
        "OKUL TEMELLİ PLANLAMA*" şeridi kazanımlı haftayı OTP notlu yapar."""
        serit = "KURBAN BAYRAMI TATİLİ (15-19 MAYIS 2027)"
        otp = "OKUL TEMELLİ PLANLAMA*"
        k = self._oku(self._sayfa([
            ["EKİM", "2. Hafta: 21-25 Eylül", "4", "SAYILAR", "Üstel", "12.1.1.1. Üstel fonksiyonu açıklar."],
            ["EKİM", "2. Hafta: 21-25 Eylül", otp, otp, otp, otp, otp],
            ["MAYIS", serit, serit, serit, serit, serit, serit],
            ["MAYIS", "32. Hafta: 17-21 Mayıs", "2", "DİZİLER", "Dizi", "12.2.1.1. Dizi kavramını açıklar."]]))
        self.assertTrue(k[2]["hasOtpNote"])
        self.assertEqual(k[2]["lessonHours"], "4")
        hafta = next(v for v in k.values() if (v["outcomeCode"] or "").startswith("12.2"))
        self.assertNotIn("KURBAN", hafta["unitTitle"] + (hafta["lessonHours"] or ""))

    def test_banner_week_keeps_hours_meb_wrote(self):
        """ÇYDEM 8: "Week 1 … ORIENTATION" şeridinin ders saati hücresi 5;
        paket boş bırakıyor, PDF'e ders çizelgesi haritasından "2" basılıyordu."""
        o = "ORIENTATION"
        k = self._oku(self._sayfa([
            ["SEPTEMBER", "Week 1: 14-18 September", "5", o, o, o, o],
            ["OCTOBER", "Week 4: 5-9 October", "5", "THEME 1", "Sub", "ENG.8.1.L1. Students can prepare."]]),
            ad="ÇYDEM 8")
        self.assertEqual(k[1]["lessonHours"], "5")
        self.assertEqual(k[4]["lessonHours"], "5")

    def test_merged_otp_banner_hours_counted_once_as_written(self):
        """Arapça 5: üç satıra birleşik OTP şeridinin saati "2" iken paket
        "(2)*+(2)*+(2)*" yazıyordu (biçim değiştirilmiş, hücre üç kez sayılmış)."""
        otp = "OKUL TEMELLİ PLANLAMA"
        kok = {(r, 2): (2, 2) for r in (2, 3, 4)}
        k = self._oku(self._sayfa([
            ["OCAK", "18. Hafta: 18-22 Ocak", "3", "TEMA", "Konu", "MAT.9.1.1. Bir."],
            ["OCAK", "", "2", otp, otp, otp, otp],
            ["OCAK", "", "2", otp, otp, otp, otp],
            ["OCAK", "", "2", otp, otp, otp, otp]], kok=kok), ad="9. SINIF")
        hafta = next(v for v in k.values() if v["outcomeCode"] == "MAT.9.1.1")
        self.assertEqual(hafta["lessonHours"], "3+2")
        self.assertTrue(hafta["hasOtpNote"])

    def test_otp_banner_and_skipped_week_row_are_placed_separately(self):
        """Bilişim 5: "25. Hafta 1+1*" → OTP şeridi → etiketsiz satır → "27.
        Hafta". Şerit yıldızlı 25. haftanın; satır atlanan 26. haftanın ve
        ona OTP notu düşmez. Ters düzen: "33. Hafta" → şerit → etiketsiz →
        "35. Hafta 1+1*": şerit 35'in, satır 34'ün."""
        otp = "OKUL TEMELLİ PLANLAMA*"
        k = self._oku(self._sayfa([
            ["MART", "24. Hafta: 22-26 Mart", "2", "YAZILIM", "Konu", "BTY.5.6.1. Bir."],
            ["MART", "25. Hafta: 29 Mart-02 Nisan", "1+1*", "YAZILIM", "Konu", "BTY.5.6.2. İki."],
            ["", "", otp, otp, otp, otp, otp],
            ["", "", "2", "YAZILIM", "Konu", "BTY.5.6.3. Üç."],
            ["NİSAN", "27. Hafta: 12-16 Nisan", "2", "YAZILIM", "Konu", "BTY.5.6.4. Dört."],
            ["MAYIS", "33. Hafta: 24-28 Mayıs", "2", "YAZILIM", "Konu", "BTY.5.6.5. Beş."],
            ["", "", otp, otp, otp, otp, otp],
            ["", "", "2", "YAZILIM", "Konu", "BTY.5.6.6. Altı."],
            ["HAZİRAN", "35. Hafta: 07-11 Haziran", "1+1*", "YAZILIM", "Konu", "BTY.5.6.7. Yedi."]]),
            ad="BTY_5")
        hafta = {v["outcomeCode"]: (w, v) for w, v in k.items()}
        self.assertTrue(hafta["BTY.5.6.2"][1]["hasOtpNote"])
        self.assertFalse(hafta["BTY.5.6.3"][1]["hasOtpNote"])
        self.assertEqual(hafta["BTY.5.6.3"][0], hafta["BTY.5.6.2"][0] + 1)
        self.assertFalse(hafta["BTY.5.6.6"][1]["hasOtpNote"])
        self.assertTrue(hafta["BTY.5.6.7"][1]["hasOtpNote"])
        self.assertEqual(hafta["BTY.5.6.6"][0], hafta["BTY.5.6.5"][0] + 1)
        self.assertEqual(hafta["BTY.5.6.7"][0], hafta["BTY.5.6.6"][0] + 1)

    def test_signature_block_is_not_last_weeks_content(self):
        """Arapça 8: tablo altındaki "ARAPÇA ÖĞRETMENİ" / "Zümre Başkanı" /
        "U Y G U N D U R" satırları etiketsiz satır sayılıp son haftaya
        ekleniyordu; "Zümre Başkanı" ders saati sütununa birleşik olduğu için
        saat "2+ARAPÇA ÖĞRETMENİ+Zümre Başkanı" oluyordu."""
        k = self._oku(self._sayfa([
            ["HAZİRAN", "36. Hafta: 21-25 Haziran", "2", "İLETİŞİM", "Mektup", "ARP.8.1.1. Bir."],
            ["", "ARAPÇA ÖĞRETMENİ", "ARAPÇA ÖĞRETMENİ", "", "….........", "", "... / 09 / 2026"],
            ["", "Zümre Başkanı", "Zümre Başkanı", "", "", "U Y G U N D U R"],
            ["", "", "", "", "", "…..............."],
            ["", "", "", "", "", "OKUL MÜDÜRÜ"]]), ad="ARAPÇA 8")
        son = k[max(k)]
        self.assertEqual(son["lessonHours"], "2")
        self.assertNotIn("Zümre", json.dumps(son, ensure_ascii=False))
        self.assertNotIn("ÖĞRETMENİ", json.dumps(son, ensure_ascii=False))

    def test_school_based_planning_is_otp(self):
        """İngilizce planlar OTP'yi "SCHOOL-BASED PLANNING" yazar."""
        from import_tymm_plans import otp_yazili
        self.assertTrue(otp_yazili("SCHOOL-BASED PLANNING"))
        self.assertTrue(otp_yazili("SCHULBASIERTE PLANUNG"))
        self.assertTrue(otp_yazili("OKUL TEMELLi PLANLAMA*"))

    def test_unlabelled_row_goes_to_week_it_completes(self):
        """TDE 10: "17. Hafta" 5 saat dolu; etiketsiz 3 saatlik satır ile
        "18. Hafta" 2 saatlik OTP satırı 18. haftanın 5 saatini oluşturur."""
        k = self._oku(self._sayfa([
            ["OCAK", "16. Hafta: 4-8 Ocak", "5", "TEMA", "Konu", "TDE3.1. Bir."],
            ["OCAK", "17. Hafta: 11-15 Ocak", "5", "TEMA", "Konu", "TDE3.2. İki."],
            ["OCAK", "", "3", "TEMA", "Konu", "TDE3.4. Dört."],
            ["OCAK", "18. Hafta: 18-22 Ocak", "2", "OKUL TEMELLİ PLANLAMA*", "OKUL TEMELLİ PLANLAMA*",
             "OKUL TEMELLİ PLANLAMA*", "OKUL TEMELLİ PLANLAMA*"]]), ad="10. SINIF")
        kodlar = {w: [p["code"] for p in v["outcomeParts"]] for w, v in k.items()}
        son = max(kodlar)
        self.assertEqual(kodlar[son], ["TDE3.4"])
        self.assertTrue(k[son]["hasOtpNote"])

    def test_unlabelled_rows_fill_skipped_label(self):
        """Bilişim 5: "7. Hafta" → etiketsiz satırlar → "9. Hafta": satırlar
        atlanan 8. haftanındır."""
        k = self._oku(self._sayfa([
            ["EKİM", "7. Hafta: 26-30 Ekim", "2", "TEMA", "Konu", "BTY.5.1.5. Bir."],
            ["KASIM", "", "1+1*", "TEMA", "Konu", "BTY.5.2.1. İki."],
            ["KASIM", "9. Hafta: 9-13 Kasım", "2", "TEMA", "Konu", "BTY.5.2.2. Üç."]]), ad="5. SINIF")
        sira = sorted(k)
        self.assertEqual([k[w]["outcomeCode"] for w in sira], ["BTY.5.1.5", "BTY.5.2.1", "BTY.5.2.2"])
        self.assertEqual(sira[1], sira[0] + 1)

    def test_head_sentence_is_first_outcomes_explanation(self):
        """Fizik 12: "Bağlanma … durulur. a) Matematiksel …" -> cümle ilk
        kazanımın açıklaması, a) ikinci kazanımın adımı."""
        k = self._oku(self._sayfa([
            ["KASIM", "8. Hafta: 2-6 Kasım", "4", "ÇEMBERSEL", "KÜTLE",
             "12.1.4.3. Kütle çekim potansiyel enerjisini açıklar. 12.1.5.1. Kepler Kanun'larını açıklar.",
             "Bağlanma ve kurtulma enerjisi kavramları üzerinde durulur. a) Matematiksel hesaplamalara girilmez."]]))
        p = {q["code"]: q for q in k[8]["outcomeParts"]}
        self.assertEqual(p["12.1.4.3"].get("explanation"), "Bağlanma ve kurtulma enerjisi kavramları üzerinde durulur.")
        self.assertEqual(p["12.1.4.3"]["steps"], [])
        self.assertEqual(p["12.1.5.1"]["steps"], ["a) Matematiksel hesaplamalara girilmez."])

    def test_otp_banner_goes_to_week_with_starred_hours(self):
        """SB 5: "9. Hafta 2+(1)*" -> OTP şeridi -> ara tatil. Şerit 9. haftanın."""
        otp = "OKUL TEMELLİ PLANLAMA*"
        k = self._oku(self._sayfa([
            ["KASIM", "8. Hafta: 2-6 Kasım", "3", "TEMA", "Konu", "SB.5.2.1. Bir."],
            ["KASIM", "9. Hafta: 9-13 Kasım", "2+(1)*", "TEMA", "Konu", "SB.5.2.2. İki."],
            ["", otp, otp, otp, otp, otp, otp],
            ["KASIM", "1. DÖNEM ARA TATİLİ: 16-20 Kasım 2026"] * 1 + ["1. DÖNEM ARA TATİLİ: 16-20 Kasım 2026"] * 5,
            ["KASIM", "10. Hafta: 23-27 Kasım", "3", "TEMA", "Konu", "SB.5.2.3. Üç."]]), ad="5. SINIF")
        hafta9 = next(v for v in k.values() if v["outcomeCode"] == "SB.5.2.2")
        self.assertTrue(hafta9["hasOtpNote"])

    def test_german_month_with_umlaut(self):
        """Almanca "15-19 März" okunamıyor, etiket takvim haftası sanılıp
        23. ve 24. hafta öncekilerle çakışıyordu."""
        from import_tymm_plans import build_date_index, parse_week
        index = build_date_index("2026-2027")
        self.assertEqual(parse_week("23. Woche: 15-19 März", index), parse_week("23. Hafta: 15-19 Mart", index))
        self.assertEqual(parse_week("3. Woche: 28 SEP- 2 OKT", index), parse_week("3. Hafta: 28 Eylül-2 Ekim", index))

    def test_arabic_skill_heading_becomes_group(self):
        """Arapça: "ARP.6.1.1. DİNLEME/İZLEME-ANLAMLANDIRMA" kazanım değil,
        altındaki "6.1.1.1." çıktılarının grup başlığıdır (program da böyle)."""
        from import_tymm_plans import _beceri_basliklarini_grupla
        p = _beceri_basliklarini_grupla([
            {"code": "ARP.6.1.1", "text": "DİNLEME/İZLEME-ANLAMLANDIRMA", "steps": []},
            {"code": "6.1.1.1", "text": "Dinlemeye hazırlık yapabilme", "steps": []},
            {"code": "6.1.1.2", "text": "Bilgileri bir araya getirebilme", "steps": []}])
        self.assertEqual([q["code"] for q in p], ["6.1.1.1", "6.1.1.2"])
        self.assertEqual(p[0]["groupTitle"], "ARP.6.1.1. DİNLEME/İZLEME-ANLAMLANDIRMA")

    def test_annex_reference_is_expanded_from_program(self):
        """TDE 12: "C.1.2 -C.1.4 kazanım ve açıklamaları için bkz. EK 6" -> programdaki
        C.1.2, C.1.3, C.1.4; gönderme cümlesi kazanım değildir."""
        import eski_tde
        program = {f"C.1.{n}": {"code": f"C.1.{n}", "text": f"Metin {n}.", "steps": [], "explanation": ""}
                   for n in range(1, 6)}
        acilan, eksik = eski_tde.ataflari_ac(
            "SÖZLÜ İLETİŞİM KAZANIMLARI C.1.2 -C.1.4 kazanım ve açıklamaları için bkz. EK 6", program)
        self.assertEqual([p["code"] for p in acilan], ["C.1.2", "C.1.3", "C.1.4"])
        self.assertEqual(acilan[0]["groupTitle"], "SÖZLÜ İLETİŞİM KAZANIMLARI")
        self.assertEqual(eksik, [])

    def test_june_rows_land_on_their_own_weeks(self):
        """Resmî planların son iki satırı 40. ve 41. takvim haftasına oturur.

        30 Ekim 2026'ya kadar takvim 39 haftaydı: bu satırların tarihi
        bulunamıyor, etiketteki ders haftası (36, 37) takvim haftası
        sanılıp 17-28 Mayıs'a çarpıyor ve sessizce atılıyordu.
        """
        from import_tymm_plans import build_date_index
        index = build_date_index("2026-2027")
        self.assertEqual(self.parse_week("35. Hafta:  7-11 Haziran", index), 39)
        self.assertEqual(self.parse_week("36. Hafta:  14-18 Haziran", index), 40)
        self.assertEqual(self.parse_week("37. Hafta:  21-25 Haziran", index), 41)

    def test_date_outside_calendar_is_not_filed_under_label(self):
        """Takvim kısa kalırsa satır etiket haftasına YAZILMAZ, uyarı çıkar."""
        from import_tymm_plans import build_date_index, takvim_disinda
        tam = build_date_index("2026-2027")
        kisa = {k: w for k, w in tam.items() if w <= 39}  # eski 39 haftalık takvim
        self.assertTrue(takvim_disinda("36. Hafta:  14-18 Haziran", kisa))
        self.assertFalse(takvim_disinda("36. Hafta:  14-18 Haziran", tam))
        # Yıl içinde ama hafta sonuna (19 Eylül cumartesi) düşen tarih
        # eskisi gibi etikete düşer; yalnız yılın DIŞI ayıklanır.
        self.assertFalse(takvim_disinda("2. Hafta: 19-25 Eylül", tam))
        self.assertTrue(takvim_disinda("1. Hafta: 7-11 Eylül", tam))  # açılıştan önce
        # Tarihsiz etiket takvim dışı sayılmaz.
        self.assertFalse(takvim_disinda("12. Hafta", kisa))

    def test_week_parsing(self):
        self.assertEqual(self.parse_week("1. Hafta:  14-18 Eylül"), 1)
        self.assertEqual(self.parse_week("28. Hafta: 22-26 Mart"), 28)
        self.assertIsNone(self.parse_week("EYLÜL"))
        self.assertIsNone(self.parse_week(""))
        # Akıl sağlığı sınırının dışı kabul edilmez
        self.assertIsNone(self.parse_week("45. Hafta"))

    def test_grade_from_sheet_name(self):
        self.assertEqual(self.detect_grade("10. SINIF"), 10)
        self.assertEqual(self.detect_grade("9.SINIF "), 9)
        self.assertEqual(self.detect_grade("11. SINIF 2 SAAT"), 11)
        self.assertEqual(self.detect_grade("12. SINIF T.C. İNKILAP TAR."), 12)
        # Hazırlık sınıfı 1-12 dışıdır
        self.assertIsNone(self.detect_grade("HAZIRLIK SINIFI"))

    def test_school_type_from_filename(self):
        """Dosya adı Türkçe 'İ' içerir; fold() olmadan eşleşme kaçıyordu."""
        self.assertEqual(
            self.detect_school_type("2026-2027 ANADOLU LİSESİ FELSEFE.xlsx"),
            "Anadolu Lisesi")
        self.assertEqual(
            self.detect_school_type("2026-2027 FEN LİSESİ TASLAK.xlsx"),
            "Fen Lisesi")
        self.assertEqual(
            self.detect_school_type("2026-2027 SOSYAL BİLİMLER LİSESİ PLAN.xlsx"),
            "Sosyal Bilimler Lisesi")

    def test_course_hour_variant_is_kept(self):
        """Coğrafya 11'de 2 saat ve 4 saat planları ayrı gruplardır."""
        self.assertEqual(self.detect_variant("11. SINIF 2 SAAT"), "2 Saat")
        self.assertEqual(self.detect_variant("12.SINIF 4 SAAT"), "4 Saat")
        self.assertEqual(self.detect_variant("10. SINIF"), "")

    def test_outcome_code_extraction(self):
        self.assertEqual(
            self.extract_code("FEL.10.1.1. Felsefenin anlamını sorgulayabilme"),
            "FEL.10.1.1")
        self.assertEqual(
            self.extract_code("BİY.9.1.1. Biyolojideki dönüm noktaları"),
            "BİY.9.1.1")
        self.assertIsNone(self.extract_code("Serbest metin"))


class MebYeniDuzenTests(unittest.TestCase):
    """MEB'in Eylül 2026 ilkokul/ortaokul dosya düzenleri.

    ## Neden bu testler var
    MEB bu ay ilkokul ve ortaokul için taslak yıllık planları
    yayımladı. Sayfa adları eski kalıba uymuyordu ve
    `read_sheet` kademeyi okuyamayınca **uyarı bile üretmeden**
    atlıyordu: Fen Bilimleri'nin tamamı, Türkçe'nin çoğu düştü.

    Ölçüm: 4610 -> 5500 kayıt (890 kurtarıldı), 129 -> 157 ders grubu.
    """

    def setUp(self):
        from import_tymm_plans import (
            detect_grade, detect_school_type, locate_header, parse_week,
        )
        self.detect_grade = detect_grade
        self.detect_school_type = detect_school_type
        self.locate_header = locate_header
        self.parse_week = parse_week

    def test_yeni_sayfa_adlarindan_kademe(self):
        """MEB'in yeni sekme adlarında kademe okunmalı."""
        # Bunların hepsi None dönüyordu ve sayfa sessizce düşüyordu.
        durumlar = [
            ("FEN BİLİMLERİ 3 (TYMM)", 3),
            ("FEN BİLİMLERİ 4", 4),
            ("TÜRKÇE 5 ÇERÇEVE YILLIK PLANLAR", 5),
            ("MÜZİK-1 (TYMM)", 1),
            ("BTY_5", 5),          # Bilişim Teknolojileri, alt çizgi
            ("TEK-TAS 7", 7),      # Teknoloji Tasarım, tire
        ]
        for sekme, beklenen in durumlar:
            with self.subTest(sekme=sekme):
                self.assertEqual(self.detect_grade(sekme, "x.xlsx"), beklenen)

    def test_eski_kaliplar_bozulmadi(self):
        """Yeni kalıp eklenirken mevcut korumalar korunmalı."""
        # "SBÇ 2" sınıf değil ders seviyesidir; sosyal bilimler
        # lisesinde 11. sınıfta okutulur. Sayıyı sınıf sanmak
        # 2. sınıf kaydı üretiyordu.
        self.assertEqual(self.detect_grade("SBÇ 2", "x.xlsx"), 11)
        self.assertEqual(self.detect_grade("Sosyoloji 1", "x.xlsx"), 11)
        self.assertEqual(self.detect_grade("9. SINIF", "x.xlsx"), 9)
        # Hazırlık sınıfı 1-12 dışı.
        self.assertIsNone(self.detect_grade("Hazırlık Sınıfı", "x.xlsx"))

    def test_adsiz_sekme_kademe_sanilmaz(self):
        """KRİTİK: "Sayfa1" 1. sınıf DEĞİLDİR."""
        # Sondaki sayı sekme numarasıdır. Önce 1. sınıf sanılıyordu ve
        # o dosyanın tamamı yanlış kademeye yazılıyordu — sessiz hata.
        for sekme in ("Sayfa1", "Sayfa2", "Sheet1", "Tablo1"):
            with self.subTest(sekme=sekme):
                self.assertIsNone(self.detect_grade(sekme, "hayat_bilgisi.xlsx"))

    def test_ingilizce_hafta_etiketi(self):
        """ÇYDEM planlarında hafta etiketi İngilizce."""
        # Türkçe kalıp sayıyı ÖNDE bekliyor ("1. Hafta"); İngilizce'de
        # sonda ("Week 1"). Başlıklar okunsa bile tek kayıt
        # üretilmiyordu.
        self.assertEqual(self.parse_week("Week 1:\n 14-18 September"), 1)
        self.assertEqual(self.parse_week("Week 4: 5-9 October"), 4)
        # Türkçe bozulmamalı.
        self.assertEqual(self.parse_week("1. Hafta\n\n 14-18 Eylül"), 1)

    def test_ingilizce_sutun_basliklari(self):
        """ÇYDEM planlarında sütun başlıkları İngilizce."""
        # locate_header aday satırı "hafta" sözcüğüyle buluyordu;
        # İngilizce sayfada "week" yazdığı için hiçbir satır aday
        # olmuyor ve ipuçlarına hiç bakılmıyordu.
        satirlar = [
            ("2026-2027 ACADEMIC YEAR", None, None, None, None, None, None),
            ("DURATION", None, None, "THEME AND CONTENT FRAME", None,
             "LEARNING OUTCOMES", None),
            ("MONTH", "WEEK", "CLASS HOUR", "THEME", "CONTENT FRAME",
             "LEARNING OUTCOMES", "ASSESSMENT AND EVALUATION"),
        ]
        index, mapping, duzen = self.locate_header(satirlar)
        self.assertNotEqual(index, -1, "İngilizce başlık satırı bulunamadı")
        self.assertIn("week", mapping)
        self.assertIn("outcome", mapping)
        # İngilizce de olsa bu bir Maarif planı.
        self.assertEqual(duzen, "maarif")

    def test_duzen_kaynagi_belirler(self):
        """KRİTİK: Maarif mi eski program mı, SÜTUN BAŞLIĞINDAN."""
        # Ölçüldü: MEB aynı dosyada iki programı birden veriyor.
        #   FEN BİLİMLERİ 3 (TYMM) -> "ÖĞRENME ÇIKTILARI VE SÜREÇ..."
        #   FEN BİLİMLERİ 4        -> "KAZANIM" + "KAZANIM AÇIKLAMASI"
        # Sayfa adındaki "(TYMM)" işareti tek başına yetmez: lise
        # dosyalarında hiç yok, oysa içerikleri Maarif düzeninde.
        maarif = [
            ("AY", "HAFTA", "DERS SAATİ", "ÜNİTE/TEMA", "KONU",
             "ÖĞRENME ÇIKTILARI", "SÜREÇ BİLEŞENLERİ"),
        ]
        _, _, duzen = self.locate_header(maarif)
        self.assertEqual(duzen, "maarif")

        eski = [
            ("AY", "HAFTA", "DERS SAATİ", "ÜNİTE", "KONU",
             "KAZANIM", "KAZANIM AÇIKLAMASI"),
        ]
        _, _, duzen = self.locate_header(eski)
        self.assertEqual(duzen, "legacy")

    def test_okul_turu_bulunamazsa_bos(self):
        """KRİTİK: "MEB Yayınları" bir okul türü DEĞİLDİR."""
        # Önce bulunamayınca "MEB Yayınları" yazılıyordu; bu bir okul
        # türü değil "bilinmiyor" demekti ve kaynak alanıyla karışıp
        # Maarif rozetinin yanlış basılmasına yol açıyordu (ölçüm:
        # 89 ders rozet alması gerekirken almıyordu).
        self.assertEqual(self.detect_school_type("matematik.xlsx"), "")
        self.assertEqual(
            self.detect_school_type("FIZIK ANADOLU LISESI.xlsx"),
            "Anadolu Lisesi",
        )


class KaynakKarisimiTests(unittest.TestCase):
    """Aynı ders+kademede resmî ve eski kayıt bir arada durmamalı.

    ## Neden bu test var
    Ölçüm: Teknoloji ve Tasarım 7. sınıfta 33 hafta, 8. sınıfta 34
    hafta HEM resmî HEM tahminî kayıtla görünüyordu. Öğretmen aynı
    haftayı iki kez görüyor ve hangisinin doğru olduğunu bilemiyordu.

    Sebep: birleştirme anahtarı `publisher` içeriyor ve tahminî
    kayıtta "MEB Yayınları", resmîde boş. Aynı hafta farklı anahtar
    üretiyor, çakışmıyor ve yan yana duruyordu.
    """

    @classmethod
    def setUpClass(cls):
        import json as _json
        kok = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..")
        yol = os.path.join(kok, "assets", "data",
                           "official_maarif_kazanimlar.json")
        with open(yol, encoding="utf-8") as handle:
            cls.kayitlar = _json.load(handle)

    def test_ayni_hafta_iki_kez_gorunmez(self):
        """KRİTİK: bir ders+kademe+haftada tek kayıt olmalı."""
        sayac = {}
        for kayit in self.kayitlar:
            anahtar = (
                kayit.get("gradeLevel"),
                kayit.get("subjectCode"),
                kayit.get("publisher") or "",
                kayit.get("weekNumber"),
            )
            sayac[anahtar] = sayac.get(anahtar, 0) + 1
        tekrar = {k: v for k, v in sayac.items() if v > 1}
        self.assertFalse(
            tekrar,
            f"{len(tekrar)} ders+kademe+hafta iki kez var: "
            f"{list(tekrar)[:3]}",
        )

    def test_resmi_plan_varsa_tahmini_kullanilmaz(self):
        """KRİTİK: resmî planı olan derste tahminî dağılım olmamalı."""
        # Bir ders+kademede resmî kayıt varsa, aynı ders+kademede
        # kaynaksız kayıt bulunmamalı — tahminî içerik resmî olanın
        # yanında durursa öğretmen hangisine güveneceğini bilemez.
        resmi = set()
        kaynaksiz = set()
        for kayit in self.kayitlar:
            anahtar = (kayit.get("gradeLevel"), kayit.get("subjectCode"))
            if kayit.get("sourcePortal"):
                resmi.add(anahtar)
            else:
                kaynaksiz.add(anahtar)
        karisik = resmi & kaynaksiz
        self.assertFalse(
            karisik,
            f"{len(karisik)} ders+kademede resmî ve tahminî bir arada: "
            f"{sorted(karisik)[:3]}",
        )


class ShippedDataTests(unittest.TestCase):
    """Depoya işlenmiş gerçek veri paketini doğrular."""

    @classmethod
    def setUpClass(cls):
        import json
        path = os.path.join(
            os.path.dirname(os.path.abspath(__file__)),
            "..", "..", "assets", "data", "official_maarif_kazanimlar.json",
        )
        if not os.path.exists(path):
            raise unittest.SkipTest("Veri paketi bulunamadı")
        with open(path, "r", encoding="utf-8") as handle:
            cls.records = json.load(handle)

    def test_shipped_data_is_valid(self):
        self.assertEqual(validate(self.records), [])

    def test_no_outcome_is_unreadably_long(self):
        """Kart üzerinde okunamayacak kadar uzun kazanım kalmamalı.

        Kaynak Excel'lerde bazı hücreler dönemin tüm kelime listesini
        taşıyor (7. sınıf İngilizce'de 30.672 karakter) ve kart o metni
        olduğu gibi basıyordu.
        """
        from build_curriculum import MAX_DESCRIPTION
        too_long = [
            (r["id"], len(r["outcomeDescription"]))
            for r in self.records
            if len(r.get("outcomeDescription") or "") > MAX_DESCRIPTION + 20
        ]
        self.assertEqual(too_long[:3], [],
                         f"{len(too_long)} kayıt çok uzun")

    def test_outcome_codes_are_not_split(self):
        """Kazanım kodu ortadan bölünmüş olmamalı.

        Ünite kazanım listesini haftalara dağıtırken kullanılan bölme,
        '10.1.1.1.' kodunun içindeki '1.1.1.' alt dizisiyle de eşleşip
        kodu ortadan kesiyordu: 'A RP. 1 0.1.1.' / '0. 1.1.2.'.

        DİKKAT: '9.1.1.' MEB'in geçerli kod biçimidir (sınıf.ünite.kazanım)
        ve bölünme SAYILMAZ. Aranan şey, kodun ortasından kesildiğine
        işaret eden kalıplardır.
        """
        split_marks = (
            # Harf ile nokta arasında boşluk: 'A RP.' / 'ARP . 10'
            re.compile(r"\b[A-ZÇĞİÖŞÜ]\s+[A-ZÇĞİÖŞÜ]{1,5}\s*\.\s*\d"),
            # Rakamlar arasında boşluk: '1 0.1.1'
            re.compile(r"\b\d\s+\d+\.\d"),
            # Nokta ile rakam arasında boşluk: '10. 1.1.2'
            re.compile(r"\d\.\s+\d+\.\d"),
        )
        broken = []
        for record in self.records:
            text = record.get("outcomeDescription") or ""
            if any(pattern.search(text) for pattern in split_marks):
                broken.append((record["id"], text[:60]))

        self.assertEqual(broken[:3], [], f"{len(broken)} kayıtta kod bölünmüş")

    def test_no_genel_bucket_remains(self):
        leftovers = [r["id"] for r in self.records if r["subjectCode"] == "GENEL"]
        self.assertEqual(leftovers, [], "GENEL çöp kovası temizlenmiş olmalı")

    def test_subject_code_maps_to_single_subject(self):
        # Ders adları kaynağa göre farklı yazılabiliyor ("T.C. İNKILAP..."
        # Excel'den büyük harfle, MEB planından başlık düzeninde gelir).
        # Karşılaştırma Türkçe'ye uygun katlanmış biçimde yapılır; asıl
        # aranan, tek kodun gerçekten farklı DERSLERİ toplamaması.
        mapping: dict[str, set[str]] = {}
        for record in self.records:
            mapping.setdefault(record["subjectCode"], set()).add(
                fold(record["subjectName"])
            )
        for code, names in mapping.items():
            with self.subTest(code=code):
                self.assertEqual(len(names), 1,
                                 f"{code} birden fazla derse eşleniyor: {names}")


class OutcomePartsTests(unittest.TestCase):
    """Bir haftaya birden fazla kazanım düştüğünde ayrıştırma."""

    def setUp(self):
        from outcome_parts import outcome_codes, parse_outcomes
        self.parse = parse_outcomes
        self.codes = outcome_codes

    def test_two_outcomes_in_one_week_are_separated(self):
        """MEB bazı haftalara hem 5.1.2 hem 5.1.3 koyuyor; ayrılmalı."""
        text = ("Temel Geometrik Çizimler | MAT.5.1.2. Çizim yapabilme "
                "a) Nokta tanır. b) Araç belirler. "
                "MAT.5.1.3. Yansıtabilme a) Gözden geçirir.")
        blocks = self.parse(text)
        self.assertEqual([b["code"] for b in blocks],
                         ["MAT.5.1.2", "MAT.5.1.3"])
        self.assertEqual(blocks[0]["steps"],
                         ["a) Nokta tanır.", "b) Araç belirler."])
        self.assertEqual(blocks[1]["steps"], ["a) Gözden geçirir."])

    def test_unit_title_is_kept_separate(self):
        text = "Geometrik Şekiller | MAT.5.1.2. Çizim yapabilme a) Tanır."
        blocks = self.parse(text)
        self.assertEqual(blocks[0].get("lead"), "Geometrik Şekiller")

    def test_code_is_not_split_in_the_middle(self):
        """'10.1.1.1.' içindeki '1.1.1.' bir kod başlangıcı DEĞİLDİR."""
        self.assertEqual(self.codes("ARP.10.1.1.1. Dinleme yapabilme"),
                         ["ARP.10.1.1.1"])

    def test_turkish_step_letters(self):
        """Süreç bileşenleri 'ç)' ve 'ğ)' gibi Türkçe harfler de içerir."""
        blocks = self.parse("MAT.5.1.2. Test\na) Bir.\nç) İki.\nğ) Üç.")
        self.assertEqual([s[:2] for s in blocks[0]["steps"]], ["a)", "ç)", "ğ)"])

    def test_line_start_step_any_letter(self):
        """Satır başındaki madde her harfle olabilir (MEB temaya göre seçer:
        Türkçe 1 "d) … ı) … k)", Matematik 3 haftada yalnız "h)")."""
        self.assertEqual([s[:2] for s in self.parse("T.Y.1.2. Yazar\nd) Bir.\nı) İki.\nk) Üç.")[0]["steps"]],
                         ["d)", "ı)", "k)"])
        self.assertEqual(self.parse("MAT.3.2.6. Çözer\nh) Genellemenin…")[0]["steps"], ["h) Genellemenin…"])

    def test_parenthesized_formula_letter_is_not_a_step(self):
        """Matematik 8: "a) (a ± b)² = a² ± 2ab + b² …" bölünmez."""
        blocks = self.parse("M.8.1.1. Özdeşlikleri açıklar. a) (a ± b)² = a² ± 2ab + b² ile sınırlı kalınır. "
                            "b) Katsayılar tam sayılardan seçilir.")
        self.assertEqual(len(blocks[0]["steps"]), 2)
        self.assertTrue(blocks[0]["steps"][0].startswith("a) (a ± b)²"))

    def test_formula_letter_is_not_a_step(self):
        """Satır İÇİNDEKİ "r)" formül parçasıdır ("(x − r) ± s"), madde değil."""
        blocks = self.parse("MAT.10.2.1. Çözer a) f(x) = (x − r) ± s biçimindedir.")
        self.assertEqual(len(blocks[0]["steps"]), 1)

    def test_foreign_code_with_space_before_number(self):
        """MEB İngilizce 5: "ENG5.7.R 3. Students can…" -> ENG5.7.R3 (kod kesilmez)."""
        from import_tymm_plans import clean
        self.assertEqual(self.codes(clean("ENG5.7.R2. Students can bring. ENG5.7.R 3. Students can make.")),
                         ["ENG5.7.R2", "ENG5.7.R3"])

    def test_legacy_code_missing_middle_dot(self):
        """MEB TDE 12: "A.3  2. Metnin türünün…" (A.3'ten sonra nokta yok).
        A.3.2 tanınmıyor, metni A.3.1'in sonuna yapışıyordu."""
        from import_tymm_plans import clean
        metin = clean("A.3. 1. Metinde geçen kelimeleri tespit eder.\n"
                      "A.3  2. Metnin türünün ortaya çıkışını belirler.")
        self.assertEqual(self.codes(metin), ["A.3.1", "A.3.2"])
        # Satır ortasındaki "Tablo 3 2." gibi yazım koda çevrilmez.
        self.assertEqual(clean("Bkz. A.3 2 tablo"), "Bkz. A.3 2 tablo")

    def test_joined_two_part_code_at_line_start(self):
        """MEB İnkılap 12: "3.8.Atatürk ilke ve inkılaplarını…" (boşluksuz);
        satır ortasındaki "Şekil 1.2.Tablo" kod değildir."""
        self.assertEqual(self.codes("3.7. Sağlık alanını kavrar.\n3.8.Atatürk ilke ve inkılaplarını açıklar."),
                         ["3.7", "3.8"])
        self.assertEqual(self.codes("3.7. Sağlık alanını kavrar (Şekil 1.2.Tablo)."), ["3.7"])

    def test_doubled_step_marker(self):
        """MEB Almanca 6: "a) a) Die Schüler aktivieren…" -> tek işaret."""
        blocks = self.parse("DE.6.1.SP3.1. – Vorbereitung a) a) Die Schüler aktivieren ihr Vorwissen.")
        self.assertEqual(blocks[0]["steps"], ["a) Die Schüler aktivieren ihr Vorwissen."])

    def test_code_followed_by_quote(self):
        """MEB TDE 11: "TDE1.4.“Bir Diyeceğim Var!” temasında…" (boşluksuz tırnak)."""
        self.assertEqual(self.codes("TDE1.3. “Bir” metinleri çözümleyebilme "
                                    "TDE1.4.“Bir Diyeceğim Var!” temasında değerlendirebilme"),
                         ["TDE1.3", "TDE1.4"])

    def test_two_part_prefixed_code_without_dot(self):
        """MEB TDE 10: "TDE4.4 Dinleme/izlemede…" noktasız; kod tanınmalı."""
        self.assertEqual(self.codes("TDE4.4 Dinleme/izlemede incelediği hikâyeyi"), ["TDE4.4"])

    def test_german_five_part_code(self):
        """Almanca kodu bir alt basamak daha taşır: DE.5.1.H1.1."""
        self.assertEqual(self.codes("DE.5.1.H1.1. – Vorbereitung DE.5.1.H1.2. – Informationen"),
                         ["DE.5.1.H1.1", "DE.5.1.H1.2"])

    def test_text_without_codes_still_returns_block(self):
        blocks = self.parse("Kodsuz düz açıklama a) Madde bir.")
        self.assertEqual(len(blocks), 1)
        self.assertIsNone(blocks[0]["code"])
        self.assertEqual(blocks[0]["steps"], ["a) Madde bir."])

    def test_shipped_data_has_parsed_parts(self):
        """Yayın verisindeki çok kazanımlı kayıtlar ayrıştırılmış olmalı."""
        import json
        path = os.path.join(os.path.dirname(os.path.abspath(__file__)),
                            "..", "..", "assets", "data",
                            "official_maarif_kazanimlar.json")
        if not os.path.exists(path):
            self.skipTest("veri paketi yok")
        with open(path, encoding="utf-8") as handle:
            records = json.load(handle)

        multi = [r for r in records if len(r.get("outcomeCodes") or []) > 1]
        self.assertGreater(len(multi), 100,
                           "çok kazanımlı kayıtlar ayrıştırılmamış")
        for record in multi[:20]:
            parts = record.get("outcomeParts") or []
            coded = [p for p in parts if p.get("code")]
            self.assertGreaterEqual(
                len(coded), 2,
                f"{record['id']} -> {len(coded)} blok, beklenen >= 2")


class SuggestedActivityTests(unittest.TestCase):
    """OTP / sosyal etkinlik haftası etkinlik önerileri."""

    def setUp(self):
        from pedagogy import build_meta, suggested_activities
        self.build_meta = build_meta
        self.suggested = suggested_activities

    def test_otp_activities_differ_by_subject(self):
        """Her branş kendi etkinliğini almalı; tek kalıp değil."""
        codes = ["MAT", "BILISIM", "BEDEN", "TURKCE", "FEN"]
        sets = {tuple(self.suggested(c, is_otp=True)) for c in codes}
        self.assertEqual(len(sets), len(codes),
                         "branşlar aynı öneri setini paylaşıyor")

    def test_unknown_subject_gets_generic_fallback(self):
        items = self.suggested("BILINMEYEN_DERS", is_otp=True)
        self.assertTrue(items, "yedek öneri listesi boş olmamalı")

    def test_normal_week_has_no_activities(self):
        """Sıradan ders haftasında öneri gösterilmez."""
        self.assertEqual(self.suggested("MAT"), [])
        meta = self.build_meta("MAT", "Ünite", "Konu")
        self.assertNotIn("suggestedActivities", meta)

    def test_otp_meta_carries_activities(self):
        meta = self.build_meta("BILISIM", is_otp=True)
        self.assertTrue(meta.get("suggestedActivities"))

    def test_shipped_otp_records_have_varied_activities(self):
        """Yayın verisinde OTP haftaları branşa göre çeşitlenmeli."""
        import json
        path = os.path.join(os.path.dirname(os.path.abspath(__file__)),
                            "..", "..", "assets", "data",
                            "official_maarif_kazanimlar.json")
        if not os.path.exists(path):
            self.skipTest("veri paketi yok")
        with open(path, encoding="utf-8") as handle:
            records = json.load(handle)

        otp = [r for r in records if r.get("isOtpWeek")]
        # OTP haftası takvimden gelir; 2026-2027 resmî takviminde yok
        # (overrides otpWeeks: []). Bu test o zamandan beri düşüyordu.
        year = records[0].get("academicYear", "2026-2027")
        if not any(info["is_otp"] for info in build_calendar(year).values()):
            self.skipTest(f"{year} takviminde OTP haftası yok")
        self.assertTrue(otp, "OTP kaydı yok")
        with_items = [r for r in otp if r.get("suggestedActivities")]
        self.assertEqual(len(with_items), len(otp),
                         "bazı OTP kayıtlarında öneri yok")
        variants = {tuple(r["suggestedActivities"]) for r in otp}
        self.assertGreater(len(variants), 5,
                           f"yalnızca {len(variants)} farklı öneri seti var")


class WeekSummaryTests(unittest.TestCase):
    """Haftaya özgü özet üretimi ve çok haftalık kazanım işareti."""

    def setUp(self):
        from pedagogy import week_focus
        self.focus = week_focus

    def test_same_unit_different_weeks_get_different_focus(self):
        """Aynı ünitenin farklı haftaları aynı özeti taşımamalı.

        Özet eskiden yalnızca ünite adından üretiliyordu; bir ünite 4-5
        hafta sürünce o haftaların özeti kelimesi kelimesine aynı çıkıyordu.
        """
        unit = "Bilişim Teknolojilerinin Hayatımızdaki Yeri"
        first = self.focus(
            "Bilişim Teknolojilerinin Sınıflandırılması | BTY.5.1.1. Sınıflandırabilme",
            unit, unit)
        second = self.focus(
            "Bilişim Teknolojilerinin Etkileri ve Dijital Sağlık | BTY.5.1.2. Özetleyebilme",
            unit, unit)
        self.assertNotEqual(first, second)
        self.assertEqual(first, "Bilişim Teknolojilerinin Sınıflandırılması")

    def test_code_prefix_is_stripped(self):
        focus = self.focus("MAT.5.3.2. Temel geometrik çizimleri yansıtabilme", "GEOMETRİ")
        self.assertFalse(focus.startswith("MAT."))
        self.assertIn("geometrik", focus.lower())

    def test_step_only_text_falls_back_to_topic(self):
        """Metin 'a) ...' ile başlıyorsa bu konu başlığı değildir."""
        self.assertEqual(
            self.focus("a) Nokta tanır. b) Araç belirler.", "GEOMETRİK ŞEKİLLER"),
            "GEOMETRİK ŞEKİLLER")

    def test_empty_description_falls_back(self):
        self.assertEqual(self.focus("", "", "ÜNİTE 1"), "ÜNİTE 1")

    def test_multi_week_spans_are_annotated(self):
        """Aynı kazanım arka arkaya tekrar ediyorsa işaretlenmeli."""
        from build_curriculum import annotate_multi_week_spans
        records = [
            {"gradeLevel": 2, "subjectCode": "TURKCE", "publisher": "MEB",
             "weekNumber": w, "outcomeDescription": "Aynı kazanım"}
            for w in (1, 2, 3)
        ]
        records.append({"gradeLevel": 2, "subjectCode": "TURKCE",
                        "publisher": "MEB", "weekNumber": 4,
                        "outcomeDescription": "Farklı kazanım"})
        annotate_multi_week_spans(records)
        self.assertEqual([r.get("spanIndex") for r in records[:3]], [1, 2, 3])
        self.assertTrue(all(r.get("spanTotal") == 3 for r in records[:3]))
        self.assertIsNone(records[3].get("spanTotal"))

    def test_shipped_summaries_are_not_generated(self):
        """Yayın verisinde ÜRETİLMİŞ özet olmaz.

        7 Kasım 2026'ya kadar her haftaya "Bu hafta '…' konusu; …" kalıbıyla
        özet üretiliyordu ve bu test onların çeşitliliğini ölçüyordu. Kalıp
        kaynaksızdı (MEB'in yazmadığı cümle); kural: PDF'e basılan her satırın
        MEB kaynağı olur. Özet artık üretilmiyor."""
        import json
        path = os.path.join(os.path.dirname(os.path.abspath(__file__)),
                            "..", "..", "assets", "data",
                            "official_maarif_kazanimlar.json")
        if not os.path.exists(path):
            self.skipTest("veri paketi yok")
        with open(path, encoding="utf-8") as handle:
            records = json.load(handle)

        lessons = [r for r in records
                   if not (r.get("isHolidayWeek") or r.get("isOtpWeek")
                           or r.get("isSocialEventWeek"))]
        uretilmis = [r["id"] for r in lessons if r.get("maarifSummary")]
        self.assertEqual(uretilmis, [], f"{len(uretilmis)} kayıtta üretilmiş özet var")


class PdfActivityTests(unittest.TestCase):
    """TYMM öğretim programı PDF'lerinden çıkarılan resmî ders anlatımları."""

    def test_extractor_pairs_code_with_body(self):
        from extract_pdf_activities import extract_activities
        text = ("Öğrenme-Öğretme Uygulamaları "
                "BTY.5.1.1. Sınıflandırabilme " + ("Öğrencilere beyin fırtınası yapılır. " * 12) +
                "BTY.5.1.2. Özetleyebilme " + ("Öğrencilerden çözümleme istenir. " * 12))
        found = extract_activities(text)
        self.assertIn("BTY.5.1.1", found)
        self.assertIn("BTY.5.1.2", found)
        self.assertIn("beyin fırtınası", found["BTY.5.1.1"])

    def test_hyphenation_is_repaired(self):
        """PDF dizgisi kelimeleri bölüyor: 'tar - tışma' -> 'tartışma'.

        Gerçek okuma fonksiyonu üzerinden doğrulanır.
        """
        import extract_pdf_activities as mod

        class _FakePage:
            def __init__(self, text):
                self._text = text

            def extract_text(self):
                return self._text

        class _FakeReader:
            def __init__(self, _path):
                self.pages = [_FakePage("tar - tışma ve sınıflandır- ma")]

        original = mod.pypdf.PdfReader
        mod.pypdf.PdfReader = _FakeReader
        try:
            result = mod.read_pdf_text("yok.pdf")
        finally:
            mod.pypdf.PdfReader = original

        self.assertEqual(result, "tartışma ve sınıflandırma")

    def test_short_blocks_are_rejected(self):
        """Kısa parçalar ders anlatımı sayılmaz."""
        from extract_pdf_activities import extract_activities
        found = extract_activities("Öğrenme-Öğretme Uygulamaları BTY.5.1.1. Kısa.")
        self.assertEqual(found, {})

    def test_shipped_records_carry_official_activity(self):
        """Yayın verisindeki resmî anlatım DENETLENMİŞ olmalı; yoksa basılmaz.

        Ağustos 2026 program PDF'lerinden çıkarılan anlatımlar (1000+ kayıt)
        hiç denetlenmemişti; 7 Kasım'da yayın paketinden çıkarıldı. Yeni tema
        çıkarıcısı ve bağımsız denetimiyle geri gelecek. O zamana kadar hiçbir
        kayıtta olmamalı; geri geldiğinde her biri kazanım koduyla eşleşmeli."""
        import json
        base = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..")
        data_path = os.path.join(base, "assets", "data",
                                 "official_maarif_kazanimlar.json")
        acts_path = os.path.join(base, "data_sources", "pdf_activities.json")
        if not (os.path.exists(data_path) and os.path.exists(acts_path)):
            self.skipTest("veri paketi yok")

        with open(data_path, encoding="utf-8") as handle:
            records = json.load(handle)
        with open(acts_path, encoding="utf-8") as handle:
            activities = json.load(handle)

        enriched = [r for r in records if r.get("officialActivity")]
        self.assertEqual(enriched, [],
                         f"{len(enriched)} kayıtta denetlenmemiş anlatım var")

        # Eşleşen metin gerçekten o kazanıma ait olmalı.
        for record in enriched[:30]:
            codes = record.get("outcomeCodes") or []
            self.assertTrue(
                any(c in activities for c in codes),
                f"{record['id']} kodu PDF'te yok: {codes}")


class OutcomeCodeFormatTests(unittest.TestCase):
    """Kazanım kodu biçimleri kaynaktan kaynağa değişiyor."""

    def setUp(self):
        from outcome_parts import outcome_codes
        self.codes = outcome_codes

    def test_all_known_code_formats_are_detected(self):
        """Sondaki nokta ZORUNLU değildir.

        'MARP11.1.1' (DÖGM Mesleki Arapça) ve 'BEO.1.1.4' gibi kodlar
        son noktasız gelir. Deseni noktaya bağlamak bu kayıtları
        görünmez yapıyordu: ünite bloğu bölünemiyor, aynı metin 5 hafta
        boyunca tekrar ediyordu.
        """
        cases = {
            "MAT.5.1.2. Çizim yapabilme": "MAT.5.1.2",
            "BTY.5.1.1. Sınıflandırabilme": "BTY.5.1.1",
            "MARP11.1.1 İslam İnancı metinleri": "MARP11.1.1",
            "BEO.1.1.4 Hareket becerileri": "BEO.1.1.4",
            "KK.7.4.1. Kalkaleyi telaffuz edebilme": "KK.7.4.1",
            "9.1.1. Kimya biliminin katkısı": "9.1.1",
            "ARP.10.1.1.1. Dinleme yapabilme": "ARP.10.1.1.1",
        }
        for text, expected in cases.items():
            with self.subTest(text=text):
                self.assertEqual(self.codes(text), [expected])

    def test_importer_and_parser_share_one_pattern(self):
        """İki ayrı kopya tutmak, kodun yalnızca bir tarafta tanınmasına
        yol açıyordu."""
        import import_tymm_plans as importer
        import outcome_parts
        self.assertIs(importer.find_code_positions,
                      outcome_parts.find_code_positions)

    def test_multi_outcome_block_is_split(self):
        """379 karakterlik ünite bloğu haftalara bölünebilmeli."""
        from outcome_parts import parse_outcomes
        text = ("MARP11.1.1 “İslam İnancı” metinleriyle ilgili okumaya hazırlık "
                "yapabilme MARP11.1.2 “İslam İnancı” metinleriyle ilgili bilgileri "
                "bir araya getirebilme MARP11.1.3 “İslam İnancı” metinlerini tahlil "
                "edebilme")
        blocks = parse_outcomes(text)
        self.assertEqual([b["code"] for b in blocks],
                         ["MARP11.1.1", "MARP11.1.2", "MARP11.1.3"])

    def test_shipped_iho_is_varied_enough(self):
        """İHÖ kayıtları haftalara dağıtılmış olmalı."""
        import collections
        import json
        path = os.path.join(os.path.dirname(os.path.abspath(__file__)),
                            "..", "..", "assets", "data",
                            "official_maarif_kazanimlar.json")
        if not os.path.exists(path):
            self.skipTest("veri paketi yok")
        with open(path, encoding="utf-8") as handle:
            records = json.load(handle)

        iho = [r for r in records
               if r.get("category") == "iho"
               and not (r.get("isHolidayWeek") or r.get("isOtpWeek")
                        or r.get("isSocialEventWeek"))]
        groups = collections.defaultdict(list)
        for record in iho:
            groups[(record["gradeLevel"], record["subjectName"],
                    record["publisher"])].append(record["outcomeDescription"])

        ratios = [len(set(v)) / len(v) for v in groups.values() if v]
        average = sum(ratios) / len(ratios)
        # Tek metnin bütün haftalara yapıştığı hata ~%3 verir. Eşik 0.6
        # idi; 30 Ekim 2026'da takvim 41 haftaya çıkınca gelen 14-18 ve
        # 21-25 Haziran haftalarında resmî planlar önceki haftanın
        # kazanımını sürdürüyor (38 grubun 24-26'sında). 1-38. haftalarda
        # oran değişmedi (%60.85); tamamı %59.3.
        # 8 Kasım 2026: paket MEB'in DÖGM planlarından yeniden kuruldu ve
        # Excel denetiminden geçti; oran %46. MEB Arapça planlarında temanın
        # kazanımını temanın HER haftasına aynen yazıyor (Arapça 6: 1-9.
        # hafta 6.1.1.1; grup oranı %14). Eşik, testin asıl yakaladığı
        # kusura (tek metin bütün yıla: ~%3) göre: %35.
        self.assertGreater(average, 0.35,
                           f"İHÖ çeşitliliği yalnızca %{average * 100:.0f}")


class UnplannedWeekTests(unittest.TestCase):
    """Kaynakta içerik olmayan haftalar."""

    def setUp(self):
        from build_curriculum import is_unplanned
        self.unplanned = is_unplanned

    def test_date_only_cells_are_detected(self):
        """Hücrede yalnızca tarih varsa gerçek kazanım yoktur."""
        for text in [
            "Week 4: 29 September - 3 October",   # iki ay adı
            "Week 6: 13-17 October",
            "3. Hafta: 28 Eylül - 2 Ekim",
            "1. Hafta: 14-18 Eylül",
        ]:
            with self.subTest(text=text):
                self.assertTrue(self.unplanned(text))

    def test_title_only_cells_are_detected(self):
        self.assertTrue(self.unplanned("SCHOOL-BASED PLANNING"))

    def test_filler_text_is_detected(self):
        """Eski üretimin uydurduğu dolgu metin kazanım sayılmaz."""
        self.assertTrue(self.unplanned(
            "THEME 1 SCHOOL LIFE ünitesi kapsamında haftalık MEB müfredat "
            "kazanımları, kavram tahlili ve öğrenme süreçleri."))

    def test_real_outcomes_are_kept(self):
        """Gerçek kazanımlar yanlışlıkla elenmemeli."""
        for text in [
            "ENG.5.1.L1. Students can get ready for the listening",
            "MAT.5.1.2. Çizim yapabilme a) Nokta tanır.",
            "Week 1: 8-12 September | ENG.2.1.L1. Pupils can prepare",
        ]:
            with self.subTest(text=text):
                self.assertFalse(self.unplanned(text))

    def test_no_fabricated_codes_in_shipped_data(self):
        """'GENEL.5.4' gibi uydurma kodlar yayın verisinde olmamalı.

        Bu kodlar MEB'in değildi; kart üzerinde gerçek kazanım koduymuş
        gibi görünüp öğretmeni yanıltıyordu.
        """
        import json
        path = os.path.join(os.path.dirname(os.path.abspath(__file__)),
                            "..", "..", "assets", "data",
                            "official_maarif_kazanimlar.json")
        if not os.path.exists(path):
            self.skipTest("veri paketi yok")
        with open(path, encoding="utf-8") as handle:
            records = json.load(handle)

        fabricated = [r["id"] for r in records
                      if (r.get("outcomeCode") or "").upper().startswith("GENEL")]
        self.assertEqual(fabricated[:3], [],
                         f"{len(fabricated)} kayıtta uydurma kod var")

    def test_unplanned_records_have_no_code(self):
        """İçeriği olmayan haftaya kazanım kodu yazılmaz."""
        import json
        path = os.path.join(os.path.dirname(os.path.abspath(__file__)),
                            "..", "..", "assets", "data",
                            "official_maarif_kazanimlar.json")
        if not os.path.exists(path):
            self.skipTest("veri paketi yok")
        with open(path, encoding="utf-8") as handle:
            records = json.load(handle)

        bad = [r["id"] for r in records
               if r.get("isPlaceholder") and r.get("outcomeCode")]
        self.assertEqual(bad[:3], [], f"{len(bad)} planlanmamış kayıtta kod var")


class DataAuditTests(unittest.TestCase):
    """Tüm sınıf ve derslerde sistematik kalite denetimi.

    Gözle yakalanan hataların (uydurma 'GENEL.5.4' kodu, 'Week 4:
    29 September' tarih-metinleri, aynı kazanımın 7 hafta tekrarı)
    hiçbir ders grubunda kalmadığını doğrular.
    """

    @classmethod
    def setUpClass(cls):
        import json
        path = os.path.join(os.path.dirname(os.path.abspath(__file__)),
                            "..", "..", "assets", "data",
                            "official_maarif_kazanimlar.json")
        if not os.path.exists(path):
            raise unittest.SkipTest("veri paketi yok")
        with open(path, encoding="utf-8") as handle:
            cls.records = json.load(handle)

        from audit_data import build_reports
        cls.reports = build_reports(cls.records)

    def test_no_group_has_blocking_errors(self):
        """Hiçbir ders grubunda yayına engel hata olmamalı."""
        broken = [(r.grade, r.subject, r.problems())
                  for r in self.reports if r.status() == "HATA"]
        self.assertEqual(broken[:5], [], f"{len(broken)} grupta hata var")

    def test_every_group_covers_all_weeks(self):
        missing = [(r.grade, r.subject, len(r.missing_weeks))
                   for r in self.reports if r.missing_weeks]
        self.assertEqual(missing[:5], [], f"{len(missing)} grupta hafta eksik")

    def test_no_stale_calendar_dates_remain(self):
        """Kaynaktan gelen eski yıl tarihleri metinde kalmamalı.

        'Week 30: 27 April' ifadesi bizim takvimimizde 33. haftaya
        düşüyordu; öğretmen için yanıltıcıydı.
        """
        stale = [(r.grade, r.subject, len(r.stale))
                 for r in self.reports if r.stale]
        self.assertEqual(stale[:5], [], f"{len(stale)} grupta tarih artığı var")

    def test_no_broken_outcome_codes(self):
        broken = [(r.grade, r.subject) for r in self.reports if r.broken]
        self.assertEqual(broken[:5], [], f"{len(broken)} grupta bölünmüş kod var")

    def test_no_oversized_text(self):
        long_ones = [(r.grade, r.subject) for r in self.reports if r.too_long]
        self.assertEqual(long_ones[:5], [], f"{len(long_ones)} grupta aşırı uzun metin")

    def test_every_grade_has_subjects(self):
        """1'den 12'ye her sınıfta ders bulunmalı."""
        grades = {r.grade for r in self.reports}
        self.assertEqual(sorted(grades), list(range(1, 13)))

    def test_estimated_groups_are_flagged(self):
        """Resmî planı OLMAYAN seçmeli dersler tahminî işaretli olmalı.

        Önce "kategori seçmeli ise takvim tahminî" deniyordu; MEB
        seçmeliler için yıllık plan yayımlamadığı sürece doğruydu.

        Artık bazı seçmelileri de yayımlıyor (Çoklu Yabancı Dil,
        İnsan Hakları ve Yurttaşlık). Onların takvimi MEB'in kendi
        dağılımı; tahminî işaretlemek yanlış olurdu. Ölçüt kaynağa
        bağlandı.
        """
        for report in self.reports:
            if report.category != "elective":
                continue
            resmi = any(r.get("sourcePortal") for r in report.records)
            if resmi:
                continue
            with self.subTest(subject=report.subject):
                self.assertTrue(
                    report.estimated,
                    f"{report.grade}. {report.subject} tahminî işareti yok")


if __name__ == "__main__":
    unittest.main(verbosity=2)
